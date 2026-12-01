#!/bin/bash
# Copies your own monospaced font into the app: SWARM_FONT in .env, a folder or font
# files (a glob works). The copies stay out of git, since most fonts can't be shared.
# Without one the app uses SF Mono. scripts/build.sh and scripts/setup.sh run this.
cd "$(dirname "$0")/.."
[ -f .env ] && { set -a; . ./.env; set +a; }
dest=Swarm/Resources/Fonts
mkdir -p "$dest"
want=()
if [ -n "${SWARM_FONT:-}" ]; then
  src=${SWARM_FONT/#\~/$HOME}
  IFS=$'\n'
  if [ -d "$src" ]; then set -- "$src"/*.ttf "$src"/*.otf; else set -- $src; fi
  unset IFS
  for f in "$@"; do [ -f "$f" ] && want+=("$f"); done
  [ ${#want[@]} -gt 0 ] || echo "  note  SWARM_FONT has no .ttf or .otf files: $SWARM_FONT" >&2
fi
for f in "$dest"/*; do
  [ -e "$f" ] || continue
  keep=no
  for w in "${want[@]}"; do [ "$(basename "$w")" = "$(basename "$f")" ] && keep=yes; done
  [ $keep = yes ] || rm -f "$f"
done
for w in "${want[@]}"; do cmp -s "$w" "$dest/$(basename "$w")" || cp "$w" "$dest/"; done
exit 0
