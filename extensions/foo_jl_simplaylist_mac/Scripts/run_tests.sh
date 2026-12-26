#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core models.
#
# The models under test are Foundation-only (no foobar2000 SDK), so they
# compile standalone with clang, with no Xcode target or SDK needed. Every
# binary is recompiled on every run: header dependencies aren't tracked, so
# skipping an "up to date" binary could pass on stale code.
#
# Invoked as a gating phase by build.sh. Every suite runs whatever the others
# do. Each gets a PASS <suite> or FAIL <suite> line, a suite that doesn't compile
# counts as failed, and the script exits non-zero at the end if any failed.
#
# In parallel: the suites compile up to JL_COMPILE_JOBS at once, with the script suites below
# alongside; once every suite has compiled, the binaries run up to SPL_TEST_JOBS at once. Both
# default to the CPU count, sysctl hw.ncpu; with both at 1 one thing runs at a time.
# A test file can declare
#   // TEST_RUN: alone
# and its binary runs after everything else has ended, by itself, one such binary at a time:
# for a suite that holds code to a time bound a busy machine could break. Each compile and run
# writes to its own log in build/tests/logs, printed in suite order as it ends, so the output
# reads as a serial run's: every suite's compile, then every binary, then the script suites.
#
# Tests are auto-discovered: every Tests/*Tests.mm and Tests/*Tests.cpp
# becomes one binary. For FooTests.*, src/Core/Foo.mm or src/Core/Foo.cpp is
# linked automatically when it exists (header-only modules need nothing).
# A test file declares anything else with comment lines:
#   // TEST_DEPS: src/Core/ColumnDefinition.mm       extra sources, project-relative
#   // TEST_CFLAGS: -DSOME_DEFINE                    extra flags, for all the test's sources; @PROJECT@ in one
#                                                    stands for this component's folder
#   // TEST_FRAMEWORKS: AppKit                       extra frameworks
#   // TEST_LIBS: panel                              the whole panel against Tests/FakeSdkHost (PANEL_SOURCES below), of
#                                                    which a suite takes what it doesn't stand in for itself
#   // TEST_RUN: alone                               run by itself, after the others (above)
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
# Scripts/check_sdk_free.sh is a suite too, check_sdk_free: what the panel's views draw and drop
# with compiles with no SDK, plain and as the probe build, after a negative
# control that shows the SDK can't be reached; shared/JLPlayRouterCore.h,
# shared/jl_playlist_kinds.h, core/simplaylist/WelcomeSheetPolicy.h and core/simplaylist/StatusLineModel.h
# compile as plain C++, and shared/jl_pasteboard.h with Foundation and AppKit alone.
#
# Scripts/check_block_captures.py is the suite block_captures: no block literal in src/ uses a
# C++ reference parameter of its function or method, which a block captures as the reference
# (knowledge_base/16_BLOCKS_AND_CPP_REFERENCES.md), after a negative control.
#
# Scripts/check_shared_versions.sh is the suite shared_versions (p7-design K16): for
# shared/JLPlayRouterCore.h, shared/jl_pasteboard.h and shared/jl_playlist_kinds.h each, two
# dylibs built from the header with different version constants, loaded into one process, each
# report their own version, and a control without the header's visibility pragmas shows the
# loader would mix them.
#
# core/common and core/<component>, the shared C++ core, are the suite core_tests once the component has a folder there
# (shared/scripts/core_tests.sh); a module or a TEST_DEPS file that has moved there comes from libcore.a. An
# Objective-C++ suite has shared/mac's bridge, executor, clock and files as well.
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
LOG_DIR="$TEST_BUILD_DIR/logs"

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

JOBS="${SPL_TEST_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
case "$JOBS" in
    ""|*[!0-9]*) JOBS=0 ;;
esac
if [ "$JOBS" -lt 1 ]; then
    echo "ERROR: SPL_TEST_JOBS is a whole number of jobs, at least 1: '${SPL_TEST_JOBS:-}'" >&2
    exit 1
fi
# start_job's limit: the compiles' until the binaries run.
JOB_LIMIT="$CORE_JOBS"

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

