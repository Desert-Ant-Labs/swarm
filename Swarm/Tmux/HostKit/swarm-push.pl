#!/usr/bin/perl
# Pushes to the phones running Swarm when Claude Code needs you or finishes, run as
# Claude Code's Notification and Stop hook. The app writes each phone's token to
# ~/.cache/swarm/push. Sending takes the APNs key in ~/.config/swarm/apns: on this
# machine, or on the one its config names as RELAY. With neither, nothing is sent.
#
#   swarm-push            the hook: reads Claude Code's event on stdin
#   swarm-push --test     sends a test push to every phone, and says how it went
#   swarm-push --deliver  for a relay: sends the pushes another machine hands it on stdin
#
# The Swarm app installs this as ~/.cache/swarm/bin/swarm-push. Edits here are overwritten.
use strict;
use warnings;
use JSON::PP;
use MIME::Base64 qw(encode_base64 decode_base64);
use File::Temp qw(tempdir);
use IPC::Open2;
use POSIX qw(setsid);

my $home = $ENV{HOME};
my $tokens = "$home/.cache/swarm/push";
my $apns = "$home/.config/swarm/apns";
my $log = "$home/.cache/swarm/push.log";
my $jwt_cache = "$home/.cache/swarm/apns.jwt";
my %config = read_pairs("$apns/config");
my $json = JSON::PP->new->utf8->canonical;

my $mode = shift @ARGV // '';
if ($mode eq '--deliver') { relayed(); exit 0 }
if ($mode eq '--test') { exit test() }
hook();
exit 0;

