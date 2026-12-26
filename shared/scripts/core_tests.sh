#!/bin/bash
#
# core_tests.sh - The shared C++ core in a component's tests. See docs/cpp-core/PLAN.md, section 2.
#
# Source it from Scripts/run_tests.sh, with PROJECT_DIR and TEST_BUILD_DIR set:
#
#   source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"
#   core_begin -O1 [sanitizer flags]    check the layers, build build/tests/core/libcore.a
#   core_cxx <clang++ arguments>        clang++ with core's include paths, linked with libcore.a
#   core_later <clang++ arguments>      the same for later: compiles up to JL_COMPILE_JOBS sources at once
#   core_wait                           finish what core_later started, fail if anything of it failed
#   core_tests_build                    build the tests of core/<component>; build and run those of core/common
#   core_tests_run                      run the component's
#
# The tests of core/common give the same result in every component, so they run once for each state of core/common,
# compiler, system and flags. A pass is remembered in ~/Library/Caches/jl-core-tests; JL_CORE_TESTS_ALWAYS=1 runs them anyway.
#
# Until the component has core/<component>/CMakeLists.txt, core_cxx only adds the include paths and the others do
# nothing; a folder that holds more than services.txt without that file is an error. The file also says which of
# core/common/sqlite and gzip belong in the library.
#
# Sets: CORE_ACTIVE           0 or 1
#       CORE_INCLUDES         include flags, for compiles that don't go through core_cxx
#       CORE_TEST_BINARIES    after core_tests_build; core_tests_run writes <binary>.profraw in a coverage build
#       CORE_OWN_TESTS        how many of them are the component's own
#       CORE_COVERAGE_SOURCES the files of src/Core and core/<component> that exist
#
# A source that several core_later programs name with the same flags is compiled once and linked into each. The objects
# live for one run only: they are deleted at the start of the next, so none can be older than its sources.
#
# Works with bash 3.2 and set -euo pipefail.

CORE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# No sounds from the tests that this script and run_tests.sh start.
DYLD_INSERT_LIBRARIES="$("$CORE_ROOT/core/tools/quiet.sh")"
if [ -n "$DYLD_INSERT_LIBRARIES" ]; then export DYLD_INSERT_LIBRARIES; else unset DYLD_INSERT_LIBRARIES; fi
CORE_COMPONENT="$(basename "$PROJECT_DIR")"
CORE_COMPONENT="${CORE_COMPONENT#foo_jl_}"
CORE_COMPONENT="${CORE_COMPONENT%_mac}"
CORE_COMPONENT="${CORE_COMPONENT%_ext}"
CORE_DIR="$CORE_ROOT/core/$CORE_COMPONENT"
CORE_BUILD_DIR="$TEST_BUILD_DIR/core"
CORE_LIB="$CORE_BUILD_DIR/libcore.a"
CORE_FLAGS=()
CORE_LINK=()
# The product's oldest macOS: the compiler refuses what that one lacks.
CORE_TARGET=-mmacosx-version-min=12.0
CORE_TEST_BINARIES=()
CORE_OWN_TESTS=0

CORE_ACTIVE=0
if [ -f "$CORE_DIR/CMakeLists.txt" ]; then
    CORE_ACTIVE=1
elif [ -d "$CORE_DIR" ]; then
    _file="$(find "$CORE_DIR" -type f ! -name services.txt ! -name .DS_Store | head -1)"
    if [ -n "$_file" ]; then
        echo "ERROR: $_file is in no build: $CORE_DIR/CMakeLists.txt is missing" >&2
        exit 1
    fi
fi

CORE_INCLUDES=(-I "$CORE_ROOT/core" -I "$CORE_ROOT/shared/mac")
[ ! -d "$CORE_DIR/third_party" ] || CORE_INCLUDES+=(-isystem "$CORE_DIR/third_party")

