#!/bin/bash
#
# run_tests.sh - Compile and run unit tests for pure-logic Core modules.
#
# The modules under test are Foundation-only (no foobar2000 SDK), so they
# compile standalone with clang in ~1s — no Xcode target or SDK needed.
# Invoked as a gating phase by build.sh; exits non-zero on any failure.
#
# Tests run under ASan+UBSan: cheap at this scale and catches lifetime and
# index bugs in the parsing code paths.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_BUILD_DIR="$PROJECT_DIR/build/tests"

mkdir -p "$TEST_BUILD_DIR"

source "$PROJECT_DIR/../../shared/scripts/core_tests.sh"

core_begin -O1 -fsanitize=address,undefined -fno-omit-frame-pointer

OBJCXX_FLAGS=(-x objective-c++ -std=gnu++20 -fobjc-arc -O1 -Wall
              -fsanitize=address,undefined -fno-omit-frame-pointer -DJL_OBJC_PREFIX=foo_jl_tidal)

echo "==> Compiling shared/mac..."
for name in MacBridge.mm MacExecutor.mm MacClock.cpp MacFiles.cpp MacProcesses.cpp; do
    clang++ "$CORE_TARGET" "${CORE_INCLUDES[@]}" "${OBJCXX_FLAGS[@]}" -c "$CORE_ROOT/shared/mac/$name" \
        -o "$TEST_BUILD_DIR/${name%.*}.o"
done

# Through the linker: after -x objective-c++ clang would compile the object file.
LINK_FLAGS=(-Xlinker "$TEST_BUILD_DIR/MacBridge.o" -framework AppKit -framework Foundation -framework Security)

echo "==> Compiling unit tests (RequestHandle)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/RequestHandleTests.mm" \
    "$PROJECT_DIR/src/API/TidalRequestHandle.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/request_handle_tests"

# The whole API client, Foundation-only, against an NSURLProtocol stub.
API_CLIENT_SOURCES=(
    "$PROJECT_DIR/src/API/TidalAPI.mm"
    "$PROJECT_DIR/src/API/TidalHttpClient.mm"
    "$PROJECT_DIR/src/API/TidalRequestHandle.mm"
    "$PROJECT_DIR/src/API/TidalSession.mm"
    "$PROJECT_DIR/src/Core/TidalSearchResults.mm"
    "$PROJECT_DIR/src/Core/TidalModels.mm"
    "$PROJECT_DIR/src/Core/TidalErrors.mm"
)
API_CLIENT_LINK=(-Xlinker "$TEST_BUILD_DIR/MacExecutor.o" -Xlinker "$TEST_BUILD_DIR/MacClock.o")

echo "==> Compiling unit tests (RequestCancel)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/RequestCancelTests.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/request_cancel_tests"

# What each call sends, compared with core/tidal/tests/fixtures.
echo "==> Compiling unit tests (RecordedRequests)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/RecordedRequestsTests.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/recorded_requests_tests"

echo "==> Compiling unit tests (SourceEngine)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/SourceEngineTests.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/source_engine_tests"

# The settings behind it are the SDK's; the test stands in for them.
SDK_DIR="${FB2K_SDK_PATH:-$CORE_ROOT/SDK-2026-10-01}"
echo "==> Compiling unit tests (StreamResolver)..."
core_cxx "${OBJCXX_FLAGS[@]}" -isystem "$SDK_DIR" -isystem "$SDK_DIR/foobar2000" \
    "$PROJECT_DIR/Tests/StreamResolverTests.mm" \
    "$PROJECT_DIR/src/Services/TidalStreamResolver.mm" \
    "$PROJECT_DIR/src/Services/TidalAlbumTrackStore.mm" \
    "$PROJECT_DIR/src/Services/TidalSearchService.mm" \
    "$PROJECT_DIR/src/Services/TidalSharedServices.mm" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/stream_resolver_tests"

