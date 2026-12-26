#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core models.
#
# The models under test are Foundation-only (no foobar2000 SDK), so they
# compile standalone with clang in ~1s — no Xcode target or SDK needed.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.
#
# Tests are auto-discovered: every Tests/*Tests.mm and Tests/*Tests.cpp
# becomes one binary. For FooTests.*, src/Core/Foo.mm or src/Core/Foo.cpp is
# linked automatically when it exists (header-only modules need nothing).
# A module that has moved to core/ comes from libcore.a instead, and the tests of
# core/common and core/<component> run too (shared/scripts/core_tests.sh).
# Extra sources are declared in the test file itself with a comment line:
#   // TEST_DEPS: src/Core/PlaylistLayoutModel.mm
# .mm tests compile as Objective-C++ with Cocoa and find Tests/FakeSdk in place of
# the SDK; .cpp tests as plain C++.
#
# ScopeReferenceTests compares the panel with Tests/fixtures. To record those
# again: JL_RECORD=1 ./Scripts/run_tests.sh
# On another system than the recorded one it leaves room for differences. With
# JL_EXACT=1 it fails there instead: use that for a change to the drawing.
#
# Tests run under ASan+UBSan (tests only — never the component build).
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

    out="$TEST_BUILD_DIR/$name"
    echo "==> Compiling unit tests ($module)..."
    if [[ "$test_file" == *.mm ]]; then
        core_later -x objective-c++ -std=gnu++20 -fobjc-arc "$OPT_FLAG" -Wall "${INSTRUMENT_FLAGS[@]}" \
            -I "$PROJECT_DIR/Tests/FakeSdk" -I "$PROJECT_DIR/Tests/FakeSdk/foobar2000" -include "$PROJECT_DIR/src/Prefix.pch" \
            "-DJL_FIXTURES=\"$PROJECT_DIR/Tests/fixtures\"" \
            -DJL_OBJC_PREFIX=foo_jl_vectorscope \
            "${sources[@]}" \
            -framework Cocoa -framework QuartzCore \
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
