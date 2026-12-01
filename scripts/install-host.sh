#!/bin/bash
# Sets a machine up for Swarm: installs the status line hook that gives Swarm
# Claude Code's usage, wires it into ~/.claude/settings.json, then checks the host.
# Safe to run again.
# Usage: scripts/install-host.sh <user@host>
set -eu
cd "$(dirname "$0")/.."

[ $# -eq 1 ] || { echo "Usage: scripts/install-host.sh <user@host>"; exit 2; }
target=$1

# The key from .env, when there is one, so a key ssh doesn't try by default still works.
env_file=.env
key=$([ -f "$env_file" ] && sed -n 's/^SWARM_SSH_KEY=//p' "$env_file" | tail -n 1 | tr -d '"' || true)
key=${key/#\~/$HOME}
ssh_key=()
[ -n "$key" ] && [ -r "$key" ] && ssh_key=(-i "$key")
echo "$target:"

# The hook, replaced only when it changed. Sent to sh, whatever the login shell is.
hook=$(base64 < host/swarm-status | tr -d '\n')
ssh -T ${ssh_key[@]+"${ssh_key[@]}"} "$target" sh -s <<EOF
set -e
mkdir -p ~/.claude ~/.cache/swarm/usage
echo '$hook' | base64 -d > ~/.claude/.swarm-status.new
chmod 755 ~/.claude/.swarm-status.new
if cmp -s ~/.claude/.swarm-status.new ~/.claude/swarm-status; then
  rm ~/.claude/.swarm-status.new
  echo "  ok    ~/.claude/swarm-status is current"
else
  mv ~/.claude/.swarm-status.new ~/.claude/swarm-status
  echo "  done  installed ~/.claude/swarm-status"
fi
echo "  ok    ~/.cache/swarm"
EOF

# Claude Code's statusLine runs the hook: on its own, or wrapped around the status
# line you already have. JSON::PP ships with perl on macOS and most Linux.
ssh -T ${ssh_key[@]+"${ssh_key[@]}"} "$target" perl - <<'PERL'
use strict;
use warnings;
use JSON::PP;

my $home = $ENV{HOME};
my $file = "$home/.claude/settings.json";
my $hook = '~/.claude/swarm-status';

my $raw = '';
if (-e $file) {
    open my $in, '<', $file or die "  FAIL  can't read $file: $!\n";
    local $/;
    $raw = <$in>;
    close $in;
}
my $settings = $raw =~ /\S/ ? eval { decode_json($raw) } : {};
die "  FAIL  $file isn't valid JSON, left as is\n" unless ref $settings eq 'HASH';

my $line = $settings->{statusLine};
my $command = ref $line eq 'HASH' ? ($line->{command} // '') : '';
if ($command =~ m{^(~|\$HOME|\Q$home\E)/\.claude/swarm-status(\s|$)}) {
    print "  ok    statusLine already runs swarm-status\n";
    exit 0;
}

if ($command ne '') {
    (my $quoted = $command) =~ s/'/'\\''/g;
    $line->{command} = "$hook sh -c '$quoted'";
    $line->{type} = 'command';
    print "  done  statusLine wrapped: $line->{command}\n";
} else {
    $settings->{statusLine} = { type => 'command', command => $hook, padding => 0 };
    print "  done  statusLine set to $hook\n";
}

if (-e $file) {
    open my $bak, '>', "$file.bak-swarm" or die "  FAIL  can't back up $file: $!\n";
    print $bak $raw;
    close $bak;
    print "  done  backed up settings.json to settings.json.bak-swarm\n";
}
# Written through a symlink (settings kept in a dotfiles repo), so the link stays a link.
my $real = $file; while (-l $real) { my $t = readlink $real; $real = $t =~ m{^/} ? $t : (($real =~ m{^(.*)/} ? $1 : ".") . "/$t"); }
open my $out, '>', "$real.swarm-new" or die "  FAIL  can't write $file: $!\n";
print $out JSON::PP->new->utf8->pretty->space_before(0)->indent_length(2)->canonical->encode($settings);
close $out or die "  FAIL  can't write $file: $!\n";
rename "$real.swarm-new", $real or die "  FAIL  can't replace $file: $!\n";
PERL

echo
exec scripts/check-host.sh "$target"