# What src/Core uses of shared/mac, as a library, so that a suite takes only what it needs. MacServices.mm needs the SDK.
MAC_DEFINE=-DJL_OBJC_PREFIX=foo_jl_simplaylist
MAC_LIB="$TEST_BUILD_DIR/libmac.a"
echo "==> Compiling shared/mac..."
mac_objects=()
for source in MacBridge.mm MacClock.cpp MacExecutor.mm MacFiles.cpp MacText.mm; do
    mac_kind=()
    [[ "$source" != *.mm ]] || mac_kind=(-x objective-c++ -fobjc-arc)
    core_cxx ${mac_kind[@]+"${mac_kind[@]}"} -std=gnu++20 -mmacosx-version-min=12.0 "$OPT_FLAG" -Wall "${INSTRUMENT_FLAGS[@]}" \
        "$MAC_DEFINE" -c "$PROJECT_DIR/../../shared/mac/$source" -o "$TEST_BUILD_DIR/$source.o"
    mac_objects+=("$TEST_BUILD_DIR/$source.o")
done
xcrun libtool -static -o "$MAC_LIB" "${mac_objects[@]}"

# The panel's own sources and those of core that need the SDK, compiled once for the suites that say TEST_LIBS: panel.
PANEL_LIB="$TEST_BUILD_DIR/libpanel.a"
PANEL_FLAGS=("-I$PROJECT_DIR/Tests/FakeSdkHost")
PANEL_FRAMEWORKS=(-framework AppKit -framework QuartzCore)
PANEL_SOURCES=(
    src/Core/ColumnDefinition.mm src/Core/ColumnDefinitionStore.mm src/Core/ColumnMigration.mm
    src/Core/GroupPreset.mm src/Core/GroupPresetStore.mm src/Core/SimPlaylistNotifications.mm
    src/Integration/DragSourceBuilder.mm src/Integration/GroupDetectionService.mm src/Integration/HostServices.mm
    src/Integration/LayoutCache.mm src/Integration/PanelPartsService.mm src/Integration/PlayRouterService.mm
    src/Integration/PlaylistCallbacks.mm src/Integration/PlaylistKindsService.mm src/Integration/SdkPlaylistHost.mm
    src/Integration/SimPlaylistSettingsLoader.mm
    src/UI/AlbumArtPlaceholder.mm src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
    src/UI/SimPlaylistFindBar.mm src/UI/SimPlaylistHeaderBar.mm src/UI/SimPlaylistHostCommands.mm
    src/UI/SimPlaylistNoteDialogs.mm src/UI/SimPlaylistNoteEditor.mm
    src/UI/SimPlaylistPanelController.mm src/UI/SimPlaylistPanelList.mm src/UI/SimPlaylistPanelMenu.mm
    src/UI/SimPlaylistPanelWindow.mm src/UI/SimPlaylistPanels.mm src/UI/SimPlaylistRoleBand.mm
    src/UI/SimPlaylistStatusPill.mm src/UI/SimPlaylistStatusPopover.mm src/UI/SimPlaylistTagField.mm
    ../../shared/mac/MacCalendar.mm ../../shared/mac/MacPrompts.mm
    ../../core/simplaylist/fb2k/BrowserPlaylist.cpp ../../core/simplaylist/fb2k/BrowsingVerbs.cpp
    ../../core/simplaylist/fb2k/ColumnProviders.cpp
    ../../core/simplaylist/fb2k/ColumnTexts.cpp ../../core/simplaylist/fb2k/ConfigAnchorStore.cpp
    ../../core/simplaylist/fb2k/ConfigStore.cpp ../../core/simplaylist/fb2k/FindIndex.cpp
    ../../core/simplaylist/fb2k/LayoutDetection.cpp ../../core/simplaylist/fb2k/LocalCorpus.cpp
    ../../core/simplaylist/fb2k/OpenPanels.cpp ../../core/simplaylist/fb2k/PanelCallbacks.cpp
    ../../core/simplaylist/fb2k/PanelController.cpp ../../core/simplaylist/fb2k/PanelControllerBand.cpp
    ../../core/simplaylist/fb2k/PanelControllerFind.cpp ../../core/simplaylist/fb2k/PanelControllerLinks.cpp
    ../../core/simplaylist/fb2k/PanelControllerList.cpp ../../core/simplaylist/fb2k/PanelControllerMenus.cpp
    ../../core/simplaylist/fb2k/PanelControllerNotes.cpp
    ../../core/simplaylist/fb2k/PanelControllerStatus.cpp ../../core/simplaylist/fb2k/PanelControllerStyles.cpp
    ../../core/simplaylist/fb2k/PanelControllerTagEdit.cpp ../../core/simplaylist/fb2k/PanelSelection.cpp
    ../../core/simplaylist/fb2k/PanelTrackMenu.cpp ../../core/simplaylist/fb2k/PlaylistNotesService.cpp
    ../../core/simplaylist/fb2k/ProfileLayouts.cpp
    ../../core/simplaylist/fb2k/RowDecorators.cpp ../../core/simplaylist/fb2k/RowSources.cpp
    ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkKindsHost.cpp
    ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TagRead.cpp
    ../../core/simplaylist/fb2k/TagWriter.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp
    ../../core/simplaylist/fb2k/TrackImport.cpp ../../core/simplaylist/fb2k/TrackLinks.cpp
)

