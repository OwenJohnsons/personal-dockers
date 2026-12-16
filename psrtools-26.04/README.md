# psrtools for Ubuntu 26.04

One environment containing the pulsar software suite, buildable as a Docker image
or installed natively on an Ubuntu 26.04 machine from the same script (`install.sh`).

| Area | Packages |
|---|---|
| Timing | tempo, tempo2 (IPTA, with plugins), PINT, psrcat |
| Folding / archives | PSRCHIVE (+ Python bindings), DSPSR, psrXML, DAL v3 from ASTRON (LOFAR HDF5, incl. 8-bit) |
| Searching | PRESTO, TransientX, PulsarX, BasebandX, PlotX, XLibs (upstream + the precise DM constant from the OwenJohnsons fork) |
| Data formats | SIGPROC, sigpyproc3, psrfits_utils, psrfits2psrfits |
| Analysis | PSRSALSA, MultiNest + PyMultiNest, PsrPopPy3 |
| Python | numpy, scipy, astropy, astroplan, astroquery, matplotlib, pandas, h5py, fitsio, healpy, lmfit, psrqpy, smplotlib, jupyterlab, ... |

Everything goes under one prefix (default `/opt/pulsar`). Every source is pinned in
`versions.env`; `$PREFIX/VERSIONS` records exactly what was built.

## Docker

```bash
docker build -t psrtools:26.04 .
docker run --rm -it -v "$PWD":/work psrtools:26.04          # shell in /work
docker run --rm -it -e DISPLAY -v /tmp/.X11-unix:/tmp/.X11-unix psrtools:26.04   # with PGPLOT /xs windows
```

The image is 5.5 GB on disk (1.4 GB compressed content). A clean build takes about
100 minutes on a 12-core machine, and the smoke tests run as the last build step.

The image runs as user `psr` (UID/GID 1000 by default, so files written to bind
mounts are owned by the usual first host user; change with `--build-arg UID=...`).
The build finishes with `tests/smoke.sh`; a failing test fails the build.

## Podman

The same Dockerfile builds with Podman (`sudo apt-get install podman` on Ubuntu).

### Build with Podman

```bash
podman build --format docker -t psrtools:26.04 .
```

`--format docker` matters: Podman's default OCI image format ignores the `SHELL`
instruction, which the build relies on (`bash -o pipefail`). Without it the build
prints `SHELL is not supported for OCI image format` and runs steps under `/bin/sh`.

### Run with Podman

```bash
podman run --rm -it --userns=keep-id -v "$PWD":/work:Z psrtools:26.04
```

- `--userns=keep-id` maps your host user onto the container's `psr` user, so files
  written in `/work` are owned by you. Rootless Podman otherwise maps container
  UIDs into a subordinate range and you'd get files owned by an odd UID.
- `:Z` relabels the mount for SELinux (Fedora/RHEL hosts); harmless on Ubuntu.
- PGPLOT/X11 windows: add `-e DISPLAY -v /tmp/.X11-unix:/tmp/.X11-unix`.

### Move an image already built with Docker into Podman

No rebuild needed; export it from Docker and load it into Podman:

```bash
docker save psrtools:26.04 | podman load
# or via a file, e.g. to copy to another machine:
docker save psrtools:26.04 | gzip > psrtools-26.04.tar.gz
podman load -i psrtools-26.04.tar.gz
```

Podman stores it as `localhost/psrtools:26.04`; run it as above.

## Native install (Ubuntu 26.04)

The native install runs exactly the same `install.sh` as the Docker build, so you get
the same versions, patches and extra telescopes. It needs Ubuntu 26.04 (other releases
have different compiler/library versions and are untested), about 1.1 GB for the apt
packages plus 2.2 GB in `/opt/pulsar`, and about 20 minutes of build time on a 12-core
machine. Only steps 1 and 2 need `sudo`; the build itself runs as your normal user.

### 1. Install the system packages

```bash
cd ~/Scripts/personal-dockers/psrtools-26.04
sudo apt-get update
grep -v '^#' packages.txt | sudo xargs apt-get install -y --no-install-recommends
```

### 2. Create the install directory

The default prefix is `/opt/pulsar`, the same as in the Docker image, so paths in
scripts work in both. Make it owned by you:

