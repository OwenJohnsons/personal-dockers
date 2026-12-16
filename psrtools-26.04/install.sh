#!/usr/bin/env bash
# Build and install the psrtools suite. Used by the Dockerfile and for native installs.
#
#   ./install.sh                 # every step, in order
#   ./install.sh presto xsuite   # just these steps
#   ./install.sh --list          # list the steps
#
#   PREFIX=/opt/pulsar (default)  where everything goes; must be writable by you
#   JOBS=$(nproc)                 parallel make jobs
#   <NAME>_REF=...                override a pinned version from versions.env
#
# Prerequisite: the Ubuntu 26.04 packages in packages.txt.
# Afterwards:   source $PREFIX/env.sh   (sets PATH, TEMPO, TEMPO2, PSRCAT_FILE, ...)
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export PREFIX=${PREFIX:-/opt/pulsar}
JOBS=${JOBS:-$(nproc)}
# shellcheck source=versions.env
source "$HERE/versions.env"
SRC=$PREFIX/src
# Flags for older C code under GCC 15: C17 instead of the new C23 default, -fcommon for
# tentative definitions, and -fpermissive to turn GCC 14+'s new hard errors (implicit
# function declarations, int conversions, ...) back into warnings.
OLDC="-O2 -std=gnu17 -fcommon -fpermissive"

STEPS=(env python sofa tempo2 tempo psrcat splinter psrxml psrchive dal dspsr sigproc
       psrsalsa presto presto_jpg psrfits multinest xsuite sigpyproc psrpoppy)