# The values of a test file's "// <name>: <value> [<value>...]" lines.
directive_values() {
    grep -h "^// $1:" "$2" | sed "s|^// $1:||" || true
}

BINARIES=()
FAILED=()
SUITE_COUNT=0
CORE_DEPS_FILE="$TEST_BUILD_DIR/core-deps.txt"
: > "$CORE_DEPS_FILE"
rm -rf "$LOG_DIR"
mkdir -p "$LOG_DIR"

fail_suite() {
    echo "FAIL $1"
    FAILED+=("$1")
}

# --- The job pool ---
#
# bash 3.2 (macOS) has no wait -n, so a job's end is its status file, which run_job writes last, in one rename. A job
# whose process has gone without one (a full disk, say) counts as failed rather than waited for forever.

# The names of the jobs started and not yet seen to end.
RUNNING=()

# run_job <name> <command...>: the command's output to $LOG_DIR/<name>.log, then its exit status to <name>.status.
# Tests/TestHarness.h line-buffers a suite's stdout, so in the file its FAIL lines keep their place before a crash's
# report on stderr, as on a terminal.
run_job() {
    local name="$1" rc=0
    shift
    # In a subshell that waits for the command, so what the shell says of a binary a signal ended ("Abort trap: 6")
    # goes to the log too, and prints in its place.
    ( "$@"; exit $? ) > "$LOG_DIR/$name.log" 2>&1 || rc=$?
    echo "$rc" > "$LOG_DIR/$name.status.tmp"
    mv "$LOG_DIR/$name.status.tmp" "$LOG_DIR/$name.status"
}

# job_done <name>: whether the job has ended, as far as its status file and its process say. Builtins only: it runs for
# every running job at every turn of the wait.
job_done() {
    local status="$LOG_DIR/$1.status" pid_file="$LOG_DIR/$1.pid" pid
    [ ! -f "$status" ] || return 0
    [ -f "$pid_file" ] || return 1
    read -r pid < "$pid_file"
    ! kill -0 "$pid" 2>/dev/null || return 1
    # Gone: it may have written the status just before it went.
    if [ ! -f "$status" ]; then
        echo "ERROR: the job ended without an exit status" >> "$LOG_DIR/$1.log"
        echo 1 > "$status"
    fi
    return 0
}

job_status() {
    local status
    read -r status < "$LOG_DIR/$1.status"
    echo "$status"
}

# Drops the jobs that have ended from RUNNING.
reap_jobs() {
    local name left=()
    for name in ${RUNNING[@]+"${RUNNING[@]}"}; do
        job_done "$name" || left+=("$name")
    done
    RUNNING=(${left[@]+"${left[@]}"})
}

# start_job <name> <command...>: starts run_job in the background once fewer than JOB_LIMIT jobs are running, printing what
# has ended in the meantime.
start_job() {
    local name="$1"
    while :; do
        reap_jobs
        [ "${#RUNNING[@]}" -ge "$JOB_LIMIT" ] || break
        print_ready
        sleep 0.05
    done
    run_job "$@" &
    echo "$!" > "$LOG_DIR/$name.pid"
    RUNNING+=("$name")
}

