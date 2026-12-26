//
//  PanelPartsServiceTests.mm
//  foo_simplaylist_mac
//
//  The parts the Mac hands to core's panel controller (src/Integration/PanelPartsService.h): every one is there, and is the
//  one the panels here use. Over Tests/FakeSdkHost, with a whole panel's own surroundings.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/UI/SimPlaylistController.mm src/UI/SimPlaylistController+Binding.mm src/UI/SimPlaylistPanels.mm src/UI/SimPlaylistController+Find.mm
// TEST_DEPS: src/UI/SimPlaylistController+HeaderSort.mm src/UI/SimPlaylistController+Links.mm src/UI/SimPlaylistController+Status.mm
// TEST_DEPS: src/UI/SimPlaylistController+Styles.mm src/UI/SimPlaylistController+TagEdit.mm
// TEST_DEPS: src/UI/SimPlaylistColumnsController.mm src/UI/SimPlaylistContextMenu.mm src/UI/SimPlaylistHostCommands.mm src/UI/SimPlaylistFindBar.mm
// TEST_DEPS: src/UI/SimPlaylistHeaderBar.mm src/UI/SimPlaylistPanelSide.mm
// TEST_DEPS: src/UI/SimPlaylistRoleBand.mm src/UI/SimPlaylistRowProvider.mm src/UI/SimPlaylistStatusPill.mm
// TEST_DEPS: src/UI/SimPlaylistStatusPopover.mm src/UI/SimPlaylistStyleMenu.mm src/UI/SimPlaylistTrackMenu.mm
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm src/UI/AlbumArtPlaceholder.mm
// TEST_DEPS: src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm src/Core/DecorationStore.mm
// TEST_DEPS: src/Core/GroupLists.mm src/Core/SimPlaylistNotifications.mm src/Core/ColumnMigration.mm
// TEST_DEPS: src/Core/ColumnDefinition.mm src/Core/ColumnDefinitionStore.mm src/Core/GroupPreset.mm src/Core/GroupPresetStore.mm
// TEST_DEPS: src/Core/PlaylistCommands.mm src/Integration/HostServices.mm src/Integration/SimPlaylistSettingsLoader.mm
// TEST_DEPS: src/Integration/DragSourceBuilder.mm src/Integration/GroupDetectionService.mm src/Integration/LayoutCache.mm
// TEST_DEPS: src/Integration/PlayRouterService.mm src/Integration/PlaylistCallbacks.mm ../../core/simplaylist/fb2k/OpenPanels.cpp src/Integration/PlaylistFindIndex.mm
// TEST_DEPS: src/Integration/PlaylistKindsService.mm src/Integration/PanelPartsService.mm src/Integration/SdkPlaylistHost.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/BrowsingVerbs.cpp ../../core/simplaylist/fb2k/ColumnProviders.cpp ../../core/simplaylist/fb2k/ColumnTexts.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/ConfigAnchorStore.cpp ../../core/simplaylist/fb2k/ConfigStore.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/FindIndex.cpp ../../core/simplaylist/fb2k/LayoutDetection.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelCallbacks.cpp ../../core/simplaylist/fb2k/PanelSelection.cpp ../../core/simplaylist/fb2k/PanelTrackMenu.cpp ../../core/simplaylist/fb2k/RowDecorators.cpp ../../core/simplaylist/fb2k/TrackLinks.cpp ../../core/simplaylist/fb2k/ProfileLayouts.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/RowSources.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkKindsHost.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TagRead.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/TagWriter.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/LocalCorpus.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_DEPS: ../../shared/mac/MacCalendar.mm ../../shared/mac/MacPrompts.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
//

#import "PanelFixture.h"
#include "../src/Integration/HostServices.h"
#include "../src/Integration/LayoutCache.h"
#include "../src/Core/BackgroundBuildClock.h"
#include "../src/Integration/PanelPartsService.h"
#import "../src/Core/ColumnDefinitionStore.h"
#include "../src/Integration/PlaylistKindsService.h"

using namespace panel_fixture;

static void testParts() {
    addPlaylist("A", 3);
    const std::shared_ptr<const jl::simplaylist::PanelParts> parts = simplaylist::panelParts();
    CHECK(parts && parts == simplaylist::panelParts(), "made once");
    const jl::Services &s = parts->services;
    CHECK(s.clock && s.calendar && s.files && s.text && s.prompts && s.log, "the services");
    CHECK(s.executor.get() == &simplaylist::hostExecutor() && s.settings.get() == &simplaylist::hostSettings(), "the component's own");
    CHECK(parts->closing == &simplaylist::hostQuitGate(), "the gate that quitting closes");
    CHECK(parts->columns == &simplaylist::columnStore(), "the stored columns that the panels here read");
    CHECK(parts->notices == &simplaylistNotices() && parts->browsing == &simplaylist::browsingVerbs() &&
              parts->kinds == &simplaylist::playlistKindsReader() && parts->layouts == &simplaylist::profileLayouts() &&
              parts->callbacks == &simplaylist::panelCallbacks() && parts->covers == &simplaylist::coverSource(), "the ones in use");
    CHECK(parts->copiesDrop == jl::ModAlt && parts->keys.backspaceRemoves, "the Mac's keys");
    const auto host = parts->host();
    CHECK(host && parts->host() != host, "a host for each panel");
    CHECK(host->activePlaylist().has_value(), "which works");
    CHECK(parts->activity == &simplaylist::backgroundBuildActivity() && parts->buildClock() > 0, "what the builder waits for");
    CHECK(parts->grouping().header == simplaylist::activeGroupingPatterns().header && !parts->grouping().header.empty(), "the chosen preset's");
    CHECK(parts->findText != nullptr && !parts->component.empty(), "Find's text, and whose tracks are dragged");
    CHECK(!parts->mayWrite("/nowhere/a.flac") && parts->mayWrite("/dev/null"), "whether a file can be written");
}

int main(int argc, char **argv) {
    begin();
    return runCases(argc, argv, {{"parts", testParts}});
}
