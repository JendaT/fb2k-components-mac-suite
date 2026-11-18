#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core models.
#
# The models under test are Foundation-only (no foobar2000 SDK), so they
# compile standalone with clang, with no Xcode target or SDK needed. Every
# binary is recompiled on every run, about 10 s in all: header dependencies
# aren't tracked, so skipping an "up to date" binary could pass on stale code.
#
# Invoked as a gating phase by build.sh. Every suite runs whatever the others
# do. Each gets a PASS <suite> or FAIL <suite> line, a suite that doesn't compile
# counts as failed, and the script exits non-zero at the end if any failed.
#
# Tests are auto-discovered: every Tests/*Tests.mm and Tests/*Tests.cpp
# becomes one binary. For FooTests.*, src/Core/Foo.mm or src/Core/Foo.cpp is
# linked automatically when it exists (header-only modules need nothing).
# A test file declares anything else with comment lines:
#   // TEST_DEPS: src/Core/PlaylistLayoutModel.mm    extra sources, project-relative
#   // TEST_CFLAGS: -DSOME_DEFINE                    extra flags, for all the test's sources
#   // TEST_FRAMEWORKS: AppKit                       extra frameworks
# Values are whitespace-split, so they can't contain spaces.
# .mm tests compile as Objective-C++ with Foundation; .cpp tests as plain C++.
# Both match the product's language mode and deployment target
# (generate_xcode_project.rb).
#
# Tests run under ASan+UBSan (tests only — never the component build).
# UBSan findings abort (-fno-sanitize-recover) so they gate like any failure.
#
# Tests/probe_report_check.py checks Scripts/probe_report.py the same way: python3 comes
# with the Command Line Tools, like clang.
#
# Scripts/check_sdk_free.sh is a suite too, check_sdk_free: the view and what it draws
# and drops with compile with no SDK, plain and as the probe build, after a negative
# control that shows the SDK can't be reached; shared/JLPlayRouterCore.h and
# src/Core/WelcomeSheetPolicy.h compile as plain C++, and shared/jl_pasteboard.h with
# Foundation and AppKit alone.
#
# Scripts/check_shared_versions.sh is the suite shared_versions (p7-design K16): for
# shared/JLPlayRouterCore.h and shared/jl_pasteboard.h each, two dylibs built from the header
# with different version constants, loaded into one process, each report their own version,
# and a control without the header's visibility pragmas shows the loader would mix them.
#
# Scripts/check_list_paths.sh, phase 6's List guard, was a suite here from Y2 to Y15. Phase 6's
# exit (Y16, p6-design correction C1) took it out, so phases 7-8 and bug fixes can edit List's
# code; the script stays as the record of that guard and runs by hand. List's golden checksums
# (Tests/SimPlaylistViewListGoldenTests.mm) stay here as an ordinary suite.
#
# Usage: run_tests.sh [--coverage]
#   --coverage  Recompile with llvm source coverage instead of sanitizers and
#               print a per-Core-file line coverage report after the run, then
#               every src/Core file no suite compiled, at 0%, and the totals in
#               modules and lines.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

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

# The values of a test file's "// <name>: <value> [<value>...]" lines.
directive_values() {
    grep -h "^// $1:" "$2" | sed "s|^// $1:||" || true
}

BINARIES=()
FAILED=()
SUITE_COUNT=0
CORE_DEPS_FILE="$TEST_BUILD_DIR/core-deps.txt"
: > "$CORE_DEPS_FILE"

fail_suite() {
    echo "FAIL $1"
    FAILED+=("$1")
}