# Waits for every job started, printing as they end.
wait_for_jobs() {
    while :; do
        reap_jobs
        print_ready
        [ "${#RUNNING[@]}" -gt 0 ] || break
        sleep 0.05
    done
    # Their processes, which may still be on their way out after the rename.
    wait
}

# A process and everything under it, read before any is killed: a killed parent's children go to launchd, and a script
# whose clang is killed alone goes on to its next one. Each is stopped before its children are read: the walk takes a
# second or two and the jobs ignore Ctrl-C, so a clang driver or a script read early would otherwise start its next
# process meanwhile, and nothing would kill that one.
process_tree() {
    local child
    kill -STOP "$1" 2>/dev/null || return 0
    echo "$1"
    for child in $(pgrep -P "$1"); do
        process_tree "$child"
    done
}

# Kills what's left on the way out: nothing after a whole run, every job and what it started after an error or an
# interrupt. Each is stopped, then sent TERM, which waits until the CONT after it.
stop_jobs() {
    local job pids=()
    for job in $(jobs -p); do
        pids+=($(process_tree "$job"))
    done
    if [ "${#pids[@]}" -gt 0 ]; then
        kill -TERM "${pids[@]}" 2>/dev/null || true
        kill -CONT "${pids[@]}" 2>/dev/null || true
    fi
}
trap stop_jobs EXIT

# --- What is printed, in suite order ---
#
# PRINTS holds "<kind>:<suite index>" entries in the order they print; print_ready prints from NEXT_PRINT on, as far as
# the jobs have ended. refused: a suite whose test file declares what can't be (no compile job); compile: a suite's
# compile; run: its binary's run.
PRINTS=()
NEXT_PRINT=0
SUITE_NAME=()
SUITE_REFUSAL=()
SUITE_ALONE=()
SUITE_BINARY=()

print_ready() {
    local entry kind i name
    while [ "$NEXT_PRINT" -lt "${#PRINTS[@]}" ]; do
        entry="${PRINTS[$NEXT_PRINT]}"
        kind="${entry%%:*}"
        i="${entry#*:}"
        name="${SUITE_NAME[$i]}"
        case "$kind" in
            compile|run) job_done "$kind.$name" || return 0 ;;
        esac
        NEXT_PRINT=$((NEXT_PRINT + 1))
        case "$kind" in
            refused)
                echo "ERROR: ${SUITE_REFUSAL[$i]}" >&2
                fail_suite "$name"
                ;;
            compile)
                cat "$LOG_DIR/compile.$name.log"
                if [ -f "$LOG_DIR/compile.$name.deps" ]; then
                    cat "$LOG_DIR/compile.$name.deps" >> "$CORE_DEPS_FILE"
                fi
                if [ "$(job_status "compile.$name")" = "0" ]; then
                    BINARIES+=("${SUITE_BINARY[$i]}")
                else
                    fail_suite "$name"
                fi
                ;;
            run)
                cat "$LOG_DIR/run.$name.log"
                if [ "$(job_status "run.$name")" = "0" ]; then
                    echo "PASS $name"
                else
                    fail_suite "$name"
                fi
                ;;
        esac
    done
}

# --- The jobs ---

# compile_suite <name> <module> <binary>: one suite's compile, with the arrays sources, compile_flags and link_flags as
# they were when its job started.
compile_suite() {
    local name="$1" module="$2" out="$3" source
    if [ "$COVERAGE" = "1" ]; then
        # For the report: a file with no code can't show up in llvm-cov, compiled or not.
        for source in "${sources[@]}"; do
            clang++ "${CORE_INCLUDES[@]}" "${compile_flags[@]}" -MM "$source" >> "$LOG_DIR/compile.$name.deps" 2>/dev/null || true
        done
    fi
    rm -f "$out.profraw"
    echo "==> Compiling unit tests ($module)..."
    # link_flags is empty for most .cpp tests; expanding an empty array trips
    # set -u on bash 3.2 (macOS), hence the +-form.
    core_cxx "${compile_flags[@]}" "${sources[@]}" ${link_flags[@]+"${link_flags[@]}"} -o "$out"
}

