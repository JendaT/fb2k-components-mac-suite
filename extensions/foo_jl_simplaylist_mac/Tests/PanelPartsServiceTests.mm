//
//  PanelPartsServiceTests.mm
//  foo_simplaylist_mac
//
//  The parts the Mac hands to core's panel controller (src/Integration/PanelPartsService.h): every one is there, and is the
//  one the panels here use. Over Tests/FakeSdkHost, with a whole panel's own surroundings.
//
// TEST_LIBS: panel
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