```bash
sudo install -d -o "$USER" -g "$USER" /opt/pulsar
```

No sudo? Install somewhere you own instead and use that path everywhere below:

```bash
export PREFIX=$HOME/pulsar
```

### 3. Build everything

```bash
./install.sh 2>&1 | tee install.log
```

Run it inside `tmux` (or `screen`) if you're connected over SSH, so a dropped
connection doesn't stop the build. Steps run in this order:

```
env python sofa tempo2 tempo psrcat splinter psrxml psrchive dal dspsr sigproc
psrsalsa presto presto_jpg psrfits multinest xsuite sigpyproc psrpoppy
```

If a step fails, fix the cause and re-run from that step only; earlier steps don't need
repeating, e.g.:

```bash
./install.sh dspsr sigproc psrsalsa presto presto_jpg psrfits multinest xsuite sigpyproc psrpoppy
```

`JOBS=4 ./install.sh ...` limits parallel compilation if the machine runs out of memory.

### 4. Set up your shell

Everything is configured by one file. Add it to `~/.bashrc` so every new shell gets it:

```bash
echo 'source /opt/pulsar/env.sh' >> ~/.bashrc
source /opt/pulsar/env.sh
```

It sets `PATH`, `LD_LIBRARY_PATH`, `TEMPO`, `TEMPO2`, `PSRCAT_FILE`, `PGPLOT_*` and
activates the Python environment in `/opt/pulsar/venv` (`python`, `pip` and
`ipython` then refer to it). If you'd rather not change every shell, source it only
when needed, e.g. with an alias: `alias psrenv='source /opt/pulsar/env.sh'`.

If you also use conda, don't source `env.sh` while a conda environment is active;
the two Python environments and library paths will conflict.

### 5. Check it works

```bash
/opt/pulsar/tests/smoke.sh
```

This checks every program starts, every Python package imports, the extra
telescopes resolve in tempo, tempo2, PRESTO, SIGPROC, DSPSR and sigpyproc3, and that
PRESTO's JPEG conversion works. It ends with `All smoke tests passed.`

### Updating, changing versions, uninstalling

- Re-run any step to rebuild it, e.g. `./install.sh presto presto_jpg`.
- Use a different version for one package by overriding its pin from
  `versions.env`, e.g. `PRESTO_REF=master ./install.sh presto presto_jpg`, or edit
  `versions.env` to make it permanent.
- Refresh the pulsar catalogue: `./install.sh psrcat`.
- After editing `sites/sites.json`, rebuild the packages that use it:
  `./install.sh env tempo2 tempo dspsr sigproc presto presto_jpg xsuite sigpyproc`.
- `/opt/pulsar/VERSIONS` lists the commit of everything installed.
- Uninstall: `rm -rf /opt/pulsar` and remove the `source` line from `~/.bashrc`.
  The apt packages can stay; they're ordinary Ubuntu libraries.

## Extra telescopes

`sites/sites.json` is the single source of truth; `sites/add_sites.py` applies it to
each package during the build.

| Site | Code (tempo / PRESTO / tempo2 alias) | tempo2 | SIGPROC `telescope_id` | Position |
|---|---|---|---|---|
| OVRO-LWA | `OL` | `OVRO_LWA` / `ovrolwa` (new) | 352 | OVRO documentation via pyuvdata |
| DSA-110 | `DS` | `DSA110` / `dsa110` (new) | 110 | OVRO GNSS survey of the T centre, via astropy |
| IE613 (I-LOFAR) | `I3` | `IE613` / `IElfr` | 1613 | tempo2 |
| DE601–DE605, FR606, SE607, UK608, DE609, FI609, PL610–612, LV614 | `D1`–`D5`, `F6`, `S7`, `U8`, `D9`, `F9`, `P0`–`P2`, `L4` | already in tempo2 | – | tempo2 |

- **tempo2**: OVRO-LWA and DSA-110 are added to `observatories.dat`, with zero-offset
  GPS clock files (`ovrolwa2gps.clk`, `dsa1102gps.clk`); every site gets its 2-letter
  code as an alias. tempo2 matches site names case-insensitively.
