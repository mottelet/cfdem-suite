# cfdem-suite

Scripts to build, and to run in a container, the CFD-DEM toolchain:

| Component             | Version                                   |
|-----------------------|-------------------------------------------|
| LIGGGHTS-PFM          | 24.01 (commit `d075b97`), built with VTK  |
| OpenFOAM Foundation   | 6 (commit `47517f2`, patched for GCC 12)  |
| CFDEMcoupling-PFM     | 24.01 (commit `71aceddc`)                 |

The upstream sources are downloaded at build time; the pinned commits are at
the top of `install_cfdem.sh`. This repository only contains the build recipe.

## Quick start: use the ready-made image

A prebuilt image (x86_64 Linux, Docker or Podman, about 1.7 GB to download) is
published on the GitHub Container Registry, so you don't need to build anything.
The commands below use `docker`. **On a machine with Podman and no `docker`
command, put `alias docker=podman` in your `~/.bashrc`** and everything works
unchanged (rootless Podman needs no `--user`):

    docker pull ghcr.io/mottelet/cfdem-pfm:24.01-of6
    docker tag  ghcr.io/mottelet/cfdem-pfm:24.01-of6 cfdem-pfm:24.01-of6

    # copy a tutorial into a folder of yours and work on it from the container
    mkdir -p ~/cfdem-work && cd ~/cfdem-work
    docker run --rm -v "$PWD":/work cfdem-pfm:24.01-of6 \
        cp -r /opt/cfdem/CFDEM/CFDEMcoupling/tutorials/cfdemSolverPiso/ErgunTestMPI /work/
    cd ErgunTestMPI
    docker run --rm -it -v "$PWD":/work/case -w /work/case cfdem-pfm:24.01-of6

Inside the container, OpenFOAM, LIGGGHTS and the CFDEM solvers are ready to use
(`blockMesh`, `mpirun -np 4 liggghts -in ...`, `mpirun -np 4 cfdemSolverPiso -parallel`).
On Linux with Docker add `--user $(id -u):$(id -g)`; with SELinux use `-v ...:/work:Z`.

**Step-by-step instructions, ParaView post-processing and troubleshooting:
[docs/docker-user-guide.md](docs/docker-user-guide.md).**

## Contents

* `install_cfdem.sh` — downloads and builds everything under `$PREFIX`
  (default `$HOME`) without root, then runs the Ergun tutorial as a test.
  Tested on Debian 12 and Rocky Linux 9. See the header of the script for the
  options (`PREFIX`, `JOBS`, `SKIP_TEST`, `VTK_DIR`). Then `source $PREFIX/CFDEM/env.sh`.
* `Containerfile` — Debian 12 image that runs the script (VTK from Debian).
* `docs/docker-user-guide.md` — how end users load the image and run test cases.
* `podman-nodal/storage.conf.example` — Podman storage settings needed on a
  machine with rootless Podman, no subuid range and a small NFS home.

## Native build

    bash install_cfdem.sh                    # needs git gcc g++ make cmake mpicxx m4 python3 zlib.h
    PREFIX=~/cfdem JOBS=8 bash install_cfdem.sh

About 1 to 2 hours and 5 GB. LIGGGHTS's `granular_styles.cpp` alone takes ~20 min.

## Image

    docker build --build-arg JOBS=8 -t cfdem-pfm:24.01-of6 .
    # rootless Podman without subuid range (see the Containerfile header):
    CONTAINERS_STORAGE_CONF=$PWD/podman-nodal/storage.conf podman build \
        --build-arg NOOP_CHOWN=1 -t cfdem-pfm:24.01-of6 .
    docker tag cfdem-pfm:24.01-of6 ghcr.io/mottelet/cfdem-pfm:24.01-of6
    docker push ghcr.io/mottelet/cfdem-pfm:24.01-of6    # needs: gh auth refresh -s write:packages
    docker save cfdem-pfm:24.01-of6 | gzip > cfdem-pfm-24.01-of6.tar.gz   # offline copy

## Known points

* OpenFOAM 6 with GCC 12: `OSHA1stream` needs an `overflow()` (backport of the
  OpenFOAM-9 fix); the script applies it, otherwise the coupled run fails at the
  first time step with an `OSHA1stream.sinkFile_` error.
* `env.sh` puts our `libliggghts.so` first in `LD_LIBRARY_PATH`, so that another
  LIGGGHTS in a site-wide path cannot shadow it.
* With VTK 9, LIGGGHTS's CMake would link all VTK modules (pulling Qt5); the
  script restricts it to the modules LIGGGHTS uses.
* The tutorials' `Allrun.sh` deletes the results at the end; see the user guide
  for the explicit commands.

## License

The scripts and documentation of this repository are under the BSD 3-Clause
license (see `LICENSE`). The software they download and build (LIGGGHTS-PFM,
OpenFOAM, CFDEMcoupling-PFM, and the Debian packages in the image) keeps its own
licenses, mostly GPL; the container image is a distribution of that software
and is subject to them.
