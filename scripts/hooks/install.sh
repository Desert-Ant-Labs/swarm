#!/bin/sh
# Installs this repo's pre-commit, commit-msg and pre-push hooks in your clone, and makes
# .git/info/private-words for the words only you know to keep out: your machines' names,
# your email, your name. Git never commits anything in .git.
set -e
cd "$(dirname "$0")/../.."
hooks=$(git rev-parse --git-path hooks)
mkdir -p "$hooks"
for h in pre-commit commit-msg pre-push; do
    ln -sf "../../scripts/hooks/$h" "$hooks/$h"
    chmod +x "scripts/hooks/$h"
done
chmod +x scripts/hooks/scan
words=$(git rev-parse --git-path info/private-words)
if [ ! -f "$words" ]; then
    mkdir -p "$(dirname "$words")"
    cat > "$words" <<'WORDS'
# Words a commit to this public repo mustn't add: one extended regex a line, matched
# without case. Such as your machines' names, your email, and your name:
# \bmy-macbook\b
# me@example\.com
WORDS
fi
echo "Installed the pre-commit, commit-msg and pre-push hooks. Add your own words to $words."
