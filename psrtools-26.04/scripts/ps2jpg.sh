#!/usr/bin/env bash
# ps2jpg.sh FILE.ps [...]  ->  FILE.jpg next to each input
# Renders PGPLOT PostScript to JPEG with Ghostscript, turning landscape
# plots (prepfold, rfifind, ...) the right way up.
#   PS2JPG_DPI   resolution (default 150)
#   PS2JPG_Q     JPEG quality 1-100 (default 92)
set -euo pipefail
dpi=${PS2JPG_DPI:-150}
q=${PS2JPG_Q:-92}
for ps in "$@"; do
  jpg="${ps%.ps}.jpg"
  # PGPLOT's /CPS landscape pages are drawn rotated on a portrait page and
  # flagged "%%Orientation: Landscape"; rotate those back for viewing.
  if head -c 4096 "$ps" | grep -q '^%%Orientation: Landscape'; then
    rot='<</Orientation 3>> setpagedevice'
  else
    rot=''
  fi
  # Ubuntu's AppArmor profile for gs only lets it open files under $HOME and /tmp,
  # so pass the data through stdin/stdout (opened by the shell) to work anywhere,
  # e.g. on /data. -sstdout=%stderr keeps gs's own messages out of the image.
  if ! gs -q -dSAFER -dBATCH -dNOPAUSE -sDEVICE=jpeg -dJPEGQ="$q" -r"$dpi" \
       -dTextAlphaBits=4 -dGraphicsAlphaBits=4 -sstdout=%stderr \
       -sOutputFile=- -c "$rot" -f - < "$ps" > "$jpg.part"; then
    rm -f "$jpg.part"
    echo "ps2jpg: failed on $ps" >&2
    exit 1
  fi
  mv "$jpg.part" "$jpg"
  echo "ps2jpg: wrote $jpg"
done
