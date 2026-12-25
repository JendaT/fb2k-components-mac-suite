#!/bin/bash
#
# core_tests.sh - The shared C++ core in a component's tests. See docs/cpp-core/PLAN.md, section 2.
#
# Source it from Scripts/run_tests.sh, with PROJECT_DIR and TEST_BUILD_DIR set:
#
#   source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"
#   core_begin -O1 [sanitizer flags]    check the layers, build build/tests/core/libcore.a
#   core_cxx <clang++ arguments>        clang++ with core's include paths, linked with libcore.a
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

# _core_wait <pid>...: waits for each, fails if one failed.
_core_wait() {
    local pid failed=0
    for pid in "$@"; do
        wait "$pid" || failed=1
    done
    return $failed
}

core_begin() {
    [ "$CORE_ACTIVE" = 1 ] || return 0
    CORE_FLAGS=("$@")
    "$CORE_ROOT/core/check_layers.sh" || return 1

    local jobs source object kind objects=() pids=() sources=()
    jobs="${JL_COMPILE_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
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
        clang++ $([[ "$source" != *.c ]] || echo "-x c") "${kind[@]}" \
            ${CORE_FLAGS[@]+"${CORE_FLAGS[@]}"} "${CORE_INCLUDES[@]}" -c "$source" -o "$object" &
        pids+=("$!")
        if [ "${#pids[@]}" -ge "$jobs" ]; then
            _core_wait "${pids[@]}" || { echo "ERROR: core didn't compile" >&2; return 1; }
            pids=()
        fi
    done
    if [ "${#pids[@]}" -gt 0 ]; then
        _core_wait "${pids[@]}" || { echo "ERROR: core didn't compile" >&2; return 1; }
    fi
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
    local folder test_file name kind pids=() jobs
    jobs="${JL_COMPILE_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
    CORE_BUILT=()
    for folder in "$@"; do
        for test_file in "$folder"/*Tests.cpp "$folder"/*Tests.mm; do
            [ -f "$test_file" ] || continue
            name="$(basename "$test_file")"
            name="$(basename "$(dirname "$folder")")_${name%.*}"
            kind=("$CORE_TARGET" -std=gnu++20 -Wall)
            [[ "$test_file" != *.mm ]] || kind+=(-x objective-c++ -fobjc-arc -framework Foundation)
            core_cxx "${kind[@]}" ${CORE_FLAGS[@]+"${CORE_FLAGS[@]}"} "-DJL_FIXTURES=\"$folder/fixtures\"" \
                "$test_file" -o "$CORE_BUILD_DIR/$name" &
            pids+=("$!")
            CORE_BUILT+=("$CORE_BUILD_DIR/$name")
            if [ "${#pids[@]}" -ge "$jobs" ]; then
                _core_wait "${pids[@]}" || { echo "ERROR: core tests didn't compile" >&2; return 1; }
                pids=()
            fi
        done
    done
    if [ "${#pids[@]}" -gt 0 ]; then
        _core_wait "${pids[@]}" || { echo "ERROR: core tests didn't compile" >&2; return 1; }
    fi
}

# _core_common_key: everything the result of core/common's tests depends on.
_core_common_key() {
    {
        clang++ --version
        sw_vers
        echo "${CORE_FLAGS[*]-} $CORE_TARGET sqlite=$(core_uses sqlite && echo 1) gzip=$(core_uses gzip && echo 1)"
        cat "$CORE_ROOT/shared/scripts/core_tests.sh"
        cd "$CORE_ROOT" && find core/common -type f ! -name .DS_Store -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256
    } | shasum -a 256 | cut -d' ' -f1
}

core_tests_build() {
    [ "$CORE_ACTIVE" = 1 ] || return 0
    local folders=("$CORE_ROOT/core/common/tests") key passed="$HOME/Library/Caches/jl-core-tests"
    ! core_uses sqlite || folders+=("$CORE_ROOT/core/common/sqlite/tests")
    ! core_uses gzip || folders+=("$CORE_ROOT/core/common/gzip/tests")
    key="$(_core_common_key)" || return 1
    if [ -f "$passed/$key" ] && [ -z "${JL_CORE_TESTS_ALWAYS:-}" ]; then
        echo "==> Tests of core/common: passed before with this code, compiler and flags (${key:0:12})"
    else
        echo "==> Compiling tests of core/common..."
        _core_compile_tests "${folders[@]}" || return 1
        CORE_TEST_BINARIES=(${CORE_BUILT[@]+"${CORE_BUILT[@]}"})
        core_tests_run || return 1
        mkdir -p "$passed" && touch "$passed/$key"
    fi
    echo "==> Compiling core tests..."
    _core_compile_tests "$CORE_DIR/tests" || return 1
    CORE_TEST_BINARIES=(${CORE_BUILT[@]+"${CORE_BUILT[@]}"})
    CORE_OWN_TESTS=${#CORE_TEST_BINARIES[@]}
}

# Runs them all, then fails if one failed.
core_tests_run() {
    [ "$CORE_ACTIVE" = 1 ] || return 0
    local binary failed=0
    echo "==> Running core tests..."
    for binary in ${CORE_TEST_BINARIES[@]+"${CORE_TEST_BINARIES[@]}"}; do
        echo "    $(basename "$binary")"
        LLVM_PROFILE_FILE="$binary.profraw" "$binary" || { echo "FAIL $(basename "$binary")"; failed=1; }
    done
    return $failed
}
