#!/usr/bin/env bash
#
# Download and build LIGGGHTS-PFM, OpenFOAM 6 and CFDEMcoupling-PFM in $HOME
# (or $PREFIX), without administrator rights. Written for Debian 12 (GCC 12);
# also handles the Open MPI location of RHEL-like systems (Rocky Linux 9).
#
#   bash install_cfdem.sh                  build everything, then run a test case
#   PREFIX=~/cfdem bash install_cfdem.sh   install under ~/cfdem instead of ~
#   JOBS=8 bash install_cfdem.sh           use 8 parallel compile jobs
#   SKIP_TEST=1 bash install_cfdem.sh      do not run the test case
#   VTK_DIR=/path/to/lib/cmake/vtk-9.1     build LIGGGHTS with this VTK
#
# VTK (for the 'dump custom/vtk' and 'dump atom/vtk' particle output) is used
# when CMake finds it, e.g. Debian's libvtk9-dev, otherwise those dump styles
# are missing. A VTK built with another MPI than Open MPI is a bad idea.
#
# The layout is the one CFDEMcoupling's etc/bashrc expects:
#   $PREFIX/OpenFOAM/{OpenFOAM-6,ThirdParty-6,deps}
#   $PREFIX/CFDEM/{LIGGGHTS,CFDEMcoupling,$USER-6}
# The generated env.sh files set HOME to $PREFIX only while loading the
# OpenFOAM and CFDEMcoupling settings, which hard-code $HOME.
#
# Re-running is safe: existing clones are used as they are (never updated or
# reset), and completed builds are skipped. Allow about 2 hours and 5 GB for a
# first run. ~/.bashrc is not modified.
#
# Afterwards:  source $PREFIX/CFDEM/env.sh

set -o pipefail

# Versions: the commits this script was written against. Override to change,
# e.g. LIGGGHTS_REF=master. Only applied to fresh clones.
: "${LIGGGHTS_REF:=d075b97762ce4302707903718dda170920e630bd}"
: "${CFDEM_REF:=71aceddcaa6070e731c5d3c83902cd62fe842735}"
: "${OPENFOAM_REF:=47517f2ebb1bdbacb8e3ce4b15110cd252953f87}"
: "${THIRDPARTY_REF:=95d9c7802c2dcff85809c4588096bacea52c62cf}"

ncpu=$(nproc)
: "${JOBS:=$(( ncpu < 16 ? ncpu : 16 ))}"
: "${SKIP_TEST:=0}"

: "${PREFIX:=$HOME}"
mkdir -p "$PREFIX" && PREFIX=$(cd "$PREFIX" && pwd) || exit 1
case $PREFIX in *[[:space:]]*) echo "PREFIX must not contain spaces" >&2; exit 1;; esac
export PREFIX
OF_ROOT=$PREFIX/OpenFOAM
CF_ROOT=$PREFIX/CFDEM
DEPS=$OF_ROOT/deps
LOGS=$CF_ROOT/install-logs
LIG=$CF_ROOT/LIGGGHTS
CFC=$CF_ROOT/CFDEMcoupling
: "${USER:=$(id -un)}"
export USER

