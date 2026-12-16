#!/usr/bin/env bash
# Installed as $PREFIX/bin/<tool> for PRESTO's plotting tools; the real
# program lives in $PREFIX/libexec/presto/<tool>. Runs it, then converts
# every .ps it wrote to .jpg and removes the .ps.
#   PRESTO_KEEP_PS=1   keep the .ps as well
#   PRESTO_NO_JPG=1    behave exactly like the original tool
set -uo pipefail
tool=$(basename "$0")
bindir=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
real=$bindir/../libexec/presto/$tool

if [ -n "${PRESTO_NO_JPG:-}" ]; then
  exec "$real" "$@"
fi

marker=$(mktemp)
trap 'rm -f "$marker"' EXIT
touch "$marker"
sleep 1   # make sure files written by the tool are strictly newer than the marker

"$real" "$@"
status=$?

# Look where the tool may have written: the working directory, plus the
# directory of any -o/-outfile argument.
dirs=(.)
prev=""
for a in "$@"; do
  case "$prev" in -o|-outfile) d=$(dirname -- "$a"); [ -d "$d" ] && dirs+=("$d");; esac
  prev=$a
done

mapfile -t new_ps < <(find "${dirs[@]}" -maxdepth 1 -type f -name '*.ps' -newer "$marker" 2>/dev/null | sort -u)
for ps in "${new_ps[@]}"; do
  if "$bindir/ps2jpg.sh" "$ps" && [ -z "${PRESTO_KEEP_PS:-}" ]; then
    rm -f -- "$ps"
  fi
done
exit $status
