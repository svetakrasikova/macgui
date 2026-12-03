#!/bin/sh
#
# Builds the TensorPhylo plugin of RevBayes (libTensorPhylo.dylib) as a universal library, for
# Apple Silicon and Intel Macs.
#
#   sh scripts/build-tensorphylo.sh
#
# The sources are fetched into build/tensorphylo (which git ignores) if they are not there yet:
#   TensorPhylo  https://bitbucket.org/mrmay/tensorphylo   (GPL 3)
#   NCL          https://github.com/mtholder/ncl           (BSD), which TensorPhylo reads Nexus files with
# Boost and Eigen are needed as headers only. They are looked for where Homebrew puts them; give
# BOOST_INCLUDE and EIGEN_INCLUDE to say otherwise.
#
# The library is left at build/tensorphylo/lib/libTensorPhylo.dylib. When Xcode runs this script (as a
# build phase of the application), the library is also copied into the application, beside its
# frameworks, and signed as the application is. It is built only once: delete build/tensorphylo/lib
# to have it built again.
#
set -e
cd "$(dirname "$0")/.."
work="$PWD/build/tensorphylo"
library="$work/lib/libTensorPhylo.dylib"

# The versions that are built: a later one is taken by changing these.
tensorphylo_commit=4bb9fefdbf960bc368475205e9fea929e63b3be0
ncl_commit=f02320ca9b770d5238cd70d2d529758025d30752

# Xcode runs scripts with a minimal PATH.
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

copy_into_application() {
    [ -n "$BUILT_PRODUCTS_DIR" ] && [ -n "$FRAMEWORKS_FOLDER_PATH" ] || return 0
    place="$BUILT_PRODUCTS_DIR/$FRAMEWORKS_FOLDER_PATH"
    mkdir -p "$place"
    cp -f "$library" "$place/libTensorPhylo.dylib"
    if [ "$CODE_SIGNING_ALLOWED" != "NO" ]; then
        codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none "$place/libTensorPhylo.dylib"
    fi
}

if [ -e "$library" ] && [ "$library" -nt "$0" ]; then
    copy_into_application
    exit 0
fi

fetch() {    # the given commit of the given repository, into the given folder
    [ -d "$3" ] && [ "$(git -C "$3" rev-parse HEAD 2>/dev/null)" = "$2" ] && return 0
    rm -rf "$3"
    mkdir -p "$3"
    git -C "$3" init -q
    git -C "$3" fetch -q --depth 1 "$1" "$2"
    git -C "$3" checkout -q FETCH_HEAD
}
target="${MACOSX_DEPLOYMENT_TARGET:-14.0}"   # the oldest macOS the application itself runs on
jobs=$(sysctl -n hw.ncpu)

find_headers() {    # the first of the given folders that has the given file
    file="$1"; shift
    for folder in "$@"; do
        if [ -e "$folder/$file" ]; then echo "$folder"; return; fi
    done
}
boost="${BOOST_INCLUDE:-$(find_headers boost/version.hpp /opt/homebrew/include /usr/local/include)}"
eigen="${EIGEN_INCLUDE:-$(find_headers Eigen/Core /opt/homebrew/include/eigen3 /usr/local/include/eigen3)}"
[ -n "$boost" ] || { echo "Boost headers not found: set BOOST_INCLUDE"; exit 1; }
[ -n "$eigen" ] || { echo "Eigen headers not found: set EIGEN_INCLUDE"; exit 1; }

mkdir -p "$work"
fetch https://bitbucket.org/mrmay/tensorphylo.git $tensorphylo_commit "$work/src"
fetch https://github.com/mtholder/ncl.git $ncl_commit "$work/ncl"

# Only the Boost headers are handed to the compiler, not everything else that is beside them.
mkdir -p "$work/include"
ln -sfn "$boost/boost" "$work/include/boost"

# The sources of the library are the ones its own build (src/meson.build) lists.
sources=$(sed -n "/^tensorphylo_sources/,/^]/p" "$work/src/src/meson.build" | sed -n "s/^ *'\(.*\.cpp\)',*$/\1/p")
[ -n "$sources" ] || { echo "No sources found in src/meson.build"; exit 1; }

# Compiles one source file, unless its object file is already newer: used through xargs, several at a time.
cat > "$work/compile-one.sh" <<'ONE'
#!/bin/sh
object="$OBJECTS/$(echo "$1" | tr / _).o"
[ "$object" -nt "$ROOT/$1" ] || clang++ $FLAGS -c "$ROOT/$1" -o "$object"
ONE

for arch in arm64 x86_64; do
    objects="$work/obj/$arch"
    mkdir -p "$objects/tp" "$objects/ncl"
    flags="-arch $arch -mmacosx-version-min=$target -std=c++17 -O3 -fPIC -DNDEBUG -w"
    echo "Compiling for $arch..."
    ( cd "$work/ncl/ncl" && ls *.cpp ) | ROOT="$work/ncl/ncl" OBJECTS="$objects/ncl" FLAGS="$flags -I$work/ncl" \
        xargs -P "$jobs" -n 1 sh "$work/compile-one.sh" || true
    # (one of the sources uses assert without including its header: it is included for all of them)
    echo "$sources" | ROOT="$work/src/src" OBJECTS="$objects/tp" \
        FLAGS="$flags -include cassert -I$work/src/src -I$work/ncl -isystem $work/include -isystem $eigen" \
        xargs -P "$jobs" -n 1 sh "$work/compile-one.sh" || true
    expected=$(( $(echo "$sources" | wc -l) + $(ls "$work/ncl/ncl"/*.cpp | wc -l) ))
    made=$(ls "$objects/tp"/*.o "$objects/ncl"/*.o 2>/dev/null | wc -l)
    [ "$made" -eq "$expected" ] || { echo "Only $made of $expected files compiled for $arch"; exit 1; }
    clang++ -arch $arch -mmacosx-version-min=$target -dynamiclib -o "$objects/libTensorPhylo.dylib" \
        -install_name @rpath/libTensorPhylo.dylib "$objects/tp"/*.o "$objects/ncl"/*.o
done

mkdir -p "$work/lib"
lipo -create "$work/obj/arm64/libTensorPhylo.dylib" "$work/obj/x86_64/libTensorPhylo.dylib" -output "$library"
lipo -info "$library"
echo "Built $library"
copy_into_application