log() { printf '\n\033[1m==> [%s] %s\033[0m\n' "$(date +%H:%M:%S)" "$*"; }
fetch() { "$PREFIX/scripts/fetch.sh" "$@"; }
sites() { python3 "$PREFIX/sites/add_sites.py" "$@"; }
pysite() { "$VIRTUAL_ENV/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])'; }
pyver() { "$VIRTUAL_ENV/bin/python" -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")'; }

# ----------------------------------------------------------------------
step_env() {
  mkdir -p "$PREFIX"/{bin,lib,include,src,libexec}
  # Helper scripts, site table and tests live inside the prefix so the
  # installed wrappers and the smoke test can find them later.
  rsync -a --delete "$HERE/scripts/" "$PREFIX/scripts/"
  rsync -a --delete "$HERE/sites/" "$PREFIX/sites/"
  rsync -a --delete "$HERE/tests/" "$PREFIX/tests/"
  chmod +x "$PREFIX"/scripts/*.sh "$PREFIX"/tests/*.sh
  [ -f "$PREFIX/VERSIONS" ] || echo "# component  commit  source" > "$PREFIX/VERSIONS"
  cat > "$PREFIX/env.sh" <<EOF
# psrtools environment: source this file (bash/zsh).
export PSRHOME="$PREFIX"
export PGPLOT_DIR=/usr/lib/pgplot5
export PGPLOT_FONT=/usr/lib/pgplot5/grfont.dat
export PGPLOT_DEV=\${PGPLOT_DEV:-/xs}
export PGPLOT_BACKGROUND=white
export PGPLOT_FOREGROUND=black
export TEMPO="$PREFIX/src/tempo"
export TEMPO2="$PREFIX/tempo2"
export PSRCAT_FILE="$PREFIX/psrcat/psrcat.db"
export PSRPOPPY="$PREFIX/src/PsrPopPy3"
export VIRTUAL_ENV="$PREFIX/venv"
export OSTYPE=linux
export OMP_NUM_THREADS=\${OMP_NUM_THREADS:-1}
# OpenMPI's hwloc probes the X server (:0) for GPUs and hangs if it refuses; that hung "import pymultinest".
export HWLOC_COMPONENTS=\${HWLOC_COMPONENTS:--gl}
export PATH="$PREFIX/venv/bin:$PREFIX/bin:$PREFIX/tempo2/bin:$PREFIX/src/PsrPopPy3/bin\${PATH:+:\$PATH}"
export LD_LIBRARY_PATH="$PREFIX/lib:$PREFIX/tempo2/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
export LIBRARY_PATH="$PREFIX/lib:$PREFIX/tempo2/lib\${LIBRARY_PATH:+:\$LIBRARY_PATH}"
export CPATH="$PREFIX/include:$PREFIX/tempo2/include\${CPATH:+:\$CPATH}"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig\${PKG_CONFIG_PATH:+:\$PKG_CONFIG_PATH}"
EOF
}

step_python() {
  [ -x "$VIRTUAL_ENV/bin/python" ] || python3 -m venv "$VIRTUAL_ENV"
  pip install --no-cache-dir --upgrade pip setuptools wheel
  pip install --no-cache-dir \
      numpy scipy matplotlib pandas h5py astropy astroquery astroplan \
      fitsio healpy lmfit seaborn ephem pyyaml bitstring tqdm progressbar2 \
      ipython jupyterlab pybind11 mpi4py meson meson-python ninja cython \
      pint-pulsar psrqpy smplotlib
}

# ERFA is the BSD re-implementation of SOFA (same algorithms, iau* -> era*). The SOFA
# site no longer offers a scriptable download, so XLibs (which only needs iauIcrs2g)
# gets a sofa.h / libsofa_c that forward to ERFA.
step_sofa() {
  printf '%s\n' '/* SOFA compatibility shim over ERFA (psrtools) */' \
      '#ifndef SOFA_SHIM_H' '#define SOFA_SHIM_H' '#include <erfa.h>' \
      '#define iauIcrs2g eraIcrs2g' '#define iauG2icrs eraG2icrs' '#endif' > "$PREFIX/include/sofa.h"
  ln -sf "$(ls /usr/lib/*/liberfa.so | head -1)" "$PREFIX/lib/libsofa_c.so"
}

step_tempo2() {
  cd "$SRC"
  rm -rf tempo2
  fetch "$TEMPO2_URL" "$TEMPO2_REF" tempo2
  cd tempo2
  mkdir -p "$TEMPO2"
  rsync -a T2runtime/ "$TEMPO2/"
  sites tempo2 "$TEMPO2"
  ./bootstrap
  ./configure --prefix="$TEMPO2"
  make -j"$JOBS"
  make install
  make -j"$JOBS" plugins
  make plugins-install
  cd "$SRC"
  rm -rf tempo2
}

# tempo reads obsys.dat and its clock/ephemeris files from its source tree, so the
# tree stays at $TEMPO.
step_tempo() {
  cd "$SRC"
  rm -rf tempo
  fetch "$TEMPO_URL" "$TEMPO_REF" tempo
  cd tempo
  sites tempo "$TEMPO" "$TEMPO2"
  ./prepare
  ./configure --prefix="$PREFIX" FFLAGS="-O2 -std=legacy -fallow-argument-mismatch"
  make -j"$JOBS"
  make install
  rm -rf .git
}

step_psrcat() {
  cd "$SRC"
  rm -rf psrcat_tar psrcat_pkg.tar.gz
  curl -fsSL -O https://www.atnf.csiro.au/research/pulsar/psrcat/downloads/psrcat_pkg.tar.gz
  tar xzf psrcat_pkg.tar.gz
  cd psrcat_tar
  gcc $OLDC -o "$PREFIX/bin/psrcat" ./*.c -lm   # -fcommon for GCC >= 10
  mkdir -p "$PREFIX/psrcat"
  cp psrcat.db "$PREFIX/psrcat/"
  echo "psrcat         $(date -u +%F)   https://www.atnf.csiro.au/research/pulsar/psrcat/" >> "$PREFIX/VERSIONS"
  cd "$SRC"
  rm -rf psrcat_tar psrcat_pkg.tar.gz
}

step_splinter() {   # PSRCHIVE dependency
  cd "$SRC"
  rm -rf splinter
  fetch "$SPLINTER_URL" "$SPLINTER_REF" splinter
  cmake -S splinter -B splinter/build -DCMAKE_INSTALL_PREFIX="$PREFIX" \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5
  cmake --build splinter/build -j"$JOBS"
  cmake --install splinter/build
  rm -rf splinter
}

step_psrxml() {
  cd "$SRC"
  rm -rf psrxml
  fetch "$PSRXML_URL" "$PSRXML_REF" psrxml
  cd psrxml
  autoreconf --install --force --warnings=none
  ./configure --prefix="$PREFIX" CFLAGS="$OLDC"
  make -j"$JOBS"
  make install
  cd "$SRC"
  rm -rf psrxml
}

step_psrchive() {   # official GitLab; fetch.sh pulls the epsic/meal submodules
  cd "$SRC"
  rm -rf psrchive
  fetch "$PSRCHIVE_URL" "$PSRCHIVE_REF" psrchive
  cd psrchive
  ./bootstrap
  mkdir build
  cd build
  # SPLINTER's headers live in include/SPLINTER; PSRCHIVE's link test forgets that path.
  # LIBS: psrwhite uses OpenMP; static libpsrxml.a is linked after -lxml2, which --as-needed drops.
  # Ubuntu keeps libX11 in the multiarch dir, which PSRCHIVE's X11 check doesn't search.
  ../configure --prefix="$PREFIX" --enable-shared PYTHON="$VIRTUAL_ENV/bin/python" \
      --x-libraries="/usr/lib/$(gcc -dumpmachine)" CPPFLAGS="-I$PREFIX/include/SPLINTER" LIBS="-lgomp -lxml2"
  make -j"$JOBS"
  make install
  echo "$PREFIX/lib/python$(pyver)/site-packages" > "$(pysite)/psrchive.pth"
  cd "$SRC"
  rm -rf psrchive
}

step_dal() {   # LOFAR HDF5 beam-formed data, for DSPSR's lofar_dal backend
  cd "$SRC"
  rm -rf DAL
  fetch "$DAL_URL" "$DAL_REF" DAL
  # DAL builds with "-ansi" (= C++98); HDF5 1.14's headers need C++11 or later.
  sed -i 's/ -ansi -pedantic//' DAL/dal/CMakeLists.txt
  cmake -S DAL -B DAL/build -DCMAKE_INSTALL_PREFIX="$PREFIX" \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DDAL_PYTHON_BINDINGS=OFF -DDAL_GENERATE_DOCS=OFF -DDAL_BUILD_TESTING=OFF
  cmake --build DAL/build -j"$JOBS"
  cmake --install DAL/build
  rm -rf DAL
}

step_dspsr() {
  cd "$SRC"
  rm -rf dspsr
  fetch "$DSPSR_URL" "$DSPSR_REF" dspsr
  sites dspsr dspsr "$TEMPO2"
  cd dspsr
  ./bootstrap
  mkdir build
  cd build
  # No "dada" backend: it is the PSRDADA ring-buffer client (needs PSRDADA). DADA files are still read (Kernel/Classes/DADAFile).
  echo "sigproc dummy fits vdif ska1 cpsr2 kat uwb lofar_dal lwa mwa guppi gmrt lump" > backends.list
  local arch; arch=$(gcc -dumpmachine)
  # lofar_dal's Makefile.am reads DAL's location only from the environment.
  export LOFAR_DAL_INSTALL_PREFIX="$PREFIX"
  # --with-hdf5-*dir: a bare --with-hdf5 makes the HDF5 dir literally "yes".
  # CFLAGS: old C (GUPPI hget.c) breaks under GCC 15's C23 default.
  # --disable-python: the SWIG wrapper includes numpy/noprefix.h, removed in NumPy 2.
  ../configure --prefix="$PREFIX" --enable-shared \
      --with-psrxml-dir="$PREFIX" --x-libraries="/usr/lib/$arch" \
      --with-hdf5-incdir=/usr/include/hdf5/serial --with-hdf5-libdir="/usr/lib/$arch/hdf5/serial" \
      CPPFLAGS="-I$PREFIX/include -I/usr/include/hdf5/serial" \
      LDFLAGS="-L$PREFIX/lib -L/usr/lib/$arch/hdf5/serial" \
      CFLAGS="-O2 -std=gnu17" --disable-python
  make -j"$JOBS"
  make install
  cd "$SRC"
  rm -rf dspsr
}

step_sigproc() {
  cd "$SRC"
  rm -rf sigproc
  fetch "$SIGPROC_URL" "$SIGPROC_REF" sigproc
  sites sigproc sigproc "$TEMPO2"
  cd sigproc
  # malloc(strlen(s)) leaves no room for the NUL; Ubuntu's FORTIFY build aborts
  # (e.g. "header -telescope": buffer overflow detected). Allocate the extra byte.
  grep -rlE 'malloc\(strlen\([a-z_]+\)\)' src | xargs -r sed -i -E 's/malloc\(strlen\(([a-z_]+)\)\)/malloc(strlen(\1)+1)/g'
  if grep -rqE 'malloc\(strlen\([a-z_]+\)\)' src; then echo "sigproc: malloc fix incomplete"; return 1; fi
  ./bootstrap
  ./configure --prefix="$PREFIX" --enable-shared CFLAGS="$OLDC" FFLAGS="-O2 -std=legacy"
  make -j"$JOBS"
  make install
  cd "$SRC"
  rm -rf sigproc
}

step_psrsalsa() {   # builds in-tree into its own bin/
  cd "$SRC"
  rm -rf psrsalsa
  fetch "$PSRSALSA_URL" "$PSRSALSA_REF" psrsalsa
  cd psrsalsa
  make -j"$JOBS" CFLAGS_EXTRA="$OLDC"
  cp -a bin/. "$PREFIX/bin/"
  rm -rf .git
}

step_presto() {
  cd "$SRC"
  rm -rf presto
  fetch "$PRESTO_URL" "$PRESTO_REF" presto
  cd presto
  sites presto . "$TEMPO2"
  meson setup build --prefix="$PREFIX" --libdir=lib
  meson compile -C build
  meson install -C build
  cd python
  pip install --no-cache-dir .
  cd "$SRC"
  rm -rf presto
}

# PRESTO plots -> JPEG: move the plotting tools aside and put wrappers in their
# place that convert each .ps they write to .jpg (scripts/presto-jpg-wrapper.sh).
step_presto_jpg() {
  mkdir -p "$PREFIX/libexec/presto"
  install -m755 "$PREFIX/scripts/ps2jpg.sh" "$PREFIX/bin/ps2jpg.sh"
  local t src
  for t in prepfold rfifind show_pfd single_pulse_search.py; do
    if [ ! -e "$PREFIX/libexec/presto/$t" ]; then
      src=$(command -v "$t") || { echo "PRESTO tool $t not found"; return 1; }
      mv "$src" "$PREFIX/libexec/presto/$t"
    fi
    install -m755 "$PREFIX/scripts/presto-jpg-wrapper.sh" "$PREFIX/bin/$t"
  done
}

step_psrfits() {
  cd "$SRC"
  rm -rf psrfits_utils psrfits2psrfits
  fetch "$PSRFITS_UTILS_URL" "$PSRFITS_UTILS_REF" psrfits_utils
  cd psrfits_utils
  sed -i 's|-Werror foreign|-Werror foreign -Wno-extra-portability|' configure.ac
  ./prepare
  ./configure --prefix="$PREFIX" CFLAGS="$OLDC"
  make -j"$JOBS"
  make install
  cd "$SRC"
  rm -rf psrfits_utils
  fetch "$PSRFITS2PSRFITS_URL" "$PSRFITS2PSRFITS_REF" psrfits2psrfits
  cd psrfits2psrfits
  # It opens a PSRFITS v3.4 search-mode template from SRCDIR at run time, but that file
  # was never in its repository. Use psrfits_utils' GUPPI v3.4 search template (same
  # layout) under the expected name, somewhere that survives the build.
  # sla.c wraps the old PRESTO SLALIB, but nothing calls it, so leave it out of the link.
  mkdir -p "$PREFIX/share/psrfits2psrfits"
  cp "$PREFIX/share/guppi_PSRFITS_v3.4_search_template.txt" \
     "$PREFIX/share/psrfits2psrfits/WAPP_PSRFITS_v3.4_search_template.txt"
  make SRCDIR="$PREFIX/share/psrfits2psrfits" OTHERINCLUDE=/usr/include OTHERLINK=-lcfitsio \
       OBJS1="vectors.o write_psrfits.o rescale.o read_psrfits.o" CC="gcc -fcommon -fpermissive"
  install -m755 psrfits2psrfits "$PREFIX/bin/"
  cd "$SRC"
  rm -rf psrfits2psrfits
}

step_multinest() {
  cd "$SRC"
  rm -rf MultiNest PyMultiNest
  fetch "$MULTINEST_URL" "$MULTINEST_REF" MultiNest
  cmake -S MultiNest -B MultiNest/build -DCMAKE_INSTALL_PREFIX="$PREFIX" \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DCMAKE_Fortran_FLAGS="-std=legacy -fallow-argument-mismatch"
  # Serial: its shared/static/MPI targets write the same .mod files and race under -j.
  cmake --build MultiNest/build -j1
  cmake --install MultiNest/build
  rm -rf MultiNest
  fetch "$PYMULTINEST_URL" "$PYMULTINEST_REF" PyMultiNest
  pip install --no-cache-dir ./PyMultiNest
  rm -rf PyMultiNest
}

# XLibs (upstream + the OwenJohnsons DM constant), PlotX, PulsarX, BasebandX, TransientX.
# Boost >= 1.89 has no separate libboost_system (it became header-only); PulsarX
# still links -lboost_system, so provide an empty stand-in.
step_xsuite() {
  if [ ! -e /usr/lib/"$(gcc -dumpmachine)"/libboost_system.so ]; then
    echo 'void psrtools_boost_system_stub(void) {}' > "$SRC/stub.c"
    gcc -shared -fPIC -o "$PREFIX/lib/libboost_system.so" "$SRC/stub.c" && rm "$SRC/stub.c"
  fi
  cd "$SRC"
  local p var name url ref
  for p in XLIBS:XLibs PLOTX:PlotX PULSARX:PulsarX BASEBANDX:BasebandX TRANSIENTX:TransientX; do
    var=${p%%:*}; name=${p##*:}; url=${var}_URL; ref=${var}_REF
    rm -rf "$name" && fetch "${!url}" "${!ref}" "$name"
    if [ "$name" = XLibs ]; then
      sites xlibs XLibs "$TEMPO2"
      # The one change in OwenJohnsons/XLibs (7d5cfbf): the precise dispersion constant.
      # Applied to upstream XLibs, which current PulsarX needs (dm_precision etc.).
      sed -i 's|^#define CONST_DM (1./2.41e-4)$|#define CONST_DM 4.148808e3  // s * MHz^2 / (pc cm^-3)|' XLibs/include/constants.h
      grep -q '^#define CONST_DM 4.148808e3' XLibs/include/constants.h \
        || { echo "XLibs: could not apply the DM constant change"; return 1; }
    fi
    # configure.ac hardcodes CXXFLAGS='-std=c++11 -O3' (ignoring ours); Boost 1.90 needs >= C++14.
    sed -i "s/^CXXFLAGS='-std=c++11 -O3'$/CXXFLAGS='-std=c++17 -O3'/" "$name/configure.ac"
    if grep -q 'std=c++11' "$name/configure.ac"; then echo "$name: could not raise the C++ standard"; return 1; fi
    (
      cd "$name"
      ./bootstrap
      ./configure --prefix="$PREFIX" CPPFLAGS="-I$PREFIX/include" LDFLAGS="-L$PREFIX/lib"
      make -j"$JOBS"
      make install
    )
  done
  # setup.py imports pybind11 without declaring it, so build against the venv.
  pip install --no-cache-dir setuptools wheel
  (cd PulsarX/python && pip install --no-cache-dir --no-build-isolation .)
  rm -rf XLibs PlotX PulsarX BasebandX TransientX
}

step_sigpyproc() {
  cd "$SRC"
  rm -rf sigpyproc3
  fetch "$SIGPYPROC_URL" "$SIGPYPROC_REF" sigpyproc3
  sites sigpyproc sigpyproc3 "$TEMPO2"
  pip install --no-cache-dir ./sigpyproc3
  rm -rf sigpyproc3
}

# Runs in place (the README's recommended route). Its makefile misses
# libgetseed.so, which radialmodels.py loads, so build that too.
step_psrpoppy() {
  cd "$SRC"
  rm -rf PsrPopPy3
  fetch "$PSRPOPPY_URL" "$PSRPOPPY_REF" PsrPopPy3
  cd PsrPopPy3/psrpoppy/fortran
  make
  gfortran -O2 -fPIC -fno-second-underscore -std=legacy -c getseed.f clock.f
  gfortran -shared -fno-second-underscore -o libgetseed.so getseed.o clock.o
  rm -f ./*.o
  cd ../..
  rm -rf .git
  echo "$SRC/PsrPopPy3" > "$(pysite)/psrpoppy.pth"
}

# ----------------------------------------------------------------------
if [ "${1:-}" = "--list" ]; then printf '%s\n' "${STEPS[@]}"; exit 0; fi
todo=("$@"); [ ${#todo[@]} -gt 0 ] || todo=("${STEPS[@]}")
for s in "${todo[@]}"; do
  declare -F "step_$s" >/dev/null || { echo "unknown step '$s' (try --list)"; exit 2; }
done
mkdir -p "$PREFIX"
[ -f "$PREFIX/env.sh" ] || step_env
for s in "${todo[@]}"; do
  log "$s"
  # shellcheck source=/dev/null
  source "$PREFIX/env.sh"
  ( set -euo pipefail; "step_$s" )
done
log "done: ${todo[*]}"