say()  { printf '\n=== %s  [%s]\n' "$*" "$(date +%H:%M)"; }
die()  { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- checks
say "Checking prerequisites"
# RHEL-like systems keep Open MPI outside the default PATH
MPI_HOME_EXTRA=
if ! command -v mpicxx >/dev/null && [ -x /usr/lib64/openmpi/bin/mpicxx ]; then
    MPI_HOME_EXTRA=/usr/lib64/openmpi
    export PATH=$MPI_HOME_EXTRA/bin:$PATH
    export LD_LIBRARY_PATH=$MPI_HOME_EXTRA/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
    echo "using Open MPI from $MPI_HOME_EXTRA"
fi
missing=
for t in git gcc g++ make cmake mpicxx mpirun m4 python3; do
    command -v "$t" >/dev/null || missing="$missing $t"
done
[ -z "$missing" ] || die "missing commands:$missing
Ask an administrator for (Debian): build-essential git cmake openmpi-bin libopenmpi-dev m4 python3
                       (RHEL):   gcc-c++ make git cmake openmpi-devel m4 python3"
echo '#include <zlib.h>' | g++ -x c++ -fsyntax-only - 2>/dev/null \
    || die "zlib.h not found (package zlib1g-dev or zlib-devel)"
[ -z "$WM_PROJECT_DIR" ] \
    || die "an OpenFOAM environment is already loaded; run this from a clean shell"

mkdir -p "$OF_ROOT" "$CF_ROOT" "$LOGS" || die "cannot create directories"
echo "jobs: $JOBS    logs: $LOGS"

# ---------------------------------------------------------------- flex, bc
export PATH=$DEPS/root/usr/bin:$PATH
need=
{ command -v flex >/dev/null &&
  { [ -f /usr/include/FlexLexer.h ] || [ -f "$DEPS/root/usr/include/FlexLexer.h" ]; }
} || need="flex libfl-dev libfl2"
command -v bc >/dev/null || need="$need bc"
if [ -n "$need" ]; then
    say "Unpacking into $DEPS: $need"
    command -v apt-get >/dev/null && command -v dpkg >/dev/null \
        || die "please install: $need"
    mkdir -p "$DEPS/pkg" "$DEPS/root"
    # shellcheck disable=SC2086
    (cd "$DEPS/pkg" && apt-get download $need) || die "apt-get download failed"
    for f in "$DEPS"/pkg/*.deb; do
        dpkg -x "$f" "$DEPS/root" || die "cannot unpack $f"
    done
fi

# ---------------------------------------------------------------- sources
fetch() {   # url directory commit
    if [ -e "$2" ]; then
        echo "using existing $2 ($(git -C "$2" rev-parse --short HEAD))"
    else
        git clone "$1" "$2" || die "cannot clone $1"
        git -C "$2" -c advice.detachedHead=false checkout "$3" \
            || die "cannot check out $3 in $2"
    fi
}
say "Fetching sources"
fetch https://github.com/ParticulateFlow/LIGGGHTS-PFM.git      "$LIG" "$LIGGGHTS_REF"
fetch https://github.com/ParticulateFlow/CFDEMcoupling-PFM.git "$CFC" "$CFDEM_REF"
fetch https://github.com/OpenFOAM/OpenFOAM-6.git   "$OF_ROOT/OpenFOAM-6"   "$OPENFOAM_REF"
fetch https://github.com/OpenFOAM/ThirdParty-6.git "$OF_ROOT/ThirdParty-6" "$THIRDPARTY_REF"

# ---------------------------------------------------------------- LIGGGHTS
if [ -x "$LIG/src-build/liggghts" ] && [ -f "$LIG/src-build/libliggghts.so" ]; then
    say "LIGGGHTS already built"
else
    say "Building LIGGGHTS (one file, granular_styles.cpp, takes ~20 min alone)"
    # With VTK 9 (e.g. Debian's libvtk9-dev) LIGGGHTS-PFM's CMakeLists links
    # every VTK module, including ones that need Qt5. Link only what it uses.
    if ! grep -q 'COMPONENTS CommonCore' "$LIG/src/CMakeLists.txt"; then
        python3 - "$LIG/src/CMakeLists.txt" <<'EOF' || die "cannot patch LIGGGHTS CMakeLists.txt"
import sys
path = sys.argv[1]
text = open(path).read()
old = "FIND_PACKAGE(VTK NO_MODULE)\n"
new = old + """IF(VTK_FOUND AND VTK_VERSION VERSION_GREATER_EQUAL 9)
  # VTK 9: link only the modules LIGGGHTS uses, not every module VTK has
  FIND_PACKAGE(VTK COMPONENTS CommonCore CommonDataModel CommonExecutionModel
               IOCore IOXML IOParallelXML IOLegacy IOPLY IOGeometry FiltersCore
               FiltersGeometry FiltersModeling FiltersVerdict
               NO_MODULE REQUIRED)
ENDIF()
"""
if text.count(old) != 1:
    sys.exit("unexpected contents in " + path)
open(path, "w").write(text.replace(old, new))
EOF
    fi
    mkdir -p "$LIG/src-build"
    ( cd "$LIG/src-build" && cmake ${VTK_DIR:+-DVTK_DIR="$VTK_DIR"} ../src \
        && nice make -j"$JOBS" ) \
        > "$LOGS/liggghts.log" 2>&1 || die "LIGGGHTS failed, see $LOGS/liggghts.log"
fi

if grep -qa 'custom/vtk' "$LIG/src-build/libliggghts.so"; then
    echo "LIGGGHTS has VTK dump styles (custom/vtk, atom/vtk)"
else
    echo "NOTE: LIGGGHTS was built without VTK; no custom/vtk or atom/vtk dumps"
fi

# ---------------------------------------------------------------- OpenFOAM
# GCC 12 needs sha1streambuf::overflow(). Without it, solvers stop with
# 'error in IOstream "OSHA1stream.sinkFile_"'. Backport of OpenFOAM-9 b0c15be.
patchfile=$OF_ROOT/openfoam6-gcc12-sha1.patch
header=src/OpenFOAM/db/IOstreams/hashes/OSHA1stream.H
patched=0
if grep -q 'overflow(int c' "$OF_ROOT/OpenFOAM-6/$header"; then
    echo "OpenFOAM SHA1 fix already present"
else
    say "Patching OpenFOAM for GCC 12"
    python3 - "$OF_ROOT/OpenFOAM-6/$header" <<'EOF' || die "cannot patch $header"
import sys
path = sys.argv[1]
text = open(path).read()
old = """            sha1_.append(str, n);
            return n;
        }
"""
new = old + """
        //- Required with GCC 12 (backport of OpenFOAM-9 commit b0c15be)
        virtual int overflow(int c = EOF)
        {
            if (c != EOF)
            {
                const char cc = c;
                sha1_.append(&cc, 1);
            }

            return c;
        }
"""
if text.count(old) != 1:
    sys.exit("unexpected contents in " + path)
open(path, "w").write(text.replace(old, new))
EOF
    git -C "$OF_ROOT/OpenFOAM-6" diff -- "$header" > "$patchfile"
    patched=1
fi

if [ ! -f "$OF_ROOT/env.sh" ]; then
{
    echo '# Environment for building and running OpenFOAM 6: source this file'
    echo "_prefix=$PREFIX"
    if [ -n "$MPI_HOME_EXTRA" ]; then
        echo "export PATH=$MPI_HOME_EXTRA/bin:\$PATH"
        echo "export LD_LIBRARY_PATH=$MPI_HOME_EXTRA/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
    fi
    cat <<'EOF'
D=$_prefix/OpenFOAM/deps/root
export PATH=$D/usr/bin:$PATH
export CPLUS_INCLUDE_PATH=$D/usr/include${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}
export C_INCLUDE_PATH=$D/usr/include${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}
export LIBRARY_PATH=$D/usr/lib/x86_64-linux-gnu${LIBRARY_PATH:+:$LIBRARY_PATH}
export LD_LIBRARY_PATH=$D/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
_home=$HOME; HOME=$_prefix
source $HOME/OpenFOAM/OpenFOAM-6/etc/bashrc
HOME=$_home
EOF
} > "$OF_ROOT/env.sh"
fi

of_ok() {
    ( source "$OF_ROOT/env.sh" >/dev/null 2>&1
      for p in blockMesh icoFoam decomposePar reconstructPar rhoPimpleFoam foamToVTK; do
          [ -x "$FOAM_APPBIN/$p" ] || exit 1
      done
      [ -f "$FOAM_LIBBIN/libscotchDecomp.so" ] )
}
if [ "$patched" = 0 ] && [ -f "$OF_ROOT/.build-complete" ] && of_ok; then
    say "OpenFOAM already built"
else
    say "Building OpenFOAM 6 (the longest step, more than an hour)"
    rm -f "$OF_ROOT/.build-complete"
    JOBS=$JOBS nice bash -c '
        source "$PREFIX/OpenFOAM/env.sh"
        export WM_NCOMPPROCS=$JOBS
        cd "$WM_PROJECT_DIR" && ./Allwmake' > "$LOGS/openfoam.log" 2>&1 < /dev/null \
        || die "OpenFOAM failed, see $LOGS/openfoam.log"
    if grep -qE ': error:|\*\*\* \[' "$LOGS/openfoam.log" || ! of_ok; then
        die "OpenFOAM is incomplete, see $LOGS/openfoam.log"
    fi
    touch "$OF_ROOT/.build-complete"
fi

# ---------------------------------------------------------------- CFDEMcoupling
# etc/bashrc asks an interactive question unless these exist
mkdir -p "$CF_ROOT/$USER-6/run" "$CF_ROOT/$USER-6/applications/solvers" \
         "$CF_ROOT/$USER-6/log/logFilesCFDEM-24.01-6"

if [ ! -f "$CF_ROOT/env.sh" ]; then
cat > "$CF_ROOT/env.sh" <<EOF
# Environment for CFDEMcoupling-PFM with OpenFOAM 6: source this file
source $PREFIX/OpenFOAM/env.sh
_home=\$HOME; HOME=$PREFIX
source \$HOME/CFDEM/CFDEMcoupling/etc/bashrc
HOME=\$_home
# Our libliggghts.so must win over any other one a site puts in LD_LIBRARY_PATH
export LD_LIBRARY_PATH=\$CFDEM_LIGGGHTS_BIN_DIR\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}
EOF
fi

# Print every expected CFDEMcoupling output that does not exist
cfdem_missing() {
    ( source "$CF_ROOT/env.sh" >/dev/null 2>&1 < /dev/null
      for l in "$CFDEM_LIB_NAME" "$CFDEM_LIB_COMP_NAME" recurrence finiteVolumeCFDEM \
               cfdemMultiphaseInterFoam cfdemMultiphaseInterFoamScalar; do
          [ -f "$CFDEM_LIB_DIR/lib$l.so" ] || echo "lib$l.so"
      done
      [ -f "$CFDEM_Many2ManyLIB_PATH/libcoupleMany2Many.a" ] || echo libcoupleMany2Many.a
      cat "$CFDEM_PROJECT_DIR/etc/solver-list.txt" "$CFDEM_PROJECT_DIR/etc/utilities-list.txt" |
      grep '^[^#].*/dir' | while read -r e; do
          p=$(basename "${e%/dir}")
          [ -x "$CFDEM_APP_DIR/$p" ] || echo "$p"
      done )
}

