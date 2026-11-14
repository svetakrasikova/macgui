#!/bin/sh
#
# Builds RevBayes as a static library for the macgui app to link against.
# Products go to build/revbayes/ in this repository; the RevBayes checkout
# itself is not modified.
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

# Build for the machine's real architecture even if cmake itself runs
# under Rosetta.
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = "1" ]; then ARCH=arm64; else ARCH=x86_64; fi

cmake -S "$ROOT/RevBayesCore" -B "$BUILD_DIR" \
    -DREVBAYES_DIR="$REVBAYES_DIR" \
    -DBOOST_INCLUDEDIR="$BOOST_PREFIX/include" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG" \
    -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG" \
    -DCMAKE_OSX_ARCHITECTURES=$ARCH \
    -DCMAKE_APPLE_SILICON_PROCESSOR=$ARCH \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}" \
    > "$BUILD_DIR.configure.log" 2>&1 || { cat "$BUILD_DIR.configure.log" >&2; exit 1; }

cmake --build "$BUILD_DIR" -j "$JOBS"
