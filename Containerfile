# LIGGGHTS-PFM + OpenFOAM 6 + CFDEMcoupling-PFM on Debian 12.
# Everything is built by install_cfdem.sh, installed under /opt/cfdem.
#
# LIGGGHTS is built with VTK (Debian libvtk9-dev), so dump custom/vtk works.
#
# Build (Docker or Podman), from the repository root (the build context must contain install_cfdem.sh):
#   docker build -t cfdem-pfm:24.01-of6 .
#   docker build --build-arg JOBS=8 ...          fewer parallel compile jobs
#   podman build --build-arg NOOP_CHOWN=1 ...    rootless Podman without a
#                                                subuid range (see below)
#
# Use (the image's entry point loads the OpenFOAM/CFDEM environment first):
#   docker run --rm -it -v "$PWD":/work cfdem-pfm:24.01-of6
#   docker run --rm -v "$PWD":/work cfdem-pfm:24.01-of6 \
#       mpirun -np 4 cfdemSolverPiso -parallel
# Add  --user $(id -u):$(id -g)  so that files written to /work belong to you.

FROM docker.io/library/debian:12

ENV DEBIAN_FRONTEND=noninteractive

# NOOP_CHOWN=1: rootless Podman with a single user-ID mapping cannot run
# chown/chgrp, which some package scripts (openssh-client) need. The real
# binaries are replaced by stubs only while packages are installed.
ARG NOOP_CHOWN=0
RUN set -e; \
    echo 'APT::Sandbox::User "root";' > /etc/apt/apt.conf.d/99sandbox; \
    if [ "$NOOP_CHOWN" = 1 ]; then \
        for c in chown chgrp; do \
            dpkg-divert --local --rename --add /usr/bin/$c; \
            printf '#!/bin/sh\nexit 0\n' > /usr/bin/$c; chmod +x /usr/bin/$c; \
        done; \
    fi; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        build-essential git cmake openmpi-bin libopenmpi-dev m4 python3 \
        zlib1g-dev flex libfl-dev bc ca-certificates less procps libvtk9-dev; \
    if [ "$NOOP_CHOWN" = 1 ]; then \
        for c in chown chgrp; do \
            rm /usr/bin/$c; dpkg-divert --local --rename --remove /usr/bin/$c; \
        done; \
    fi; \
    rm -rf /var/lib/apt/lists/*

# Open MPI: allow running as root, and do not rely on ptrace (not permitted in
# most containers). USER selects the CFDEMcoupling user directory.
ENV USER=cfdem \
    PREFIX=/opt/cfdem \
    OMPI_ALLOW_RUN_AS_ROOT=1 \
    OMPI_ALLOW_RUN_AS_ROOT_CONFIRM=1 \
    OMPI_MCA_btl_vader_single_copy_mechanism=none \
    OMPI_MCA_rmaps_base_oversubscribe=1

ARG JOBS=16
COPY install_cfdem.sh /usr/local/bin/install_cfdem.sh
RUN JOBS=$JOBS bash /usr/local/bin/install_cfdem.sh \
    || { tail -n 80 /opt/cfdem/CFDEM/install-logs/*.log; exit 1; }

RUN printf '#!/bin/bash\n# env.sh must not see our arguments: OpenFOAM bashrc parses "$@"\nargs=("$@"); set --\nsource /opt/cfdem/CFDEM/env.sh < /dev/null\nexec "${args[@]}"\n' \
        > /usr/local/bin/cfdem-entrypoint \
    && chmod +x /usr/local/bin/cfdem-entrypoint \
    && mkdir -p /work && chmod 777 /work
WORKDIR /work
ENTRYPOINT ["/usr/local/bin/cfdem-entrypoint"]
CMD ["bash"]
