#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core models.
#
# The models under test compile standalone with clang; only tests that say so
# (TEST_SDK below) need the foobar2000 SDK. No Xcode target.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.
#
# Tests are auto-discovered: every Tests/*Tests.mm and Tests/*Tests.cpp
# becomes one binary. For FooTests.*, src/Core/Foo.mm or src/Core/Foo.cpp is
# linked automatically when it exists (header-only modules need nothing).
# A module that has moved to core/ comes from libcore.a instead, and the tests of
# core/common and core/<component> run too (shared/scripts/core_tests.sh).
# Extra sources are declared in the test file itself with a comment line:
#   // TEST_DEPS: src/Core/BiquadFilter.cpp
# A test of what needs the foobar2000 SDK, whose libraries the component build links too, says instead:
#   // TEST_SDK: src/UI/EffectConfigView.mm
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
SDK="$PROJECT_DIR/../../SDK-2026-10-01"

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

BINARIES=()

for test_file in "$PROJECT_DIR"/Tests/*Tests.mm "$PROJECT_DIR"/Tests/*Tests.cpp; do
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

    # The archives go to the linker by name: -x objective-c++ would apply to them otherwise.
    sdk_flags=()
    sdk_sources="$(grep -h '^// TEST_SDK:' "$test_file" | sed 's|^// TEST_SDK:||' || true)"
    if [ -n "$sdk_sources" ]; then
        sdk_flags=(-include "$PROJECT_DIR/src/Prefix.pch" -I "$PROJECT_DIR/src"
            -isystem "$SDK" -isystem "$SDK/foobar2000" -isystem "$SDK/pfc"
            "-DJL_OBJC_PREFIX=foo_jl_effects_dsp_tests" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" -framework Cocoa)
        for lib in foobar2000/SDK/build/Release/libfoobar2000_SDK.a \
            foobar2000/foobar2000_component_client/build/Release/libfoobar2000_component_client.a \
            foobar2000/shared/build/Release/libshared.a pfc/build/Release/libpfc.a; do
            if [ ! -f "$SDK/$lib" ]; then
                echo "ERROR: $base needs $SDK/$lib" >&2
                exit 1
            fi
            sdk_flags+=(-Xlinker "$SDK/$lib")
        done
        for source in $sdk_sources; do sources+=("$PROJECT_DIR/$source"); done
    fi

    out="$TEST_BUILD_DIR/$name"
    echo "==> Compiling unit tests ($module)..."
    if [[ "$test_file" == *.mm ]]; then
        core_later -x objective-c++ -std=gnu++20 -fobjc-arc "$OPT_FLAG" -Wall "${INSTRUMENT_FLAGS[@]}" \
            "${sources[@]}" ${sdk_flags[@]+"${sdk_flags[@]}"} \
            -framework Foundation \
            -o "$out"
    else
        core_later -std=gnu++20 "$OPT_FLAG" -Wall "${INSTRUMENT_FLAGS[@]}" \
            "${sources[@]}" \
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