CORE_COVERAGE_SOURCES=()
for _file in "$PROJECT_DIR"/src/Core/*.h "$PROJECT_DIR"/src/Core/*.mm "$PROJECT_DIR"/src/Core/*.cpp \
    "$CORE_DIR"/*.h "$CORE_DIR"/*.cpp; do
    [ ! -f "$_file" ] || CORE_COVERAGE_SOURCES+=("$_file")
done
unset _file

# core_uses <sqlite|gzip>: whether the component's CMakeLists.txt asks for it.
core_uses() {
    sed 's/#.*//' "$CORE_DIR/CMakeLists.txt" | grep -qw "jl_$1"
}

# core_has <file name>: whether that module of the component is in core now, whatever its extension was in src/Core.
core_has() {
    [ "$CORE_ACTIVE" = 1 ] && { [ -f "$CORE_DIR/${1%.*}.cpp" ] || [ -f "$CORE_DIR/${1%.*}.h" ]; }
}

CORE_JOBS="${JL_COMPILE_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
CORE_OBJECT_DIR="$TEST_BUILD_DIR/objects"
CORE_OBJECT_KEYS=()
CORE_JOB_PIDS=()
CORE_JOB_LOGS=()
CORE_LATER_LINKS=()
rm -rf "$CORE_OBJECT_DIR"
mkdir -p "$CORE_OBJECT_DIR"

# _core_job <command>...: starts it once fewer than CORE_JOBS run. Its output is printed when it is waited for.
_core_job() {
    local log="$CORE_OBJECT_DIR/job${#CORE_JOB_PIDS[@]}.log"
    while [ "$(jobs -rp | wc -l)" -ge "$CORE_JOBS" ]; do sleep 0.02; done
    "$@" > "$log" 2>&1 &
    CORE_JOB_PIDS+=("$!")
    CORE_JOB_LOGS+=("$log")
}