# The hook: a push for the event, sent in the background so Claude Code never waits on it.
sub hook {
    my $event = eval { decode_json(do { local $/; <STDIN> } // '') } or return;
    my @phones = phones() or return;
    my $tmux = tmux_session() or return;    # Swarm shows tmux sessions; others have no row to open
    my $name = $event->{hook_event_name} // '';
    my ($kind, $title, $body);
    if ($name eq 'Notification') {
        $kind = 'needs';
        # Claude Code's reminder after a minute idle repeats the Stop push before it.
        return if ($event->{notification_type} // '') eq 'idle_prompt';
        return if ($event->{message} // '') =~ /waiting for your input/i;
        ($title, $body) = ("$tmux->{name} needs you", $event->{message} || 'Claude is waiting for your answer.');
    } elsif ($name eq 'Stop') {
        return if $event->{stop_hook_active};
        $kind = 'done';
        ($title, $body) = ("$tmux->{name} is done", last_reply($event->{transcript_path}) || 'Claude finished.');
    } else {
        return;
    }
    # Each phone's own settings, and its rule for this session, say whether it wants this.
    @phones = grep { wants($_, $kind, $tmux) } @phones or return;

    defined(my $pid = fork) or return;
    return if $pid;
    setsid();
    open STDIN, '<', '/dev/null';
    open STDOUT, '>>', $log;
    open STDERR, '>&', \*STDOUT;
    send_all([map { push_for($_, $tmux, $title, $body) } @phones]);
    exit 0;
}

sub wants {
    my ($phone, $kind, $tmux) = @_;
    my $rule = $phone->{rules}{$tmux->{key}} // '';
    return 0 if $rule eq 'off';
    return 0 if $tmux->{typing} && ($phone->{QUIET} // '1') eq '1';    # someone is at that session
    return 1 if $rule eq 'everything';
    return $kind eq 'needs' if $rule eq 'needsYou';
    return ($phone->{$kind eq 'needs' ? 'NEEDS' : 'DONE'} // '1') eq '1';
}

sub test {
    my @phones = phones();
    unless (@phones) { print "No phones yet: open Swarm on your phone while it can reach this machine.\n"; return 1 }
    my $tmux = { name => 'Swarm', key => '', session => sub { '' } };
    my %result = send_all([map { push_for($_, $tmux, 'Swarm can reach this phone', 'Pushes from ' . short_host() . ' work.') } @phones]);
    my $failed = 0;
    for my $phone (@phones) {
        my $status = $result{$phone->{token}} // 'not sent';
        $failed++ unless $status eq 'ok';
        printf "  %-6s %s (%s, %s)\n", $status eq 'ok' ? 'ok' : 'FAIL', substr($phone->{token}, 0, 8) . '…', $phone->{HOST}, $status;
    }
    return $failed ? 1 : 0;
}

# The phones the app registered here: one file per token, of KEY=value lines, then a line
# for each session with its own rule: S, the rule and socket/name, apart by tabs.
sub phones {
    opendir(my $dir, $tokens) or return ();
    my @phones;
    for my $token (sort readdir $dir) {
        next unless $token =~ /^[0-9a-f]{64,200}$/;
        my %phone = read_pairs("$tokens/$token");
        $phone{rules} = {};
        if (open(my $in, '<', "$tokens/$token")) {
            while (<$in>) { chomp; $phone{rules}{$2} = $1 if /^S\t(\w+)\t(.+)$/ }
            close $in;
        }
        next unless $phone{TOPIC} && $phone{HOST} && ($phone{ENV} // '') =~ /^(sandbox|production)$/;
        push @phones, { %phone, token => $token };
    }
    return @phones;
}

# The tmux session the hook runs in, as Swarm names it: host/socket/name.
sub tmux_session {
    my $tmux = $ENV{TMUX} or return;
    my ($socket) = split /,/, $tmux;
    $socket =~ s{.*/}{};
    $socket = '' if $socket eq 'default';
    my @pane = $ENV{TMUX_PANE} ? ('-t', $ENV{TMUX_PANE}) : ();
    open(my $out, '-|', 'tmux', 'display-message', '-p', @pane, '#{session_name}') or return;
    chomp(my $name = <$out> // '');
    close $out;
    return unless length $name;
    # Typing in the last 45 seconds, from any client of the session: someone is there.
    my $typing = 0;
    if (open(my $clients, '-|', 'tmux', 'list-clients', '-t', $name, '-F', '#{client_activity}')) {
        while (<$clients>) { $typing = 1 if /^(\d+)/ && time - $1 < 45 }
        close $clients;
    }
    return { name => $name, key => "$socket/$name", typing => $typing, session => sub { "$_[0]/$socket/$name" } };
}

# The first lines of Claude's last reply, from the end of the transcript.
sub last_reply {
    my $path = shift or return;
    open(my $in, '<', $path) or return;
    my $size = -s $in;
    seek $in, $size > 262144 ? $size - 262144 : 0, 0;
    my $reply;
    while (my $line = <$in>) {
        next unless $line =~ /"type":"assistant"/;
        my $entry = eval { decode_json($line) } or next;
        my $content = $entry->{message}{content};
        next unless ref $content eq 'ARRAY';
        my $text = join ' ', map { $_->{text} } grep { ($_->{type} // '') eq 'text' } @$content;
        $reply = $text if $text =~ /\S/;
    }
    close $in;
    return unless defined $reply;
    $reply =~ s/[*_`#>]+//g;
    $reply =~ s/\s+/ /g;
    $reply =~ s/^ | $//g;
    return length $reply > 180 ? substr($reply, 0, 179) . '…' : $reply;
}

# One push: the alert, and the session it opens. Its id is the one the app gives its own
# notification for the session, so one replaces the other.
sub push_for {
    my ($phone, $tmux, $title, $body) = @_;
    my $session = $tmux->{session}->($phone->{HOST});
    my %payload = (aps => { alert => { title => $title, body => $body } });
    $payload{aps}{sound} = 'default' unless ($phone->{SOUND} // '1') eq '0';
    if (length $session) {
        $payload{aps}{'thread-id'} = $session;
        $payload{session} = $session;
    }
    my $collapse = collapse_id("needs-$session");
    return { token => $phone->{token}, env => $phone->{ENV}, topic => $phone->{TOPIC},
             collapse => $collapse, payload => $json->encode(\%payload) };
}

# Sends the pushes with the key here, or hands them to the relay. Returns token => status,
# and forgets the phones Apple says are gone.
sub send_all {
    my $pushes = shift;
    return () unless @$pushes;
    my %result;
    if (-r key_path()) {
        %result = map { $_->{token} => deliver($_) } @$pushes;
    } elsif (my $relay = $config{RELAY}) {
        %result = via_relay($relay, $pushes);
    } else {
        return map { $_->{token} => 'no key here and no RELAY in ~/.config/swarm/apns/config' } @$pushes;
    }
    for my $token (keys %result) {
        next unless $result{$token} eq 'gone';
        unlink "$tokens/$token";
        note("forgot $token: Apple says the app is gone from that phone");
    }
    note("$_ $result{$_}") for grep { $result{$_} ne 'ok' } sort keys %result;
    return %result;
}

sub via_relay {
    my ($relay, $pushes) = @_;
    my @ssh = ('ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', $relay, '~/.cache/swarm/bin/swarm-push --deliver');
    my $pid = open2(my $out, my $in, @ssh) or return map { $_->{token} => 'relay unreachable' } @$pushes;
    for my $p (@$pushes) {
        print $in join("\t", @$p{qw(token env topic)}, $p->{collapse} || '-', encode_base64($p->{payload}, '')), "\n";
    }
    close $in;
    my %result;
    # A login shell may print its own setup around the answers, so they're picked out, not parsed.
    while (<$out>) { $result{$1} = $2 while /\b([0-9a-f]{64,200}) (ok|gone|fail\S*)/g }
    close $out;
    waitpid $pid, 0;
    $result{$_->{token}} //= 'relay failed' for @$pushes;
    return %result;
}

# --deliver: pushes another machine hands over, one a line, each answered with its status.
sub relayed {
    while (my $line = <STDIN>) {
        chomp $line;
        my ($token, $env, $topic, $collapse, $payload) = split /\t/, $line;
        next unless defined $payload && $token =~ /^[0-9a-f]{64,200}$/ && $env =~ /^(sandbox|production)$/;
        my $status = -r key_path()
            ? deliver({ token => $token, env => $env, topic => $topic, collapse => $collapse eq '-' ? '' : $collapse,
                        payload => decode_base64($payload) })
            : 'fail:no-key-on-relay';
        print "$token $status\n";
    }
}

# One push to Apple, over HTTP/2: ok, gone (the token is dead), or fail:<reason>.
sub deliver {
    my $p = shift;
    my $jwt = provider_token() or return 'fail:cannot-sign';
    my $host = $p->{env} eq 'production' ? 'api.push.apple.com' : 'api.sandbox.push.apple.com';
    return 'fail:bad-topic' unless $p->{topic} =~ /^[A-Za-z0-9.\-]+$/;
    my $dir = tempdir(CLEANUP => 1);
    write_file("$dir/payload", $p->{payload});
    # The token and headers go in a config file, not on the command line, where ps shows them.
    my @headers = ("authorization: bearer $jwt", "apns-topic: $p->{topic}", 'apns-push-type: alert', 'apns-priority: 10');
    # Checked here too, since a relay takes it from another machine.
    my $collapse = collapse_id($p->{collapse});
    push @headers, "apns-collapse-id: $collapse" if $collapse;
    write_file("$dir/curl", join('', map { 'header = "' . config_quoted($_) . "\"\n" } @headers)
        . "url = \"https://$host/3/device/$p->{token}\"\n");
    open(my $out, '-|', 'curl', '-sS', '--http2', '--max-time', '15', '--config', "$dir/curl",
         '--data-binary', "\@$dir/payload", '-w', "\n%{http_code}") or return 'fail:no-curl';
    my @lines = <$out>;
    close $out;
    my $code = pop(@lines) // '';
    my $reason = (eval { decode_json(join '', @lines) } // {})->{reason} // '';
    return 'ok' if $code eq '200';
    return 'gone' if $code eq '410' || $reason =~ /^(BadDeviceToken|Unregistered|DeviceTokenNotForTopic)$/;
    unlink $jwt_cache if $reason =~ /ProviderToken/;
    return 'fail:' . ($reason || "http-$code");
}

# The JSON Web Token Apple takes in place of a certificate: signed with the key, kept for 40
# minutes, since Apple refuses a new one more often than every 20.
sub provider_token {
    if (open(my $in, '<', $jwt_cache)) {
        my ($made, $jwt) = split ' ', <$in> // '';
        close $in;
        return $jwt if $made && $jwt && time - $made < 2400;
    }
    my ($kid, $team) = @config{qw(KEY_ID TEAM_ID)};
    return unless $kid && $team && -r key_path();
    my $now = time;
    my $unsigned = b64url($json->encode({ alg => 'ES256', kid => $kid })) . '.' . b64url($json->encode({ iss => $team, iat => $now }));
    my $pid = open2(my $out, my $in, 'openssl', 'dgst', '-sha256', '-sign', key_path()) or return;
    binmode $out;
    print $in $unsigned;
    close $in;
    my $der = do { local $/; <$out> } // '';
    close $out;
    waitpid $pid, 0;
    my $signature = raw_signature($der) or return;
    my $jwt = "$unsigned." . b64url($signature);
    my $old = umask 077;
    write_file($jwt_cache, "$now $jwt\n");
    umask $old;
    return $jwt;
}

# openssl signs in DER, a sequence of two integers; a JWT wants them as 32 bytes each.
sub raw_signature {
    my $der = shift;
    return unless length $der > 8 && ord(substr $der, 0, 1) == 0x30;
    my $at = ord(substr $der, 1, 1) & 0x80 ? 3 : 2;
    my $raw = '';
    for (1, 2) {
        return unless ord(substr $der, $at, 1) == 0x02;
        my $len = ord(substr $der, $at + 1, 1);
        my $int = substr $der, $at + 2, $len;
        $at += 2 + $len;
        $int =~ s/^\x00+//;
        return if length $int > 32;
        $raw .= ("\x00" x (32 - length $int)) . $int;
    }
    return $raw;
}

# The id that lets a push replace the app's own notification, when it's plain enough to put in
# a header as is: a session name can hold anything, and Apple takes at most 64 bytes.
sub collapse_id {
    my $id = shift // '';
    return $id =~ m{^needs-[A-Za-z0-9._/\-]+$} && length $id <= 64 ? $id : '';
}

# A value for curl's config file, inside double quotes, where \ and " are special.
sub config_quoted { (my $s = shift) =~ s/([\\"])/\\$1/g; $s =~ tr/\r\n//d; $s }

sub key_path { "$apns/" . ($config{KEY} // 'AuthKey.p8') }
sub b64url { (my $s = encode_base64(shift, '')) =~ tr{+/}{-_}; $s =~ s/=+$//; $s }
sub short_host { (my $h = `hostname` // 'this machine') =~ s/\..*//s; chomp $h; $h }

sub read_pairs {
    my %pairs;
    open(my $in, '<', shift) or return %pairs;
    while (<$in>) { $pairs{$1} = $2 if /^\s*([A-Z_]+)\s*=\s*"?(.*?)"?\s*$/ }
    close $in;
    return %pairs;
}

sub write_file {
    my ($path, $text) = @_;
    open(my $out, '>', $path) or return;
    print $out $text;
    close $out;
}

# A line in the log, which keeps only its last 200.
sub note {
    my @lines = -e $log ? do { open(my $in, '<', $log); <$in> } : ();
    push @lines, localtime() . " $_[0]\n";
    splice @lines, 0, @lines - 200 if @lines > 200;
    write_file($log, join '', @lines);
}
