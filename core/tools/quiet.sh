#!/bin/bash
#
# quiet.sh - Print the path of a library that keeps a test program from making sounds, for DYLD_INSERT_LIBRARIES.
#
# Builds shared/scripts/quiet.c into ~/Library/Caches/jl-quiet, once for each state of it. Prints nothing where that isn't possible.
# macOS drops the variable when a program of its own starts (bash, perl, env), so set it where the test itself is started.

[ "$(uname)" = Darwin ] || exit 0
SOURCE="$(cd "$(dirname "$0")/../../shared/scripts" && pwd)/quiet.c"
DIR="$HOME/Library/Caches/jl-quiet"
LIB="$DIR/quiet-$(shasum "$SOURCE" | cut -c1-12).dylib"
if [ ! -f "$LIB" ]; then
    # Moved into place whole: another build may ask at the same time.
    mkdir -p "$DIR" && clang -dynamiclib -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 -install_name "$LIB" \
        -framework AudioToolbox -framework CoreFoundation "$SOURCE" -o "$DIR/new.$$" 2>/dev/null && mv "$DIR/new.$$" "$LIB" || exit 0
fi
echo "$LIB"
