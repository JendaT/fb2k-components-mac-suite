#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core models.
#
# The models under test are Foundation-only (no foobar2000 SDK), so they
# compile standalone with clang in ~1s — no Xcode target or SDK needed.
# Compilation runs in parallel; test execution stays serial.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1

echo "==> Compiling unit tests (PlorgPathCodec, PlorgTreeYamlCodec, TreeNode format, PlorgTreeOps, PlorgVolumeSyncLogic, MirrorWalk, XMLCheck, TraktorCollectionFile, LinkStore, TraktorProcess)..."

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/PathCodecTests.mm" \
    "$PROJECT_DIR/src/Core/PlorgPathCodec.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/pathcodec_tests" &
PATHCODEC_PID=$!

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/TreeYamlCodecTests.mm" \
    "$PROJECT_DIR/src/Core/PlorgTreeYamlCodec.mm" \
    "$PROJECT_DIR/src/Core/TreeNode.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/treeyaml_tests" &
TREEYAML_PID=$!

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/TreeNodeFormatTests.mm" \
    "$PROJECT_DIR/src/Core/TreeNode.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/treenode_tests" &
TREENODE_PID=$!

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/TreeOpsTests.mm" \
    "$PROJECT_DIR/src/Core/PlorgTreeOps.mm" \
    "$PROJECT_DIR/src/Core/PlorgPathCodec.mm" \
    "$PROJECT_DIR/src/Core/TreeNode.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/treeops_tests" &
TREEOPS_PID=$!

# shared/jl_link_paths_core.h: header-only, so the test file is the only source.
core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/LinkPathsCoreTests.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/linkpaths_tests" &
LINKPATHS_PID=$!

# shared/jl_link_paths.h needs the SDK: compiled from a file that uses all of it, into an object never linked, so
# the header is checked while plorg doesn't call it yet. Every jl_link_paths symbol emitted must be hidden (D218).
SDK_DIR="$(ruby -r "$PROJECT_DIR/../../shared/sdk_config.rb" -e 'print File.expand_path(Fb2kSdk.path, ARGV[0])' "$PROJECT_DIR")"
LINKPATHS_CHECK_O="$TEST_BUILD_DIR/linkpaths_header_check.o"
(
    core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O0 -Wall \
        -isystem "$SDK_DIR" -isystem "$SDK_DIR/foobar2000" -isystem "$SDK_DIR/pfc" \
        -c "$PROJECT_DIR/Tests/LinkPathsHeaderCheck.mm" \
        -o "$LINKPATHS_CHECK_O" || exit 1
    SYMBOLS="$(nm -m "$LINKPATHS_CHECK_O" | grep jl_link_paths || true)"
    if [ -z "$SYMBOLS" ]; then
        echo "ERROR: jl_link_paths.h check emitted no jl_link_paths symbol to look at" >&2; exit 1
    fi
    # nm -m: "external" and "weak external" would be exported; "private external" and "non-external" are not.
    if echo "$SYMBOLS" | grep -qE '\) (weak )?external '; then
        echo "ERROR: jl_link_paths.h emits symbols that are not hidden:" >&2
        echo "$SYMBOLS" | grep -E '\) (weak )?external ' >&2; exit 1
    fi
    echo "jl_link_paths.h check: compiled; $(echo "$SYMBOLS" | wc -l | tr -d ' ') jl_link_paths symbols, none exported"
) &
LINKPATHS_HEADER_PID=$!

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/VolumeSyncLogicTests.mm" \
    "$PROJECT_DIR/src/Core/PlorgVolumeSyncLogic.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/volumesync_tests" &
VOLUMESYNC_PID=$!

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/MirrorWalkTests.mm" \
    "$PROJECT_DIR/src/Core/MirrorWalk.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/mirrorwalk_tests" &
MIRRORWALK_PID=$!

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/XMLCheckTests.mm" \
    "$PROJECT_DIR/src/Core/XMLCheck.mm" \
    "$PROJECT_DIR/src/Core/MacDisk.mm" \
    "$PROJECT_DIR/../../shared/mac/MacFiles.cpp" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/xmlcheck_tests" &
XMLCHECK_PID=$!

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/TraktorCollectionFileTests.mm" \
    "$PROJECT_DIR/src/Core/MacDisk.mm" \
    "$PROJECT_DIR/../../shared/mac/MacFiles.cpp" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/traktorfile_tests" &