# The recorded sign-in scenarios. The test stands in for the clock, so MacClock.o stays out, and
# puts something of its own between the service and the Keychain's store.
echo "==> Compiling unit tests (AuthService)..."
clang++ "$CORE_TARGET" "${CORE_INCLUDES[@]}" "${OBJCXX_FLAGS[@]}" -DmakeSecretStore=makeKeychain \
    -c "$CORE_ROOT/shared/mac/MacSecrets.cpp" -o "$TEST_BUILD_DIR/MacSecrets.o"
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/AuthServiceTests.mm" \
    "$PROJECT_DIR/src/Services/TidalAuthService.mm" \
    "${API_CLIENT_SOURCES[@]}" -Xlinker "$TEST_BUILD_DIR/MacExecutor.o" -Xlinker "$TEST_BUILD_DIR/MacSecrets.o" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/auth_service_tests"

# What foobar2000 calls to play a track, over the real SDK.
SDK_FLAGS=(-DFOOBAR2000_HAVE_CFG_VAR_LEGACY=1 -isystem "$SDK_DIR" -isystem "$SDK_DIR/foobar2000" -isystem "$SDK_DIR/pfc"
    -Xlinker "$SDK_DIR/foobar2000/foobar2000_component_client/build/Release/libfoobar2000_component_client.a"
    -Xlinker "$SDK_DIR/foobar2000/helpers/build/Release/libfoobar2000_SDK_helpers.a"
    -Xlinker "$SDK_DIR/foobar2000/SDK/build/Release/libfoobar2000_SDK.a"
    -Xlinker "$SDK_DIR/foobar2000/shared/build/Release/libshared.a"
    -Xlinker "$SDK_DIR/pfc/build/Release/libpfc.a" -framework Cocoa)
echo "==> Compiling unit tests (Player)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/PlayerTests.mm" \
    "$PROJECT_DIR/src/Integration/Main.mm" \
    "$PROJECT_DIR"/src/Integration/{DecomposedNames,LookupCacheArchive,SharedDashCache,SyncMapArchive}.mm \
    "$PROJECT_DIR/src/Integration/TidalSourceProvider.mm" \
    "$PROJECT_DIR/src/Services/TidalSharedServices.mm" \
    "$CORE_DIR"/fb2k/{TidalAlbumArtExtractor,TidalConfig,TidalDashFlacFile,TidalHost,TidalInputDecoder}.cpp \
    "$CORE_DIR"/fb2k/{TidalMemoryFile,TidalPrefetch,TidalSources,TidalTrackInfo}.cpp \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    -Xlinker "$TEST_BUILD_DIR/MacFiles.o" -Xlinker "$TEST_BUILD_DIR/MacProcesses.o" \
    "${SDK_FLAGS[@]}" "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/player_tests"

# What a pull and a push do with the playlists, on one thread that the test drives.
echo "==> Compiling unit tests (Sync)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/SyncTests.mm" \
    "$PROJECT_DIR/src/Integration/SyncMapArchive.mm" \
    "$CORE_DIR"/fb2k/{TidalConfig,TidalHost,TidalPlaylistHost,TidalPlaylistLock,TidalSources,TidalSync,TidalTrackInfo}.cpp \
    "${SDK_FLAGS[@]}" "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/sync_tests"

# What saving tracks leaves on the disk, on one thread that the test drives. The network and ffmpeg are the test's.
echo "==> Compiling unit tests (Saver)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/SaverTests.mm" \
    "$PROJECT_DIR"/src/Integration/{DecomposedNames,TidalMenuActions}.mm \
    "$CORE_DIR"/fb2k/{TidalConfig,TidalHost,TidalSavedFiles,TidalSaveMenu,TidalSaver}.cpp \
    -Xlinker "$TEST_BUILD_DIR/MacFiles.o" -Xlinker "$TEST_BUILD_DIR/MacProcesses.o" \
    "${SDK_FLAGS[@]}" "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/saver_tests"

echo "==> Compiling unit tests (DownloadPanel)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/DownloadPanelTests.mm" \
    "$PROJECT_DIR/src/UI/TidalDownloadPanel.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/download_panel_tests"

echo "==> Compiling unit tests (Lookup)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/LookupTests.mm" \
    "$PROJECT_DIR/src/Integration/LookupCacheArchive.mm" \
    "$CORE_DIR"/fb2k/{TidalConfig,TidalHost,TidalLookupService}.cpp \
    "${SDK_FLAGS[@]}" "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/lookup_tests"