for test_file in "$PROJECT_DIR"/Tests/*Tests.mm "$PROJECT_DIR"/Tests/*Tests.cpp; do
    [ -e "$test_file" ] || continue
    base="$(basename "$test_file")"
    name="${base%.*}"          # FooTests
    module="${base%Tests.*}"   # Foo
    SUITE_COUNT=$((SUITE_COUNT + 1))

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

    if [[ "$test_file" == *.mm ]]; then
        compile_flags=(-x objective-c++ -fobjc-arc)
        link_flags=(-framework Foundation)
    else
        compile_flags=()
        link_flags=()
    fi
    compile_flags+=(-std=gnu++20 -mmacosx-version-min=12.0 "$OPT_FLAG" -Wall "${INSTRUMENT_FLAGS[@]}")

    # Globbing is disabled for the splits so a literal * in a value cannot expand
    # to the working directory's contents.
    missing_dep=""
    set -f
    for dep in $(directive_values TEST_DEPS "$test_file"); do
        if [ ! -f "$PROJECT_DIR/$dep" ]; then
            missing_dep="$dep"
            break
        fi
        sources+=("$PROJECT_DIR/$dep")
    done
    for flag in $(directive_values TEST_CFLAGS "$test_file"); do
        compile_flags+=("$flag")
    done
    for framework in $(directive_values TEST_FRAMEWORKS "$test_file"); do
        link_flags+=(-framework "$framework")
    done
    set +f

    if [ -n "$missing_dep" ]; then
        echo "ERROR: $base declares missing TEST_DEPS file: $missing_dep" >&2
        fail_suite "$name"
        continue
    fi

    if [ "$COVERAGE" = "1" ]; then
        # For the report: a file with no code can't show up in llvm-cov, compiled or not.
        for source in "${sources[@]}"; do
            clang++ "${compile_flags[@]}" -MM "$source" >> "$CORE_DEPS_FILE" 2>/dev/null || true
        done
    fi

    out="$TEST_BUILD_DIR/$name"
    rm -f "$out.profraw"
    echo "==> Compiling unit tests ($module)..."
    # link_flags is empty for most .cpp tests; expanding an empty array trips
    # set -u on bash 3.2 (macOS), hence the +-form.
    if clang++ "${compile_flags[@]}" "${sources[@]}" ${link_flags[@]+"${link_flags[@]}"} -o "$out"; then
        BINARIES+=("$out")
    else
        fail_suite "$name"
    fi
done

if [ "$SUITE_COUNT" -eq 0 ]; then
    echo "ERROR: no tests discovered in $PROJECT_DIR/Tests" >&2
    exit 1
fi

echo "==> Running unit tests..."
if [ "${#BINARIES[@]}" -gt 0 ]; then
    for bin in "${BINARIES[@]}"; do
        # Only a coverage build reads the variable.
        if LLVM_PROFILE_FILE="$bin.profraw" "$bin"; then
            echo "PASS $(basename "$bin")"
        else
            fail_suite "$(basename "$bin")"
        fi
    done
fi

echo "==> Checking the probe report against its fixtures..."
SUITE_COUNT=$((SUITE_COUNT + 1))
if python3 -I -B "$PROJECT_DIR/Tests/probe_report_check.py"; then
    echo "PASS probe_report_check"
else
    fail_suite probe_report_check
fi

echo "==> Checking the view compiles with no SDK..."
SUITE_COUNT=$((SUITE_COUNT + 1))
if "$SCRIPT_DIR/check_sdk_free.sh"; then
    echo "PASS check_sdk_free"
else
    fail_suite check_sdk_free
fi

echo "==> Checking two versions of a shared header keep their own in one process..."
SUITE_COUNT=$((SUITE_COUNT + 1))
if "$SCRIPT_DIR/check_shared_versions.sh"; then
    echo "PASS shared_versions"
else
    fail_suite shared_versions
fi

if [ "$COVERAGE" = "1" ] && [ "${#BINARIES[@]}" -gt 0 ]; then
    echo "==> Coverage report (src/Core)..."
    profdata="$TEST_BUILD_DIR/tests.profdata"
    # A binary that crashed may have written no profile.
    profiles=()
    for bin in "${BINARIES[@]}"; do
        [ -f "$bin.profraw" ] && profiles+=("$bin.profraw")
    done
    xcrun llvm-profdata merge -sparse "${profiles[@]}" -o "$profdata"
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
        "$PROJECT_DIR"/src/Core/*.h "$PROJECT_DIR"/src/Core/*.mm "$PROJECT_DIR"/src/Core/*.cpp

    # The table above leaves out what no binary compiled, and a check count says
    # little (most checks come from one randomized suite). Report modules and lines.
    export_file="$TEST_BUILD_DIR/coverage-summary.json"
    xcrun llvm-cov export -summary-only "${object_args[@]}" -instr-profile="$profdata" \
        "$PROJECT_DIR"/src/Core/*.h "$PROJECT_DIR"/src/Core/*.mm "$PROJECT_DIR"/src/Core/*.cpp \
        > "$export_file"
    python3 -I -B - "$PROJECT_DIR/src/Core" "$CORE_DEPS_FILE" "$export_file" <<'PY'
import json
import os
import sys

core_dir = os.path.realpath(sys.argv[1])
with open(sys.argv[2]) as deps:
    tokens = deps.read().replace('\\\n', ' ').split()
compiled = {os.path.basename(p) for p in map(os.path.realpath, tokens)
            if os.path.dirname(p) == core_dir}

with open(sys.argv[3]) as export:
    summaries = json.load(export)['data'][0]['files']
line_counts = {os.path.basename(f['filename']): f['summary']['lines'] for f in summaries}

files = sorted(f for f in os.listdir(core_dir) if f.endswith(('.h', '.mm', '.cpp')))
modules = {}
for name in files:
    modules.setdefault(os.path.splitext(name)[0], []).append(name)

def module_compiled(names):
    # The implementation decides: including only the header tests nothing of it.
    impl = [n for n in names if not n.endswith('.h')]
    return any(n in compiled for n in (impl or names))

print('==> src/Core files no test compiled, at 0%:')
uncompiled_lines = 0
uncompiled_files = 0
for name in files:
    if name in compiled:
        continue
    with open(os.path.join(core_dir, name), errors='replace') as source:
        lines = sum(1 for _ in source)
    uncompiled_lines += lines
    uncompiled_files += 1
    print(f'    0%  {name} ({lines} source lines)')

covered = sum(c['covered'] for c in line_counts.values())
count = sum(c['count'] for c in line_counts.values())
tested = sum(1 for names in modules.values() if module_compiled(names))
percent = 100.0 * covered / count if count else 0.0
print(f'==> Modules: {tested} of {len(modules)} compiled by a test.')
print(f'==> Lines: {covered} of {count} executable lines covered in compiled files ({percent:.1f}%); '
      f'{uncompiled_lines} source lines in {uncompiled_files} files compiled by none.')
PY
fi

if [ "${#FAILED[@]}" -gt 0 ]; then
    echo "==> ${#FAILED[@]} of $SUITE_COUNT suites FAILED:"
    for suite in "${FAILED[@]}"; do
        echo "    $suite"
    done
    exit 1
fi
echo "==> All $SUITE_COUNT suites passed"
