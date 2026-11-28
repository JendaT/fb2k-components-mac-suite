#!/bin/bash
# Builds Tools/photo-check/build/photo-check (SDK-free; not part of the Xcode project).
set -e
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/../../src/Artists"
OUT="$HERE/build"
mkdir -p "$OUT"
clang++ -std=c++17 -fobjc-arc -O1 -Wall -Wno-deprecated-declarations \
    -I "$SRC" \
    "$HERE/main.mm" \
    "$SRC/SVArtistPhotoResolver.mm" "$SRC/SVSpotifyClient.mm" "$SRC/SVSpotifyCredentials.mm" \
    "$SRC/SVSoundCloudClient.mm" "$SRC/SVDeezerClient.mm" "$SRC/SVRateLimiter.mm" "$SRC/SVRedirectGuard.mm" \
    -framework Foundation -framework AppKit -framework Security -framework CoreGraphics \
    -o "$OUT/photo-check"
echo "Built $OUT/photo-check"