TRAKTORFILE_PID=$!

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/LinkStoreTests.mm" \
    "$PROJECT_DIR/src/Core/MacDisk.mm" \
    "$PROJECT_DIR/../../shared/mac/MacFiles.cpp" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/linkstore_tests" &
LINKSTORE_PID=$!

core_cxx -x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall \
    "$PROJECT_DIR/Tests/TraktorProcessTests.mm" \
    "$PROJECT_DIR/src/Core/TraktorProcess.mm" \
    -framework Foundation \
    -o "$TEST_BUILD_DIR/traktorprocess_tests" &
TRAKTORPROCESS_PID=$!

COMPILE_FAILED=0
wait "$PATHCODEC_PID"  || { echo "ERROR: PlorgPathCodec tests failed to compile" >&2;      COMPILE_FAILED=1; }
wait "$TREEYAML_PID"   || { echo "ERROR: PlorgTreeYamlCodec tests failed to compile" >&2;  COMPILE_FAILED=1; }
wait "$TREENODE_PID"   || { echo "ERROR: TreeNode format tests failed to compile" >&2;     COMPILE_FAILED=1; }
wait "$TREEOPS_PID"    || { echo "ERROR: PlorgTreeOps tests failed to compile" >&2;        COMPILE_FAILED=1; }
wait "$LINKPATHS_PID"  || { echo "ERROR: link paths core tests failed to compile" >&2;     COMPILE_FAILED=1; }
wait "$LINKPATHS_HEADER_PID" || { echo "ERROR: jl_link_paths.h check failed" >&2;        COMPILE_FAILED=1; }
wait "$VOLUMESYNC_PID" || { echo "ERROR: PlorgVolumeSyncLogic tests failed to compile" >&2; COMPILE_FAILED=1; }
wait "$MIRRORWALK_PID" || { echo "ERROR: MirrorWalk tests failed to compile" >&2;        COMPILE_FAILED=1; }
wait "$XMLCHECK_PID"    || { echo "ERROR: XMLCheck tests failed to compile" >&2;              COMPILE_FAILED=1; }
wait "$TRAKTORFILE_PID" || { echo "ERROR: TraktorCollectionFile tests failed to compile" >&2; COMPILE_FAILED=1; }
wait "$LINKSTORE_PID"   || { echo "ERROR: LinkStore tests failed to compile" >&2;             COMPILE_FAILED=1; }
wait "$TRAKTORPROCESS_PID" || { echo "ERROR: TraktorProcess tests failed to compile" >&2;           COMPILE_FAILED=1; }

if [ "$COMPILE_FAILED" -ne 0 ]; then
    echo "ERROR: unit test compilation failed" >&2
    exit 1
fi

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/pathcodec_tests"
"$TEST_BUILD_DIR/treeyaml_tests"
"$TEST_BUILD_DIR/treenode_tests"
"$TEST_BUILD_DIR/treeops_tests"
"$TEST_BUILD_DIR/linkpaths_tests"
"$TEST_BUILD_DIR/volumesync_tests"
"$TEST_BUILD_DIR/mirrorwalk_tests"
"$TEST_BUILD_DIR/xmlcheck_tests"
"$TEST_BUILD_DIR/traktorfile_tests"
"$TEST_BUILD_DIR/linkstore_tests"
"$TEST_BUILD_DIR/traktorprocess_tests"

core_tests_build
core_tests_run

# Offline profile tools: each runs against synthetic profiles in a temp folder.
echo "==> Running shadow link migration tool tests..."
"$SCRIPT_DIR/tests/test_shadow_link_migrate.sh"
echo "==> Running metadb cleanup tool tests..."
"$SCRIPT_DIR/tests/test_metadb_cleanup.sh"
echo "==> Running volume registry prune tool tests..."
"$SCRIPT_DIR/tests/test_volume_registry_prune.sh"
# The quit-time metadb migrator script, rendered from source and run the way
# NSTask runs it (/bin/sh -c), against synthetic databases. About 50 s.
echo "==> Running quit-time metadb migrator tests..."
"$SCRIPT_DIR/tests/test_migrator.sh" "$SCRIPT_DIR/../src/Core/VolumeSyncService.mm"
