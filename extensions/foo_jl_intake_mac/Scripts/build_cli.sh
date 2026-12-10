#!/bin/bash
#
# build_cli.sh - Compile the bundled intake CLI (tools/intake) into build/cli
#
# Usage:
#   ./Scripts/build_cli.sh [--check]
#
# Options:
#   --check       Only check that bun is installed
#
# build.sh runs it before Xcode, whose Copy Files phases take from build/cli:
#   intake        the CLI and bun's runtime in one arm64 program
#   shim/*.py     the CLI's Python helper scripts
#   cli-version   its version, which the preferences page shows
#   .inputs       hash of what the last good compile was made from; unchanged,
#                 nothing is compiled
#
# Every failure prints BUILD FAILED and exits 1. See docs/intake-bundled-cli.md.

set -e

# Component configuration
PROJECT_NAME="foo_jl_intake"

# Load shared library
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/../../../shared/scripts/lib.sh"

ARCH="arm64"
TOOL_DIR="$REPO_ROOT/tools/intake"
CLI_DIR="$BUILD_DIR/cli"
CLI="$CLI_DIR/intake"

fail() {
    echo ""
    print_error "========================================="
    print_error "  BUILD FAILED"
    print_error "========================================="
    print_error "Bundled CLI: $1"
    exit 1
}

# The folders the component looks for bun in (Core/IntakeSettingsParse
# defaultBunSearchDirs).
find_bun() {
    local dir
    for dir in "$HOME/.bun/bin" /opt/homebrew/bin /usr/local/bin; do
        if [ -f "$dir/bun" ] && [ -x "$dir/bun" ]; then
            echo "$dir/bun"
            return 0
        fi
    done
    return 1
}

# What the compile depends on: tools/intake less its tests, fixtures and
# installed packages (bun.lock stands for those), this script, the bun version
# and the architecture.
inputs_hash() {
    {
        echo "$BUN_VERSION $ARCH"
        shasum -a 256 < "$SCRIPT_DIR/build_cli.sh"
        cd "$TOOL_DIR"
        find . \( -path ./test -o -path ./fixtures -o -path ./node_modules -o -name __pycache__ \) -prune \
            -o -type f ! -name .DS_Store -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256
    } | shasum -a 256 | cut -d' ' -f1
}

# The newest macOS the program asks for ("13.0").
minimum_macos() {
    otool -l "$1" | awk '/LC_BUILD_VERSION/ { found = 1 } found && $1 == "minos" { print $2; exit }'
}

# $1 is not a later version than $2.
version_at_most() {
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" = "$2" ]
}

BUN="$(find_bun)" || fail "bun was not found in ~/.bun/bin, /opt/homebrew/bin or /usr/local/bin. Install it from https://bun.sh"
BUN_VERSION="$("$BUN" --version)" || fail "$BUN does not run"
[ "$1" = "--check" ] && exit 0

CLI_VERSION="$(sed -n 's/^export const CLI_VERSION = "\([^"]*\)".*/\1/p' "$TOOL_DIR/src/types.ts")"
[ -n "$CLI_VERSION" ] || fail "no CLI_VERSION in tools/intake/src/types.ts"
TARGET_MACOS="$(grep -oE 'MACOSX_DEPLOYMENT_TARGET = [0-9.]+' "$SCRIPT_DIR/generate_xcode_project.rb" | head -1 | awk '{print $3}')"
[ -n "$TARGET_MACOS" ] || fail "no MACOSX_DEPLOYMENT_TARGET in generate_xcode_project.rb"

HASH="$(inputs_hash)"
if [ "$(cat "$CLI_DIR/.inputs" 2>/dev/null)" = "$HASH" ] && [ -x "$CLI" ] && [ -f "$CLI_DIR/cli-version" ] \
    && [ -f "$CLI_DIR/shim/beets_identify.py" ] && [ -f "$CLI_DIR/shim/tag_io.py" ]; then
    print_status "Bundled CLI $CLI_VERSION: unchanged, not compiled again"
    exit 0
fi

print_status "Compiling the bundled CLI $CLI_VERSION (bun $BUN_VERSION, $ARCH)..."
rm -rf "${CLI_DIR:?}"
mkdir -p "$CLI_DIR/shim" || fail "cannot create $CLI_DIR"

(cd "$TOOL_DIR" && "$BUN" install --frozen-lockfile) || fail "bun install failed"
# In build/cli: a killed compile leaves a 62 MB temp file in the working directory.
(cd "$CLI_DIR" && "$BUN" run "$TOOL_DIR/scripts/compile.ts" "$CLI" "$ARCH") || fail "the compile failed"
cp "$TOOL_DIR/shim/beets_identify.py" "$TOOL_DIR/shim/tag_io.py" "$CLI_DIR/shim/" || fail "cannot copy the Python helper scripts"
printf '%s\n' "$CLI_VERSION" > "$CLI_DIR/cli-version"

# The checks.
[ "$(lipo -archs "$CLI")" = "$ARCH" ] || fail "the compiled CLI is not $ARCH"
MINOS="$(minimum_macos "$CLI")"
[ -n "$MINOS" ] || fail "the compiled CLI names no minimum macOS"
version_at_most "$MINOS" "$TARGET_MACOS" || fail "the compiled CLI needs macOS $MINOS, Intake only $TARGET_MACOS (MACOSX_DEPLOYMENT_TARGET)"
ANSWER="$(env -i HOME="$CLI_DIR" PATH=/usr/bin:/bin "$CLI" version --json)" || fail "the compiled CLI does not run"
case "$ANSWER" in
    *"\"cli\":\"$CLI_VERSION\""*) ;;
    *) fail "the compiled CLI is not $CLI_VERSION: $ANSWER" ;;
esac
case "$ANSWER" in
    *'"schema":1,'* | *'"schema":1}'*) ;;
    *) fail "the compiled CLI does not answer with schema 1: $ANSWER" ;;
esac
"$TOOL_DIR/scripts/smoke_compiled.sh" "$CLI" "$CLI_DIR/shim" || fail "the compiled CLI failed its smoke test"

echo "$HASH" > "$CLI_DIR/.inputs"
