#!/usr/bin/env bash
# fetch.sh URL REF DEST
# Clone URL into DEST at REF (commit, tag or branch), with submodules,
# and record exactly what was built in $PREFIX/VERSIONS.
set -euo pipefail
url=$1 ref=$2 dest=$3
git clone --quiet "$url" "$dest"
git -C "$dest" -c advice.detachedHead=false checkout --quiet "$ref"
if [ -f "$dest/.gitmodules" ]; then
  git -C "$dest" submodule update --quiet --init --recursive
fi
printf '%-14s %s %s\n' "$(basename "$dest")" "$(git -C "$dest" rev-parse --short=12 HEAD)" "$url" >> "${PREFIX:-/opt/pulsar}/VERSIONS"
