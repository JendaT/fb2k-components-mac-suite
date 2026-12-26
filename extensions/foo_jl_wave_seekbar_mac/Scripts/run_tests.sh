#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core modules.
#
# The modules under test are SDK-free (no foobar2000, no AppKit), so they
# compile standalone with clang in ~1s - no Xcode target or SDK needed.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.
#
# Tests are auto-discovered: every Tests/*Tests.cpp and Tests/*Tests.mm
# becomes one binary. For FooTests.*, src/Core/Foo.cpp or src/Core/Foo.mm is
# linked automatically when it exists (header-only modules need nothing).
# A module that has moved to core/ comes from libcore.a instead, and the tests of
# core/common and core/<component> run too (shared/scripts/core_tests.sh).
# Extra sources and link flags are declared in the test file itself:
#   // TEST_DEPS: src/Core/WaveformData.cpp
#   // TEST_LIBS: -lz
#   // TEST_SDK: yes          the foobar2000 SDK's headers and libraries
# .mm tests compile as Objective-C++ with Foundation; .cpp tests as plain C++.
#
# Tests run under ASan+UBSan (tests only - never the component build).
# UBSan findings abort (-fno-sanitize-recover) so they gate like any failure.
#
# Usage: run_tests.sh [--coverage]
#   --coverage  Recompile with llvm source coverage instead of sanitizers and
#               print a per-Core-file line coverage report after the run.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

COVERAGE=0
while [ $# -gt 0 ]; do
    case "$1" in
        --coverage) COVERAGE=1 ;;
        *)
            echo "ERROR: unknown argument: $1" >&2
            echo "Usage: run_tests.sh [--coverage]" >&2
            exit 1
            ;;
    esac
    shift
done

if [ "$COVERAGE" = "1" ]; then
    INSTRUMENT_FLAGS=(-fprofile-instr-generate -fcoverage-mapping)
    # -O0 for coverage: at -O1 the header-only modules the report is most
    # useful for get inlined, which distorts per-line counts.
    OPT_FLAG=-O0
else
    INSTRUMENT_FLAGS=(-fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-omit-frame-pointer)
    OPT_FLAG=-O1
fi

core_begin "$OPT_FLAG" "${INSTRUMENT_FLAGS[@]}"

# For TEST_SDK. The SDK's own warnings aren't ours.
SDK_DIR="$(ruby -r "$PROJECT_DIR/../../shared/sdk_config" -e 'puts File.expand_path(Fb2kSdk.path, ARGV[0])' "$PROJECT_DIR")"
SDK_FLAGS=(-DFOOBAR2000_HAVE_CFG_VAR_LEGACY=1
    -isystem "$SDK_DIR" -isystem "$SDK_DIR/foobar2000" -isystem "$SDK_DIR/pfc"
    -Xlinker "$SDK_DIR/foobar2000/foobar2000_component_client/build/Release/libfoobar2000_component_client.a"
    -Xlinker "$SDK_DIR/foobar2000/helpers/build/Release/libfoobar2000_SDK_helpers.a"
    -Xlinker "$SDK_DIR/foobar2000/SDK/build/Release/libfoobar2000_SDK.a"
    -Xlinker "$SDK_DIR/foobar2000/shared/build/Release/libshared.a"
    -Xlinker "$SDK_DIR/pfc/build/Release/libpfc.a" -framework Cocoa)

BINARIES=()