# Waits for every job, prints their output in the order they started, fails if one failed.
_core_jobs_end() {
    local i failed=0
    for ((i = 0; i < ${#CORE_JOB_PIDS[@]}; i++)); do
        wait "${CORE_JOB_PIDS[$i]}" || failed=1
        cat "${CORE_JOB_LOGS[$i]}"
    done
    CORE_JOB_PIDS=()
    CORE_JOB_LOGS=()
    return $failed
}

# clang++ in one step would compile the sources one after another, and again for the next program.
core_later() {
    local compile=("${CORE_INCLUDES[@]}") link=() sources=() only=0 out="" source key i line program=(clang++)
    while [ $# -gt 0 ]; do
        case "$1" in
            -c) only=1 ;;
            -o) out="$2"; shift ;;
            # What clang takes with a value of its own. Any other such option would leave its value as a source below.
            -x|-I|-isystem|-include) compile+=("$1" "$2"); shift ;;
            -framework|-Xlinker) link+=("$1" "$2"); shift ;;
            -ObjC|-l*|*.a|*.o) link+=("$1") ;;
            -*) compile+=("$1"); link+=("$1") ;;
            *.cpp|*.mm|*.c) sources+=("$1"); link+=("source:$1") ;;
            *) echo "ERROR: core_later doesn't know the argument $1" >&2; return 1 ;;
        esac
        shift
    done
    [ -n "$out" ] || { echo "ERROR: core_later needs -o" >&2; return 1; }
    if [ "$only" = 1 ]; then
        [ "${#sources[@]}" = 1 ] || { echo "ERROR: core_later -c takes one source" >&2; return 1; }
        _core_job clang++ "${compile[@]}" -c "${sources[0]}" -o "$out"
        return
    fi
    for source in ${link[@]+"${link[@]}"}; do
        if [[ "$source" != source:* ]]; then
            program+=("$source")
            continue
        fi
        source="${source#source:}"
        [ -f "$source" ] || { echo "ERROR: no such file: $source" >&2; return 1; }
        printf -v key '%q ' "${compile[@]}" "$source"
        for ((i = 0; i < ${#CORE_OBJECT_KEYS[@]}; i++)); do
            [ "${CORE_OBJECT_KEYS[$i]}" != "$key" ] || break
        done
        if [ "$i" = "${#CORE_OBJECT_KEYS[@]}" ]; then
            CORE_OBJECT_KEYS+=("$key")
            _core_job clang++ "${compile[@]}" -c "$source" -o "$CORE_OBJECT_DIR/$i.o"
        fi
        program+=("$CORE_OBJECT_DIR/$i.o")
    done
    printf -v line '%q ' "${program[@]}" ${CORE_LINK[@]+"${CORE_LINK[@]}"} -o "$out"
    CORE_LATER_LINKS+=("$line")
}

core_wait() {
    local line links=(${CORE_LATER_LINKS[@]+"${CORE_LATER_LINKS[@]}"})
    CORE_LATER_LINKS=()
    _core_jobs_end || { echo "ERROR: the tests didn't compile" >&2; return 1; }
    for line in ${links[@]+"${links[@]}"}; do
        eval "_core_job $line"
    done
    _core_jobs_end || { echo "ERROR: the tests didn't link" >&2; return 1; }
}

core_begin() {
    [ "$CORE_ACTIVE" = 1 ] || return 0
    CORE_FLAGS=("$@")
    "$CORE_ROOT/core/check_layers.sh" || return 1

    local source object kind objects=() sources=()
    CORE_LINK=(-Xlinker "$CORE_LIB" -framework Accelerate)
    sources=("$CORE_ROOT"/core/common/*.cpp "$CORE_DIR"/*.cpp)
    if core_uses sqlite; then
        sources+=("$CORE_ROOT"/core/common/sqlite/*.cpp)
        CORE_LINK+=(-lsqlite3)
    fi
    if core_uses gzip; then
        sources+=("$CORE_ROOT"/core/common/gzip/*.cpp)
        CORE_LINK+=(-lz)
    fi
    if [ -d "$CORE_DIR/third_party" ]; then
        while IFS= read -r source; do
            sources+=("$source")
        done < <(find "$CORE_DIR/third_party" \( -name '*.cpp' -o -name '*.c' \) | sort)
    fi

    echo "==> Compiling core/$CORE_COMPONENT and core/common..."
    rm -rf "$CORE_BUILD_DIR"
    mkdir -p "$CORE_BUILD_DIR"
    # Something to archive while there are no sources yet.
    printf 'namespace { [[maybe_unused]] const int empty = 0; }\n' > "$CORE_BUILD_DIR/empty.cpp"
    sources+=("$CORE_BUILD_DIR/empty.cpp")
    for source in "${sources[@]}"; do
        [ -f "$source" ] || continue
        # The path in the name: two folders may each have a file of one name.
        object="${source#"$CORE_ROOT"/}"
        object="$CORE_BUILD_DIR/$(echo "$object" | tr '/ ' '__').o"
        objects+=("$object")
        kind=("$CORE_TARGET" -std=gnu++20 -Wall)
        [[ "$source" != *.c ]] || kind=("$CORE_TARGET")
        [[ "$source" != */third_party/* ]] || kind+=(-w)
        _core_job clang++ $([[ "$source" != *.c ]] || echo "-x c") "${kind[@]}" \
            ${CORE_FLAGS[@]+"${CORE_FLAGS[@]}"} "${CORE_INCLUDES[@]}" -c "$source" -o "$object"
    done
    _core_jobs_end || { echo "ERROR: core didn't compile" >&2; return 1; }
    # libtool says which objects are empty; the header-only ones are.
    xcrun libtool -static -no_warning_for_no_symbols -o "$CORE_LIB" "${objects[@]}"
}

# clang++ with core. The archive goes to the linker by name, since -x objective-c++ would apply to it otherwise.
core_cxx() {
    local argument
    for argument in "$@"; do
        case "$argument" in
            -c|-fsyntax-only|-MM)
                clang++ "${CORE_INCLUDES[@]}" "$@"
                return
                ;;
        esac
    done
    clang++ "${CORE_INCLUDES[@]}" "$@" ${CORE_LINK[@]+"${CORE_LINK[@]}"}
}

# _core_compile_tests <folder>...: adds the programs to CORE_BUILT.
_core_compile_tests() {
    local folder test_file name kind
    CORE_BUILT=()
    for folder in "$@"; do
        for test_file in "$folder"/*Tests.cpp "$folder"/*Tests.mm; do
            [ -f "$test_file" ] || continue
            name="$(basename "$test_file")"
            name="$(basename "$(dirname "$folder")")_${name%.*}"
            kind=("$CORE_TARGET" -std=gnu++20 -Wall)
            [[ "$test_file" != *.mm ]] || kind+=(-x objective-c++ -fobjc-arc -framework Foundation)
            core_later "${kind[@]}" ${CORE_FLAGS[@]+"${CORE_FLAGS[@]}"} "-DJL_FIXTURES=\"$folder/fixtures\"" \
                "$test_file" -o "$CORE_BUILD_DIR/$name" || return 1
            CORE_BUILT+=("$CORE_BUILD_DIR/$name")
        done
    done
    core_wait
}

# _core_common_key <folder>: everything the result of the tests in that folder of core/common depends on. The folder
# decides, not the component: libcore.a gives a test only the objects it uses.
_core_common_key() {
    {
        clang++ --version
        sw_vers
        echo "${CORE_FLAGS[*]-} $CORE_TARGET ${1#"$CORE_ROOT"/}"
        cat "$CORE_ROOT/shared/scripts/core_tests.sh"
        cd "$CORE_ROOT" && find core/common -type f ! -name .DS_Store -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256
    } | shasum -a 256 | cut -d' ' -f1
}

core_tests_build() {
    [ "$CORE_ACTIVE" = 1 ] || return 0
    local folders=("$CORE_ROOT/core/common/tests") folder key passed="$HOME/Library/Caches/jl-core-tests"
    ! core_uses sqlite || folders+=("$CORE_ROOT/core/common/sqlite/tests")
    ! core_uses gzip || folders+=("$CORE_ROOT/core/common/gzip/tests")
    mkdir -p "$passed/locks" || return 1
    for folder in "${folders[@]}"; do
        key="$(_core_common_key "$folder")" || return 1
        # Another component may be at the same tests: wait for its result. The lock goes when this process ends.
        exec 8>>"$passed/locks/$key" || return 1
        lockf -s 8 || return 1
        if [ -f "$passed/$key" ] && [ -z "${JL_CORE_TESTS_ALWAYS:-}" ]; then
            echo "==> Tests of ${folder#"$CORE_ROOT"/}: passed before with this code, compiler and flags (${key:0:12})"
        else
            echo "==> Compiling ${folder#"$CORE_ROOT"/}..."
            _core_compile_tests "$folder" || return 1
            CORE_TEST_BINARIES=(${CORE_BUILT[@]+"${CORE_BUILT[@]}"})
            core_tests_run || return 1
            touch "$passed/$key" || return 1
        fi
        exec 8>&-
    done
    echo "==> Compiling core tests..."
    _core_compile_tests "$CORE_DIR/tests" || return 1
    CORE_TEST_BINARIES=(${CORE_BUILT[@]+"${CORE_BUILT[@]}"})
    CORE_OWN_TESTS=${#CORE_TEST_BINARIES[@]}
}

_core_run_test() {
    echo "    $(basename "$1")"
    LLVM_PROFILE_FILE="$1.profraw" "$1" || { echo "FAIL $(basename "$1")"; return 1; }
}

# Runs them all, then fails if one failed. As many at once as the build slot allows ctest, one outside a slot.
core_tests_run() {
    [ "$CORE_ACTIVE" = 1 ] || return 0
    local binary CORE_JOBS="${CTEST_PARALLEL_LEVEL:-1}"
    echo "==> Running core tests..."
    for binary in ${CORE_TEST_BINARIES[@]+"${CORE_TEST_BINARIES[@]}"}; do
        _core_job _core_run_test "$binary"
    done
    _core_jobs_end
}
