# psrtools on Ubuntu 26.04 LTS
#
# One environment with: tempo, tempo2, PSRCHIVE, DSPSR, PRESTO, SIGPROC, sigpyproc3,
# PSRSALSA, psrcat, psrfits_utils, psrfits2psrfits, psrXML, DAL, the ypmen *X suite
# (TransientX, PulsarX, BasebandX, PlotX, XLibs), MultiNest/PyMultiNest, PsrPopPy3,
# PINT and a Python 3 science stack, plus extra telescopes (OVRO-LWA, DSA-110 and the
# LOFAR international stations, with their SIGPROC telescope_ids) registered in tempo,
# tempo2, PRESTO, SIGPROC, DSPSR, XLibs and sigpyproc3.
#
# Build:   docker build -t psrtools:26.04 .
# Run:     docker run --rm -it -v "$PWD":/work psrtools:26.04
#
# The build steps live in install.sh (shared with native installs); each step is its
# own layer below so a failure only re-runs from that step. Versions: versions.env.

FROM ubuntu:26.04 AS base
LABEL org.opencontainers.image.title="psrtools" \
      org.opencontainers.image.description="Pulsar software suite (tempo/tempo2/PSRCHIVE/DSPSR/PRESTO/TransientX/...) on Ubuntu 26.04"
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8

COPY packages.txt /tmp/packages.txt
RUN apt-get update \
    && grep -v '^#' /tmp/packages.txt | xargs apt-get install -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/* /tmp/packages.txt

# Same values install.sh writes to /opt/pulsar/env.sh, so non-login shells
# (docker run <cmd>) get them too.
ENV PREFIX=/opt/pulsar \
    PSRHOME=/opt/pulsar \
    PGPLOT_DIR=/usr/lib/pgplot5 \
    PGPLOT_FONT=/usr/lib/pgplot5/grfont.dat \
    PGPLOT_DEV=/xs \
    PGPLOT_BACKGROUND=white \
    PGPLOT_FOREGROUND=black \
    TEMPO=/opt/pulsar/src/tempo \
    TEMPO2=/opt/pulsar/tempo2 \
    PSRCAT_FILE=/opt/pulsar/psrcat/psrcat.db \
    PSRPOPPY=/opt/pulsar/src/PsrPopPy3 \
    VIRTUAL_ENV=/opt/pulsar/venv \
    OSTYPE=linux \
    OMP_NUM_THREADS=1 \
    HWLOC_COMPONENTS=-gl \
    PATH=/opt/pulsar/venv/bin:/opt/pulsar/bin:/opt/pulsar/tempo2/bin:/opt/pulsar/src/PsrPopPy3/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LD_LIBRARY_PATH=/opt/pulsar/lib:/opt/pulsar/tempo2/lib \
    LIBRARY_PATH=/opt/pulsar/lib:/opt/pulsar/tempo2/lib \
    CPATH=/opt/pulsar/include:/opt/pulsar/tempo2/include \
    PKG_CONFIG_PATH=/opt/pulsar/lib/pkgconfig

FROM base AS build
WORKDIR /opt/psrtools-build
COPY versions.env install.sh ./
COPY scripts/ scripts/
COPY sites/   sites/
COPY tests/   tests/
RUN ./install.sh env python sofa
RUN ./install.sh tempo2
RUN ./install.sh tempo
RUN ./install.sh psrcat
RUN ./install.sh splinter
RUN ./install.sh psrxml
RUN ./install.sh psrchive
RUN ./install.sh dal
RUN ./install.sh dspsr
RUN ./install.sh sigproc
RUN ./install.sh psrsalsa
RUN ./install.sh presto presto_jpg
RUN ./install.sh psrfits
RUN ./install.sh multinest
RUN ./install.sh xsuite
RUN ./install.sh sigpyproc
RUN ./install.sh psrpoppy
RUN ln -s /opt/pulsar/env.sh /etc/profile.d/psrtools.sh

# Unprivileged user; UID/GID default to 1000 so files written to bind mounts
# belong to the usual first user on the host.
ARG UID=1000
ARG GID=1000
RUN (getent passwd "$UID" | cut -d: -f1 | xargs -r userdel -r) 2>/dev/null; \
    groupadd -f -g "$GID" psr && useradd -m -u "$UID" -g "$GID" -s /bin/bash psr \
    && mkdir -p /work && chown psr:psr /work
USER psr
RUN /opt/pulsar/tests/smoke.sh
WORKDIR /work
CMD ["bash", "-l"]