# compile_panel_source <source> <object>
compile_panel_source() {
    local kind=()
    [[ "$1" != *.mm ]] || kind=(-x objective-c++ -fobjc-arc "$MAC_DEFINE")
    core_cxx ${kind[@]+"${kind[@]}"} -std=gnu++20 -mmacosx-version-min=12.0 "$OPT_FLAG" -Wall "${INSTRUMENT_FLAGS[@]}" \
        "${PANEL_FLAGS[@]}" -c "$PROJECT_DIR/$1" -o "$2"
}

core_suite() {
    # One at a time: probe_report_check may run beside it, and a build slot allows two tests.
    export CTEST_PARALLEL_LEVEL=1
    core_tests_build && core_tests_run
}

run_binary() {
    # Only a coverage build reads the variable.
    LLVM_PROFILE_FILE="$1.profraw" "$1"
}

TEST_FILES=()
for test_file in "$PROJECT_DIR"/Tests/*Tests.mm "$PROJECT_DIR"/Tests/*Tests.cpp; do
    [ -e "$test_file" ] && TEST_FILES+=("$test_file")
done
if [ "${#TEST_FILES[@]}" -eq 0 ] && [ "$CORE_ACTIVE" = 0 ]; then
    echo "ERROR: no tests discovered in $PROJECT_DIR/Tests" >&2
    exit 1
fi

# The script suites first: check_sdk_free is as long as the longest compile. They print after the binaries, as before.
start_job script.probe_report_check python3 -I -B "$PROJECT_DIR/Tests/probe_report_check.py"
start_job script.check_sdk_free "$SCRIPT_DIR/check_sdk_free.sh"
start_job script.block_captures python3 -I -B "$SCRIPT_DIR/check_block_captures.py"

[ "$CORE_ACTIVE" = 0 ] || start_job script.core_tests core_suite

# The panel's library, before the suites that link it.
panel_objects=()
for source in "${PANEL_SOURCES[@]}"; do
    object="$TEST_BUILD_DIR/panel.$(basename "$source").o"
    rm -f "$object"
    panel_objects+=("$object")
    start_job "panel.$(basename "$source")" compile_panel_source "$source" "$object"
done
for source in "${PANEL_SOURCES[@]}"; do
    job="panel.$(basename "$source")"
    while ! job_done "$job"; do sleep 0.05; done
    cat "$LOG_DIR/$job.log"
    if [ "$(job_status "$job")" != "0" ]; then
        echo "ERROR: $source doesn't compile" >&2
        exit 1
    fi
done
rm -f "$PANEL_LIB"
xcrun libtool -static -no_warning_for_no_symbols -o "$PANEL_LIB" "${panel_objects[@]}"

for test_file in ${TEST_FILES[@]+"${TEST_FILES[@]}"}; do
    base="$(basename "$test_file")"
    name="${base%.*}"          # FooTests
    module="${base%Tests.*}"   # Foo
    i=$SUITE_COUNT
    SUITE_COUNT=$((SUITE_COUNT + 1))
    SUITE_NAME[$i]="$name"
    SUITE_REFUSAL[$i]=""
    SUITE_ALONE[$i]=0
    SUITE_BINARY[$i]="$TEST_BUILD_DIR/$name"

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
        compile_flags=(-x objective-c++ -fobjc-arc "$MAC_DEFINE")
        link_flags=(-framework Foundation -framework AppKit -Xlinker "$MAC_LIB")
    else
        compile_flags=()
        link_flags=()
    fi
    compile_flags+=(-std=gnu++20 -mmacosx-version-min=12.0 "$OPT_FLAG" -Wall "${INSTRUMENT_FLAGS[@]}")

    # Globbing is disabled for the splits so a literal * in a value cannot expand
    # to the working directory's contents.
    set -f
    for dep in $(directive_values TEST_DEPS "$test_file"); do
        if [ ! -f "$PROJECT_DIR/$dep" ]; then
            ! core_has "$(basename "$dep")" || continue
            SUITE_REFUSAL[$i]="$base declares missing TEST_DEPS file: $dep"
            break
        fi
        sources+=("$PROJECT_DIR/$dep")
    done
    for flag in $(directive_values TEST_CFLAGS "$test_file"); do
        compile_flags+=("${flag//@PROJECT@/$PROJECT_DIR}")
    done
    for framework in $(directive_values TEST_FRAMEWORKS "$test_file"); do
        link_flags+=(-framework "$framework")
    done
    for value in $(directive_values TEST_LIBS "$test_file"); do
        if [ "$value" = "panel" ]; then
            compile_flags+=("${PANEL_FLAGS[@]}")
            link_flags+=(-ObjC -Xlinker "$PANEL_LIB" "${PANEL_FRAMEWORKS[@]}")
        elif [ -z "${SUITE_REFUSAL[$i]}" ]; then
            SUITE_REFUSAL[$i]="$base declares TEST_LIBS: $value, and the only value is panel"
        fi
    done
    for value in $(directive_values TEST_RUN "$test_file"); do
        if [ "$value" = "alone" ]; then
            SUITE_ALONE[$i]=1
        elif [ -z "${SUITE_REFUSAL[$i]}" ]; then
            SUITE_REFUSAL[$i]="$base declares TEST_RUN: $value, and the only value is alone"
        fi
    done
    set +f

    if [ -n "${SUITE_REFUSAL[$i]}" ]; then
        PRINTS+=("refused:$i")
        continue
    fi
    PRINTS+=("compile:$i")
    start_job "compile.$name" compile_suite "$name" "$module" "${SUITE_BINARY[$i]}"
done

# Every compile, printed in suite order as it ends. The script suites may still be running.
while [ "$NEXT_PRINT" -lt "${#PRINTS[@]}" ]; do
    reap_jobs
    print_ready
    [ "$NEXT_PRINT" -lt "${#PRINTS[@]}" ] || break
    sleep 0.05
done

echo "==> Running unit tests..."
JOB_LIMIT="$JOBS"
# It runs programs of its own, so it counts as a test.
start_job script.shared_versions "$SCRIPT_DIR/check_shared_versions.sh"
ALONE=()
for i in $(seq 0 $((SUITE_COUNT - 1))); do
    name="${SUITE_NAME[$i]}"
    [ -z "${SUITE_REFUSAL[$i]}" ] && [ "$(job_status "compile.$name")" = "0" ] || continue
    PRINTS+=("run:$i")
    if [ "${SUITE_ALONE[$i]}" = "1" ]; then
        ALONE+=("$i")
    else
        start_job "run.$name" run_binary "${SUITE_BINARY[$i]}"
    fi
done
# Everything else ends first, the script suites too; then each that runs alone, by itself.
wait_for_jobs
for i in ${ALONE[@]+"${ALONE[@]}"}; do
    run_job "run.${SUITE_NAME[$i]}" run_binary "${SUITE_BINARY[$i]}"
    print_ready
done

# print_script_suite <job> <suite> <heading>: a script suite's output and verdict, where it printed when the suites ran
# one after another.
print_script_suite() {
    SUITE_COUNT=$((SUITE_COUNT + 1))
    echo "==> $3"
    cat "$LOG_DIR/$1.log"
    if [ "$(job_status "$1")" = "0" ]; then
        echo "PASS $2"
    else
        fail_suite "$2"
    fi
}
if [ "$CORE_ACTIVE" = 1 ]; then
    print_script_suite script.core_tests core_tests "Testing core/common and core/$CORE_COMPONENT..."
    for profile in "$CORE_BUILD_DIR"/*.profraw; do
        [ ! -f "$profile" ] || BINARIES+=("${profile%.profraw}")
    done
fi
print_script_suite script.probe_report_check probe_report_check "Checking the probe report against its fixtures..."
print_script_suite script.check_sdk_free check_sdk_free "Checking the view compiles with no SDK..."
print_script_suite script.shared_versions shared_versions \
    "Checking two versions of a shared header keep their own in one process..."
print_script_suite script.block_captures block_captures "Checking no block holds a reference parameter..."

if [ "$COVERAGE" = "1" ] && [ "${#BINARIES[@]}" -gt 0 ]; then
    echo "==> Coverage report (src/Core, core/$CORE_COMPONENT)..."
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
        "${CORE_COVERAGE_SOURCES[@]}"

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