if [ -z "$(cfdem_missing)" ]; then
    say "CFDEMcoupling already built"
else
    say "Building CFDEMcoupling"
    # compileLIGGGHTS_lib must come first: it builds libcoupleMany2Many
    JOBS=$JOBS nice bash -c '
        source "$PREFIX/CFDEM/env.sh"
        export WM_NCOMPPROCS=$JOBS
        for s in compileLIGGGHTS_lib compileCFDEMcoupling_src \
                 compileCFDEMcoupling_sol compileCFDEMcoupling_uti; do
            echo "=== $s"
            bash "$CFDEM_PROJECT_DIR/etc/$s.sh"
        done' > "$LOGS/cfdem.log" 2>&1 < /dev/null
    # these scripts carry on after failures, so check the products
    bad=$(cfdem_missing)
    [ -z "$bad" ] || die "not built: $(echo $bad)
See $LOGS/cfdem.log and $CFC/etc/log/"
fi

# ---------------------------------------------------------------- test
if [ "$SKIP_TEST" != 1 ]; then
    say "Running the ErgunTestMPI tutorial on 4 processes (a few minutes)"
    case_dir=$(mktemp -d) || die "mktemp failed"
    CASE=$case_dir bash -c '
        source "$PREFIX/CFDEM/env.sh"
        set -e
        for exe in "$CFDEM_LIGGGHTS_BIN_DIR/liggghts" "$(command -v cfdemSolverPiso)"; do
            lib=$(ldd "$exe" | awk "/libliggghts/ {print \$3}")
            [ "$lib" = "$CFDEM_LIGGGHTS_BIN_DIR/libliggghts.so" ] \
                || { echo "$exe loads the wrong libliggghts: $lib"; exit 1; }
        done
        cp -r "$CFDEM_TUT_DIR/cfdemSolverPiso/ErgunTestMPI/." "$CASE"
        mkdir -p "$CASE/DEM/post/restart"
        over=; [ "$(nproc)" -ge 4 ] || over=--oversubscribe
        cd "$CASE/CFD"; blockMesh
        cd "$CASE/DEM"; mpirun $over -np 4 "$CFDEM_LIGGGHTS_BIN_DIR/liggghts" -in in.liggghts_init
        cd "$CASE/CFD"; decomposePar
        mpirun $over -np 4 cfdemSolverPiso -parallel' \
        > "$LOGS/test.log" 2>&1 < /dev/null \
        || die "test case failed, see $LOGS/test.log (case kept in $case_dir)"
    rm -rf "$case_dir"
    echo "test case completed"
fi

say "Done"
echo "To use it:  source $CF_ROOT/env.sh"
