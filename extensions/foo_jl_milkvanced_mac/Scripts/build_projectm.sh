#!/bin/bash
#
# build_projectm.sh - Build libprojectM 4.1.8 as a shared library into third_party/install.
#
# Skips everything when third_party/install/lib/libprojectM-4.dylib already exists and
# was built with the current patches/*.patch set, so only the first build needs network
# access (one download of the release tarball). Changing a patch re-unpacks and rebuilds.
#
# Output:
#   third_party/install/lib/libprojectM-4.dylib   (install name @rpath/libprojectM-4.dylib)
#   third_party/install/include/projectM-4/
#
# Usage: build_projectm.sh

set -euo pipefail

PROJECTM_VERSION="4.1.8"
PROJECTM_TARBALL="libprojectM-${PROJECTM_VERSION}.tar.gz"
PROJECTM_URL="https://github.com/projectM-visualizer/projectm/releases/download/v${PROJECTM_VERSION}/${PROJECTM_TARBALL}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
THIRD_PARTY="$PROJECT_DIR/third_party"
INSTALL_DIR="$THIRD_PARTY/install"
SRC_DIR="$THIRD_PARTY/libprojectM-${PROJECTM_VERSION}"
BUILD_DIR="$THIRD_PARTY/build-projectm"
DYLIB="$INSTALL_DIR/lib/libprojectM-4.dylib"
PATCH_DIR="$PROJECT_DIR/patches"
PATCH_STAMP="$INSTALL_DIR/.milkvanced-patches"

# Local modifications to projectM (LGPL; listed in README "Third-party").
PATCHES=()
if [ -d "$PATCH_DIR" ]; then
    while IFS= read -r p; do PATCHES+=("$p"); done < <(find "$PATCH_DIR" -name '*.patch' | sort)
fi
if [ ${#PATCHES[@]} -gt 0 ]; then
    PATCH_HASH="$(cat "${PATCHES[@]}" | shasum -a 256 | cut -d' ' -f1)"
else
    PATCH_HASH="none"
fi

if [ -f "$DYLIB" ] && [ "$(cat "$PATCH_STAMP" 2>/dev/null)" = "$PATCH_HASH" ]; then
    echo "==> projectM ${PROJECTM_VERSION} already built ($DYLIB)"
    exit 0
fi

if ! command -v cmake >/dev/null 2>&1; then
    echo "ERROR: cmake not found (brew install cmake)" >&2
    exit 1
fi

mkdir -p "$THIRD_PARTY"

if [ ! -f "$THIRD_PARTY/$PROJECTM_TARBALL" ]; then
    echo "==> Downloading $PROJECTM_URL"
    curl -fL --retry 2 -o "$THIRD_PARTY/$PROJECTM_TARBALL.part" "$PROJECTM_URL"
    mv "$THIRD_PARTY/$PROJECTM_TARBALL.part" "$THIRD_PARTY/$PROJECTM_TARBALL"
fi

# Always unpack fresh so the patches apply to pristine sources.
echo "==> Unpacking $PROJECTM_TARBALL"
rm -rf "$SRC_DIR"
tar -xzf "$THIRD_PARTY/$PROJECTM_TARBALL" -C "$THIRD_PARTY"
if [ ! -f "$SRC_DIR/CMakeLists.txt" ]; then
    echo "ERROR: $PROJECTM_TARBALL did not unpack to $SRC_DIR" >&2
    exit 1
fi
for p in ${PATCHES[@]+"${PATCHES[@]}"}; do
    echo "==> Applying $(basename "$p")"
    patch -p1 --forward --silent -d "$SRC_DIR" < "$p"
done

# Host architecture only; vendored projectM-eval and GLM (never a system copy),
# no playlist library, no tests. @rpath install name so the component loads it
# from Contents/Frameworks.
echo "==> Configuring projectM ${PROJECTM_VERSION} ($(uname -m))"
rm -rf "$BUILD_DIR"
cmake -S "$SRC_DIR" -B "$BUILD_DIR" \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=ON \
    -DENABLE_PLAYLIST=OFF \
    -DBUILD_TESTING=OFF \
    -DENABLE_SDL_UI=OFF \
    -DENABLE_SYSTEM_PROJECTM_EVAL=OFF \
    -DENABLE_SYSTEM_GLM=OFF \
    -DCMAKE_OSX_ARCHITECTURES="$(uname -m)" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 \
    -DCMAKE_INSTALL_PREFIX="$INSTALL_DIR" \
    -DCMAKE_INSTALL_NAME_DIR=@rpath

echo "==> Building projectM"
cmake --build "$BUILD_DIR" --config Release -j "$(sysctl -n hw.ncpu)"

echo "==> Installing projectM into $INSTALL_DIR"
rm -rf "$INSTALL_DIR"
cmake --install "$BUILD_DIR" --config Release

if [ ! -f "$DYLIB" ]; then
    echo "ERROR: projectM install did not produce $DYLIB" >&2
    exit 1
fi

# CMake installs libprojectM-4.dylib -> libprojectM-4.4.dylib -> libprojectM-4.4.1.8.dylib
# with install name @rpath/libprojectM-4.4.dylib. Collapse that into one real file
# named libprojectM-4.dylib with install name @rpath/libprojectM-4.dylib, so the
# component links and bundles a single file under that name.
REAL_DYLIB="$(cd "$(dirname "$DYLIB")" && pwd -P)/$(basename "$(readlink -f "$DYLIB")")"
cp "$REAL_DYLIB" "$DYLIB.tmp"
rm -f "$INSTALL_DIR"/lib/libprojectM-4*.dylib
mv "$DYLIB.tmp" "$DYLIB"
install_name_tool -id @rpath/libprojectM-4.dylib "$DYLIB"
codesign --force --sign - "$DYLIB"
echo "$PATCH_HASH" > "$PATCH_STAMP"

echo "==> projectM ${PROJECTM_VERSION} ready: $(otool -D "$DYLIB" | tail -1)"