# The preferences page, with the sign-in's rig. The test stands in for the clock.
echo "==> Compiling unit tests (Prefs)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/PrefsTests.mm" \
    "$PROJECT_DIR/src/UI/TidalPreferencesController.mm" \
    "$PROJECT_DIR/src/Services/TidalAuthService.mm" \
    "$CORE_DIR"/fb2k/{TidalConfig,TidalHost,TidalPreferences,TidalTrackInfo}.cpp \
    "${API_CLIENT_SOURCES[@]}" -Xlinker "$TEST_BUILD_DIR/MacExecutor.o" -Xlinker "$TEST_BUILD_DIR/MacSecrets.o" \
    "${SDK_FLAGS[@]}" "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/prefs_tests"

# The browser panel, over the SDK's playlists. The network and the sign-in are the test's.
echo "==> Compiling unit tests (Browser)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/BrowserTests.mm" \
    "$PROJECT_DIR"/src/UI/{TidalAlbumArtCache,TidalBrowserController}.mm \
    "$PROJECT_DIR"/src/Services/{TidalAlbumTrackStore,TidalSearchService,TidalStreamResolver}.mm \
    "$CORE_DIR"/fb2k/{TidalConfig,TidalHost,TidalPlaylistHost,TidalPlaylistLock,TidalSources,TidalSync,TidalTrackInfo}.cpp \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${SDK_FLAGS[@]}" "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/browser_tests"

echo "==> Compiling unit tests (ArtCache)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/ArtCacheTests.mm" \
    "$PROJECT_DIR/src/UI/TidalAlbumArtCache.mm" \
    "$CORE_DIR/fb2k/TidalConfig.cpp" \
    "${API_CLIENT_SOURCES[@]}" "${API_CLIENT_LINK[@]}" \
    "${SDK_FLAGS[@]}" "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/art_cache_tests"

echo "==> Compiling unit tests (Bridge)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/BridgeTests.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/bridge_tests"

echo "==> Compiling unit tests (DashCache)..."
core_cxx "${OBJCXX_FLAGS[@]}" \
    "$PROJECT_DIR/Tests/DashCacheTests.mm" \
    "$PROJECT_DIR/src/Integration/SharedDashCache.mm" \
    "$PROJECT_DIR/src/API/TidalHttpClient.mm" "${API_CLIENT_LINK[@]}" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/dash_cache_tests"

# Compares with the results recorded in core/tidal/tests/fixtures.
echo "==> Compiling unit tests (RecordedBehaviour)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/RecordedBehaviourTests.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/recorded_behaviour_tests"

echo "==> Compiling unit tests (RecordedAnswers)..."
core_cxx "${OBJCXX_FLAGS[@]}" "-DJL_FIXTURES=\"$CORE_DIR/tests/fixtures\"" \
    "$PROJECT_DIR/Tests/RecordedAnswersTests.mm" \
    "$PROJECT_DIR/src/API/TidalSession.mm" \
    "$PROJECT_DIR/src/Core/TidalErrors.mm" \
    "$PROJECT_DIR/src/Core/TidalModels.mm" \
    "$PROJECT_DIR/src/Core/TidalSearchResults.mm" \
    "${LINK_FLAGS[@]}" \
    -o "$TEST_BUILD_DIR/recorded_answers_tests"

echo "==> Running unit tests..."
"$TEST_BUILD_DIR/recorded_answers_tests"
"$TEST_BUILD_DIR/recorded_behaviour_tests"
"$TEST_BUILD_DIR/bridge_tests"
"$TEST_BUILD_DIR/request_handle_tests"
"$TEST_BUILD_DIR/request_cancel_tests"
"$TEST_BUILD_DIR/recorded_requests_tests"
"$TEST_BUILD_DIR/source_engine_tests"
"$TEST_BUILD_DIR/dash_cache_tests"
"$TEST_BUILD_DIR/stream_resolver_tests"
"$TEST_BUILD_DIR/auth_service_tests"
"$TEST_BUILD_DIR/player_tests"
"$TEST_BUILD_DIR/sync_tests"
"$TEST_BUILD_DIR/saver_tests"
"$TEST_BUILD_DIR/download_panel_tests"
"$TEST_BUILD_DIR/lookup_tests"
"$TEST_BUILD_DIR/prefs_tests"
"$TEST_BUILD_DIR/browser_tests"
"$TEST_BUILD_DIR/art_cache_tests"

core_tests_build
core_tests_run
