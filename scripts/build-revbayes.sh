#!/bin/sh
#
# Builds RevBayes as a static library for the macgui app to link against.
# The library is left at build/revbayes/librevbayes.a in this repository; the
# RevBayes checkout itself is not modified.
#
# The library is made for each architecture that is asked for, each in a build
# directory of its own (build/revbayes-arm64 for Apple Silicon Macs,
# build/revbayes-x86_64 for Intel Macs), and the results are joined into one
# library. Xcode asks for the architectures it is building the app for: the
# one of this machine in the Debug configuration, both in Release. Run by
# hand, the script builds for this machine only, unless ARCHS says otherwise:
#
#   ARCHS="arm64 x86_64" scripts/build-revbayes.sh
#
# Settings come from the environment (Xcode passes them from
# Config/RevBayes.xcconfig) or fall back to the defaults below:
#
#   REVBAYES_DIR   path to a RevBayes checkout
#   BOOST_PREFIX   prefix containing include/boost and lib/libboost_*.a
#
# Usage: scripts/build-revbayes.sh [-j N]

set -e

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD_DIR="$ROOT/build/revbayes"

# Xcode runs scripts with a minimal PATH.
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

REVBAYES_DIR=${REVBAYES_DIR:-"$HOME/GitHub/revbayes"}
if [ -z "$BOOST_PREFIX" ]; then
    for p in /opt/homebrew /usr/local; do
        if [ -e "$p/include/boost/version.hpp" ]; then BOOST_PREFIX=$p; break; fi
    done
fi

JOBS=$(sysctl -n hw.ncpu)
if [ "$1" = "-j" ]; then JOBS=$2; fi

if [ ! -d "$REVBAYES_DIR/src" ]; then
    echo "error: no RevBayes checkout at '$REVBAYES_DIR'. Set REVBAYES_DIR in Config/Local.xcconfig." >&2
    exit 1
fi
if [ ! -e "$BOOST_PREFIX/include/boost/version.hpp" ]; then
    echo "error: Boost not found. Install it (brew install boost) or set BOOST_PREFIX in Config/Local.xcconfig." >&2
    exit 1
fi
if ! command -v cmake >/dev/null; then
    echo "error: cmake not found (brew install cmake)." >&2
    exit 1
fi

# RevBayes is always compiled for speed, at the compiler's highest level of
# optimization (-O3) and without its debugging checks, whichever configuration
# (Debug or Release) the app itself is built in. The flags are written out
# here so that they do not depend on what CMake takes "Release" to mean.

# The architectures to build for. Without ARCHS it is the machine's real
# architecture, even if this script itself runs under Rosetta.
if [ -z "$ARCHS" ]; then
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = "1" ]; then ARCHS=arm64; else ARCHS=x86_64; fi
fi

THIN=""
for ARCH in $ARCHS; do
    case $ARCH in
        arm64|x86_64) ;;
        *) echo "error: RevBayes is not built for the architecture '$ARCH'." >&2; exit 1 ;;
    esac
    ARCH_DIR="$BUILD_DIR-$ARCH"
    cmake -S "$ROOT/RevBayesCore" -B "$ARCH_DIR" \
        -DREVBAYES_DIR="$REVBAYES_DIR" \
        -DBOOST_INCLUDEDIR="$BOOST_PREFIX/include" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG" \
        -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG" \
        -DCMAKE_OSX_ARCHITECTURES=$ARCH \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}" \
        > "$ARCH_DIR.configure.log" 2>&1 || { cat "$ARCH_DIR.configure.log" >&2; exit 1; }
    cmake --build "$ARCH_DIR" -j "$JOBS"
    THIN="$THIN $ARCH_DIR/librevbayes.a"
done

# Join the libraries into the one the app links against. This is done only if
# one of them is newer than it, or it is not for the architectures asked for.
LIBRARY="$BUILD_DIR/librevbayes.a"
mkdir -p "$BUILD_DIR"
JOIN=no
if [ ! -e "$LIBRARY" ]; then
    JOIN=yes
else
    HAVE=$(lipo -archs "$LIBRARY" 2>/dev/null | tr ' ' '\n' | sort | tr '\n' ' ')
    WANT=$(echo $ARCHS | tr ' ' '\n' | sort | tr '\n' ' ')
    [ "$HAVE" = "$WANT" ] || JOIN=yes
    for lib in $THIN; do
        [ "$lib" -nt "$LIBRARY" ] && JOIN=yes
    done
fi
if [ "$JOIN" = yes ]; then
    lipo -create $THIN -output "$LIBRARY.new"
    mv -f "$LIBRARY.new" "$LIBRARY"
fi