- **tempo**: all sites are added to `obsys.dat` (it previously only knew the LOFAR core).
  They have no one-character code, so use the 2-letter code. Sites without clock files
  produce tempo's usual "No clock corr" warning.
- **PRESTO**: sites are added to its barycentering table (`observatories.c`), the
  telescope-name lookup (`misc_utils.c` and its Python mirror) and prepfold's polyco
  table. Previously all LOFAR data was barycentred at the core, which for an
  international station is wrong by up to a few ms.
- **SIGPROC `telescope_id`** 352 / 110 / 1613 are mapped to OVRO-LWA / DSA-110 / IE613 in
  PRESTO, SIGPROC, DSPSR (both directions), XLibs (both directions; PulsarX passes the
  name to tempo2) and sigpyproc3.
- The 2-letter codes and the three SIGPROC ids are local conventions, checked at build
  time not to collide with any existing code in each package.

To add a site: add it to `sites/sites.json` and rebuild.

## PRESTO plots as JPEG

`prepfold`, `rfifind`, `show_pfd` and `single_pulse_search.py` are wrapped so that each
PostScript plot they write is converted to `.jpg` (Ghostscript, 150 dpi) and the `.ps`
removed. The real programs are in `$PREFIX/libexec/presto/`.

| Variable | Effect |
|---|---|
| `PRESTO_KEEP_PS=1` | keep the `.ps` as well |
| `PRESTO_NO_JPG=1` | original behaviour |
| `PS2JPG_DPI`, `PS2JPG_Q` | resolution and JPEG quality |

`ps2jpg.sh file.ps ...` converts any PGPLOT PostScript by hand.

## Notes and differences from the older images

- PSRCHIVE and DSPSR come from the official GitLab repositories
  (`gitlab.com/pulsar-astronomy`). PSRCHIVE now needs its `epsic`/`meal` submodules.
- tempo2 comes from `github.com/ipta/tempo2` (newer than Bitbucket).
- SOFA is provided by ERFA (same algorithms, BSD licence) through a small `sofa.h` /
  `libsofa_c.so` shim, because the SOFA site no longer offers a scriptable download.
  XLibs uses it for Galactic coordinates; the older TransientX image built without it.
- GCC 15 defaults to C23, so older C packages are built with `-std=gnu17 -fcommon`.
- Boost 1.90 has no separate `libboost_system`; an empty stand-in satisfies PulsarX's link line.
- DSPSR is built without the `dada` backend (the PSRDADA shared-memory client, which
  needs PSRDADA; DADA *files* are still read) and without its Python bindings (its
  SWIG wrapper uses `numpy/noprefix.h`, removed in NumPy 2). PSRCHIVE's Python
  bindings are unaffected.
- DAL is ASTRON's v3 (`git.astron.nl/ro/dal2`), which DSPSR's LOFAR reader needs for
  8-bit beam-formed data; the GitHub DAL is older.
- XLibs is upstream `ypmen/XLibs` (current PulsarX needs its `dm_precision`) with the
  one change from `OwenJohnsons/XLibs` applied: `CONST_DM 4.148808e3`.
- The X-suite builds as C++17 (its `configure.ac` forces C++11, too old for Boost 1.90)
  and with `-mavx2 -mfma`, so it needs a CPU with AVX2.
- SIGPROC: fixed an off-by-one (`malloc(strlen(s))`) that makes `header` abort on
  Ubuntu's hardened builds ("buffer overflow detected").
- psrfits2psrfits only converts 16-bit WAPP/PALFA-style PSRFITS (e.g. not DSPSR's
  `digifits` output). The `WAPP_PSRFITS_v3.4_search_template.txt` it references was never
  in its repository; the GUPPI v3.4 template is installed under that name.
- `HWLOC_COMPONENTS=-gl` is set: otherwise, on a machine running a desktop, OpenMPI's
  hwloc tries the X server for GPUs and hangs (seen as `import pymultinest` never returning).
- PsrPopPy3's commands are `populate`, `dosurvey`, `evolve`, ... (on `PATH`).
- Not carried over from mserylak/pulsar_docker: Python 2-only tools (coast_guard,
  pyslalib), ds9/fv binaries, and general libraries now provided by Ubuntu packages.
