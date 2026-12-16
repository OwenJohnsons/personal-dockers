#!/usr/bin/env bash
# Smoke tests for the psrtools image. Runs at the end of the build (so a broken
# image fails to build) and can be re-run any time:  /opt/pulsar/tests/smoke.sh
set -uo pipefail
fail=0
pass() { printf '  ok    %s\n' "$1"; }
bad()  { printf '  FAIL  %s\n' "$1"; fail=1; }
check() { local name=$1; shift; if "$@" >/tmp/smoke.out 2>&1; then pass "$name"; else bad "$name"; sed 's/^/        /' /tmp/smoke.out | tail -15; fi; }

work=$(mktemp -d); cd "$work"

echo "== executables"
for exe in tempo tempo2 psrcat pam psrstat pdv psrplot paz dspsr digifil digihdr \
           prepfold rfifind prepdata prepsubband accelsearch realfft readfile \
           filterbank header dedisperse \
           pmod pplot pspec \
           psrfits_subband psrfits2psrfits \
           transientx_fil replot_fil psrfold_fil filtool \
           ps2jpg.sh populate dosurvey; do
  if command -v "$exe" >/dev/null; then pass "found $exe"; else bad "missing $exe"; fi
done
check "ldd: nothing missing in /opt/pulsar/bin" \
  bash -c '! for f in /opt/pulsar/bin/* /opt/pulsar/tempo2/bin/*; do file -b "$f" | grep -q ELF && ldd "$f" | grep "not found" | sed "s|^|$f: |"; done | grep .'

echo "== python"
for mod in numpy scipy astropy matplotlib psrchive presto presto.observatories \
           sigpyproc pymultinest pint psrqpy healpy fitsio h5py; do
  check "import $mod" python -c "import $mod"
done
check "import psrpoppy (loads its Fortran libs)" \
  python -c "from psrpoppy import galacticops, radialmodels, degradation"

echo "== telescopes"
psrcat -e B0329+54 > psr.par 2>/dev/null
for site in OL ovrolwa OVRO_LWA DS dsa110 I3 IElfr IE613 D1 L4 lofar pks; do
  check "tempo2 polyco at site $site" bash -c "rm -f polyco_new.dat; tempo2 -tempo1 -f psr.par -polyco '61000 61000.5 60 12 12 $site 150' >/dev/null 2>&1; test -s polyco_new.dat"
done
# The same pulsar seen from OVRO-LWA and from IE613 must give different topocentric
# phases; identical polycos would mean a site silently fell back to another one.
check "tempo2: OVRO-LWA and IE613 polycos differ" bash -c "
  tempo2 -tempo1 -f psr.par -polyco '61000 61000.5 60 12 12 OL 150' >/dev/null 2>&1; mv polyco_new.dat a.dat
  tempo2 -tempo1 -f psr.par -polyco '61000 61000.5 60 12 12 I3 150' >/dev/null 2>&1; mv polyco_new.dat b.dat
  ! cmp -s a.dat b.dat"
check "tempo2 clock file for ovrolwa" test -s "$TEMPO2/clock/ovrolwa2gps.clk"
for code in OL DS I3 D1 L4; do
  check "tempo obsys.dat has $code" bash -c "cut -c71-75 \$TEMPO/obsys.dat | grep -qx -- '-  $code'"
done
# tempo never prints the site name; an unknown code gives "no such obervatory code" (sic).
for code in OL DS I3; do
  { echo "FORMAT 1"; for i in 1 2 3 4; do echo "t$i 150.0 61000.$i 1.0 $code"; done; } > o$code.tim
  check "tempo fits TOAs from site $code" bash -c "
    tempo -f psr.par o$code.tim > tempo.out 2>&1
    ! grep -qi 'no such obervatory' tempo.out && grep -q 'Weighted RMS residual' tempo.out"
done
check "tempo rejects an unknown site (control)" bash -c "
  printf 'FORMAT 1\\nt1 150.0 61000.1 1.0 ZQ\\n' > z.tim
  tempo -f psr.par z.tim 2>&1 | grep -qi 'no such obervatory'"
check "PRESTO maps OVRO-LWA / DSA-110 / I-LOFAR" python -c "
from presto.observatories import telescope_to_tempocode as t
assert t('OVRO-LWA') == ('OL', 'OVRO-LWA'), t('OVRO-LWA')
assert t('dsa-110') == ('DS', 'DSA-110')
assert t('I-LOFAR') == ('I3', 'IE613')"

echo "== SIGPROC telescope_id"
# Minimal 8-channel, 8-bit filterbank with a given telescope_id.
mkfil() { python - "$1" "$2" <<'EOF'
import struct, sys
out, tid = sys.argv[1], int(sys.argv[2])
def s(x): b = x.encode(); return struct.pack("i", len(b)) + b
h = s("HEADER_START")
for k, v in [("telescope_id", tid), ("machine_id", 0), ("data_type", 1),
             ("nchans", 8), ("nbits", 8), ("nifs", 1), ("nbeams", 1), ("ibeam", 1)]:
    h += s(k) + struct.pack("i", v)
for k, v in [("tstart", 61000.0), ("tsamp", 0.001), ("fch1", 160.0), ("foff", -1.0),
             ("src_raj", 33259.37), ("src_dej", 543443.6)]:
    h += s(k) + struct.pack("d", v)
h += s("source_name") + s("B0329+54") + s("HEADER_END")
open(out, "wb").write(h + bytes(range(256)) * 64)
EOF
}
for pair in 352:OVRO-LWA 110:DSA-110 1613:IE613; do
  id=${pair%%:*}; name=${pair##*:}
  mkfil t$id.fil $id
  check "PRESTO readfile: id $id -> $name" bash -c "readfile t$id.fil | grep -i 'telescope' | grep -q -- '$name'"
  check "SIGPROC header: id $id -> $name" bash -c "header t$id.fil -telescope | grep -q -- '$name'"
  check "sigpyproc: id $id -> $name" python -c "
from sigpyproc.io.sigproc import telescope_ids
assert telescope_ids.inverse[$id] == '$name'"
  check "DSPSR digihdr: id $id -> $name" bash -c "digihdr t$id.fil 2>&1 | grep -i 'telescope' | grep -q -- '$name'"
done
# psrfits2psrfits only takes 16-bit WAPP/PALFA-style PSRFITS, which nothing here writes; check it runs.
check "psrfits2psrfits runs" bash -c "psrfits2psrfits 2>&1 | grep -q 'Converts 16-bit PSRFITS'"
check "PRESTO python sigproc ids" python -c "
from presto.sigproc import ids_to_telescope as t
assert (t[352], t[110], t[1613]) == ('OVRO-LWA', 'DSA-110', 'IE613')"

echo "== PRESTO plots as JPEG"
check "prepfold writes a JPEG and no .ps" bash -c "
  mkdir pf && cd pf
  prepfold -noxwin -nosearch -p 0.0714 -dm 0 -n 16 -npart 4 -nsub 8 -o pf ../t352.fil >pf.log 2>&1 || { tail pf.log; exit 1; }
  file pf_*.pfd.jpg | grep -q JPEG && ! ls pf_*.ps 2>/dev/null"

cd /; rm -rf "$work"
if [ $fail -ne 0 ]; then echo "SMOKE TESTS FAILED"; exit 1; fi
echo "All smoke tests passed."