for test_file in "$PROJECT_DIR"/Tests/*Tests.cpp "$PROJECT_DIR"/Tests/*Tests.mm; do
    [ -e "$test_file" ] || continue
    base="$(basename "$test_file")"
    name="${base%.*}"          # FooTests
    module="${base%Tests.*}"   # Foo

    sources=("$test_file")

    # Convention: link the module's implementation file when one exists.
    # .cpp tests only link plain C++ sources.
    if [[ "$test_file" == *.mm ]]; then
        candidates=("$PROJECT_DIR/src/Core/$module.mm" "$PROJECT_DIR/src/Core/$module.cpp")
    else
        candidates=("$PROJECT_DIR/src/Core/$module.cpp")
    fi
    for candidate in "${candidates[@]}"; do
        [ -f "$candidate" ] && sources+=("$candidate")
    done

    # Per-test extra deps: "// TEST_DEPS: <path> [<path>...]" (project-relative).
    # Paths are whitespace-split, so they must not contain spaces. Globbing is
    # disabled for the split so a literal * in a path cannot expand to the
    # working directory's contents.
    deps="$(grep -h '^// TEST_DEPS:' "$test_file" | sed 's|^// TEST_DEPS:||' || true)"
    set -f
    for dep in $deps; do
        if [ ! -f "$PROJECT_DIR/$dep" ]; then
            ! core_has "$(basename "$dep")" || continue
            set +f
            echo "ERROR: $base declares missing TEST_DEPS file: $dep" >&2
            exit 1
        fi
        sources+=("$PROJECT_DIR/$dep")
    done
    set +f

    # Per-test link flags: "// TEST_LIBS: -lz" (WaveformData needs zlib).
    libs="$(grep -h '^// TEST_LIBS:' "$test_file" | sed 's|^// TEST_LIBS:||' || true)"
    link_flags=()
    set -f
    for lib in $libs; do
        link_flags+=("$lib")
    done
    set +f

    if grep -q '^// TEST_SDK: yes' "$test_file"; then
        link_flags+=("${SDK_FLAGS[@]}")
    fi

    out="$TEST_BUILD_DIR/$name"
    echo "==> Compiling unit tests ($module)..."
    if [[ "$test_file" == *.mm ]]; then
        core_later -x objective-c++ -std=gnu++20 -fobjc-arc -DJL_OBJC_PREFIX=foo_jl_wave_seekbar "$OPT_FLAG" -Wall "${INSTRUMENT_FLAGS[@]}" \
            "${sources[@]}" \
            -framework Foundation "${link_flags[@]+"${link_flags[@]}"}" \
            -o "$out"
    else
        core_later -std=gnu++20 "$OPT_FLAG" -Wall "${INSTRUMENT_FLAGS[@]}" \
            "${sources[@]}" \
            "${link_flags[@]+"${link_flags[@]}"}" \
            -o "$out"
    fi
    BINARIES+=("$out")
done

core_wait
core_tests_build
if [ "${#BINARIES[@]}" -eq 0 ] && [ "$CORE_OWN_TESTS" -eq 0 ]; then
    echo "ERROR: no tests discovered in $PROJECT_DIR/Tests or $CORE_DIR/tests" >&2
    exit 1
fi
BINARIES+=(${CORE_TEST_BINARIES[@]+"${CORE_TEST_BINARIES[@]}"})

echo "==> Running unit tests..."
for bin in "${BINARIES[@]}"; do
    if [ "$COVERAGE" = "1" ]; then
        LLVM_PROFILE_FILE="$bin.profraw" "$bin"
    else
        "$bin"
    fi
done

if [ "$COVERAGE" = "1" ]; then
    echo "==> Coverage report (src/Core, core/$CORE_COMPONENT)..."
    profdata="$TEST_BUILD_DIR/tests.profdata"
    xcrun llvm-profdata merge -sparse "${BINARIES[@]/%/.profraw}" -o "$profdata"
    # First binary positional, the rest as -object; trailing source paths
    # restrict the report to the Core modules. The count guard is for bash 3.2
    # (macOS): "${BINARIES[@]:1}" on a single-element array trips set -u there.
    object_args=("${BINARIES[0]}")
    if [ "${#BINARIES[@]}" -gt 1 ]; then
        for bin in "${BINARIES[@]:1}"; do
            object_args+=(-object "$bin")
        done
    fi
    xcrun llvm-cov report "${object_args[@]}" -instr-profile="$profdata" \
        "${CORE_COVERAGE_SOURCES[@]}"
fi
