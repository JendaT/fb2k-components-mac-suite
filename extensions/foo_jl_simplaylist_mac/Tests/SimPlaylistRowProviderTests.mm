//
//  SimPlaylistRowProviderTests.mm
//  foo_simplaylist_mac
//
//  What a panel asks the art cache for, and when its rows are drawn for what comes back, with a whole panel over the test's
//  own foobar2000 (PanelFixture.h) and an art cache that only writes down what it's asked.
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
// TEST_DEPS: src/Integration/PlaylistKindsService.mm src/Integration/SdkPlaylistHost.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/BrowsingVerbs.cpp ../../core/simplaylist/fb2k/ColumnProviders.cpp ../../core/simplaylist/fb2k/ColumnTexts.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/ConfigAnchorStore.cpp ../../core/simplaylist/fb2k/ConfigStore.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/FindIndex.cpp ../../core/simplaylist/fb2k/LayoutDetection.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/PanelCallbacks.cpp ../../core/simplaylist/fb2k/PanelSelection.cpp ../../core/simplaylist/fb2k/PanelTrackMenu.cpp ../../core/simplaylist/fb2k/RowDecorators.cpp ../../core/simplaylist/fb2k/TrackLinks.cpp ../../core/simplaylist/fb2k/ProfileLayouts.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/RowSources.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkKindsHost.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TagRead.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/TagWriter.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/LocalCorpus.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_FRAMEWORKS: AppKit QuartzCore
//

#import "PanelFixture.h"

using namespace panel_fixture;

static void scrollTo(const Panel &p, double y) {
    NSClipView *clip = p.scroll().contentView;
    [clip scrollToPoint:NSMakePoint(0, y)];
    [p.scroll() reflectScrolledClipView:clip];
}
static NSImage *image() { return [[NSImage alloc] initWithSize:NSMakeSize(4, 4)]; }
static NSImage *coverAt(const Panel &p, NSInteger track) {
    return [p.view().dataSource playlistView:p.view() albumArtForGroupAtIndex:track];
}
static void artCame(NSString *cover) {
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistArtChangedNotification
                                                        object:nil
                                                      userInfo:cover ? @{SimPlaylistArtChangedKey: cover} : nil];
}

static void testPlan() {
    addPlaylist("A", 60);
    addPlaylist("B", 6);
    Panel p;
    CHECK_EQ(g_log.size(), 1, "the plan is made once the rows are at their place");
    p.draw();
    EXPECT("what is in view, then what is below", {"art 1: o:/music/A/0#0#128 o:/music/A/3#0#128 o:/music/A/6#0#128 then"
                                                   " o:/music/A/9#0#128 o:/music/A/12#0#128 o:/music/A/15#0#128"});
    p.draw();
    EXPECT("the same view asks once", {});
    scrollTo(p, 1200);
    p.draw();
    EXPECT("scrolled: what is below, then above, the nearest first",
           {"art 1: o:/music/A/27#0#128 o:/music/A/30#0#128 o:/music/A/33#0#128 o:/music/A/36#0#128 then o:/music/A/39#0#128 o:/music/A/42#0#128 o:/music/A/45#0#128 o:/music/A/24#0#128 o:/music/A/21#0#128 o:/music/A/18#0#128"});
    g_art.images["o:/music/A/0#0#128"] = image();
    g_art.none = {"o:/music/A/3#0"};
    scrollTo(p, 0);
    p.draw();
    EXPECT("not what is there or known to have none",
           {"art 1: o:/music/A/6#0#128 then o:/music/A/9#0#128 o:/music/A/12#0#128 o:/music/A/15#0#128"});
    g_art.outOfDate = {"o:/music/A/0#0#128"};
    p.draw();
    EXPECT("the plan holds", {});
    g_art.generation++;
    p.draw();
    EXPECT("until the cache says it knows more",
           {"art 1: o:/music/A/0#0#128 o:/music/A/6#0#128 then o:/music/A/9#0#128 o:/music/A/12#0#128 o:/music/A/15#0#128"});

    state().active = 1;
    [p.controller handlePlaylistSwitched];
    p.settled();
    p.draw();
    // The next one is asked for anew at each new layout: when its rows are in, and when its groups are.
    CHECK(!g_log.empty() && g_log.front() == "art 1:", "a playlist that goes takes its plan along");
    CHECK(!g_log.empty() && g_log.back() == "art 1: o:/music/B/0#0#128 o:/music/B/3#0#128", "and the next has its own");
}

static void testRemote() {
    addPlaylist("A", 9);
    const auto moved = [](size_t at, const char *path) {
        fake_host::Track track = state().playlists[0].items[at]->track;
        track.path = path;
        state().playlists[0].items[at] = std::make_shared<metadb_handle>(track);
    };
    moved(0, "https://host/a");
    moved(3, "/music/\xff");
    Panel p;
    p.draw();
    EXPECT("nothing for a stream or a path that isn't UTF-8",
           {"art 1: o:/music/A/6#0#128"});
    CHECK(coverAt(p, 0) == nil && coverAt(p, 3) == nil, "and no picture");
}

static void testAnswers() {
    addPlaylist("A", 9);
    Panel p;
    p.draw();
    g_log.clear();
    CHECK(coverAt(p, 0) == [AlbumArtCache placeholderImage], "the placeholder while it is on its way");
    NSImage *other = image(), *own = image();
    g_art.standIns["o:/music/A/0#0"] = other;
    CHECK(coverAt(p, 0) == other, "another size meanwhile");
    g_art.images["o:/music/A/0#0#128"] = own;
    CHECK(coverAt(p, 0) == own, "its own once it's there");
    g_art.outOfDate = {"o:/music/A/0#0#128"};
    CHECK(coverAt(p, 0) == own, "also while a newer one is on its way");
    g_art.none = {"o:/music/A/3#0"};
    CHECK(coverAt(p, 3) == nil, "none where there is none");
    g_art.standIns["o:/music/A/3#0"] = other;
    CHECK(coverAt(p, 3) == other, "what it has at another size while that isn't sure");
    g_art.confirmedNone = {"o:/music/A/3#0"};
    CHECK(coverAt(p, 3) == nil, "not once it is");
    CHECK(coverAt(p, -1) == nil && coverAt(p, 9) == nil, "none for no track");
    settle(0.05);
    EXPECT("all of these were asked for before", {});

    g_art.wanted.clear();
    (void)coverAt(p, 6);
    (void)coverAt(p, 0);
    settle(0.05);
    EXPECT("one that has lapsed since makes one new plan, a turn later",
           {"art 1: o:/music/A/0#0#128 o:/music/A/6#0#128"});
    state().active = SIZE_MAX;
    CHECK(coverAt(p, 6) == nil, "nothing while the playlist on screen isn't the panel's any more");
}

static void testRedraw() {
    addPlaylist("A", 60);
    std::optional<Panel> p;
    p.emplace();
    p->draw();
    g_redraws.clear();
    artCame(@"o:/music/A/0#0");
    artCame(@"o:/music/A/3#0");
    const size_t marked = g_redraws.size();
    CHECK_EQ(marked, 2, "each marks what is drawn past the view");
    CHECK(waitFor([&] { return g_redraws.size() > marked; }), "then one redraw for both");
    settle(0.05);
    CHECK_EQ(g_redraws.size(), marked + 1, "only one");
    CHECK(NSEqualRects(g_redraws.back().area, p->view().artColumnRectInView), "of the covers in view");
    g_redraws.clear();
    artCame(@"o:/music/A/30#0");
    settle(0.05);
    CHECK_EQ(g_redraws.size(), 1, "one that isn't in view only marks");
    artCame(nil);
    settle(0.05);
    CHECK_EQ(g_redraws.size(), 3, "no name is any of them");

    artCame(@"o:/music/A/0#0");
    g_log.clear();
    g_redraws.clear();
    @autoreleasepool {
        p.reset();
    }
    settle(0.05);
    EXPECT("a panel that goes gives its place up", {"art 1 gone"});
    g_redraws.clear();
    artCame(nil);
    settle(0.05);
    CHECK(g_redraws.empty(), "and draws nothing after");
}

static void testSizeHold() {
    addPlaylist("A", 9);
    Panel p;
    p.draw();
    g_log.clear();
    g_redraws.clear();
    storeNumber("album_art_size", 100);
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    g_redraws.clear();
    p.draw();
    EXPECT("a new size asks for nothing, and takes the old plan back", {"art 1:"});
    p.draw();
    (void)coverAt(p, 0);
    settle(0.03);
    EXPECT("still nothing", {});
    CHECK(g_redraws.empty(), "and no redraw");
    CHECK(waitFor([] { return !g_redraws.empty(); }), "until it has stood for a moment");
    CHECK(g_redraws.back().whole, "a redraw of all");
    p.draw();
    EXPECT("which plans at that size",
           {"art 1: o:/music/A/0#0#200 o:/music/A/3#0#200 o:/music/A/6#0#200"});
}

static void testDecorations() {
    g_decorators = true;
    addPlaylist("A", 60);
    Panel p;
    CHECK(p.view().decorationsEnabled && p.view().decorationGutterWidth == 16 && p.header().decorationGutterWidth == 16, "a gutter for them");
    g_log.clear();
    p.draw();
    EXPECT("the rows in view",
           {"decorate group 0 A 0 0+3",
            "decorate group 1 A 1 3+3",
            "decorate group 2 A 2 6+3",
            "decorate group 3 A 3 9+3",
            "decorate group 4 A 4 12+3",
            "decorate group 5 A 5 15+3",
            "decorate group 6 A 6 18+3",
            "decorate group 7 A 7 21+3",
            "decorate group 8 A 8 24+3",
            "decorate tracks 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 of 0"});
    p.draw();
    EXPECT("once", {});
    scrollTo(p, 60);
    p.draw();
    EXPECT("then those that came into view",
           {"art 1: o:/music/A/0#0#128 o:/music/A/3#0#128 o:/music/A/6#0#128 o:/music/A/9#0#128 then o:/music/A/12#0#128 o:/music/A/15#0#128 o:/music/A/18#0#128",
            "decorate tracks 24 25 26 of 0"});
    g_redraws.clear();
    g_decorationsChanged();
    CHECK(g_redraws.size() == 1 && g_redraws[0].whole, "a provider's change draws all");
    p.draw();
    EXPECT("and asks for all in view again",
           {"decorate group 0 A 0 0+3",
            "decorate group 1 A 1 3+3",
            "decorate group 2 A 2 6+3",
            "decorate group 3 A 3 9+3",
            "decorate group 4 A 4 12+3",
            "decorate group 5 A 5 15+3",
            "decorate group 6 A 6 18+3",
            "decorate group 7 A 7 21+3",
            "decorate group 8 A 8 24+3",
            "decorate tracks 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 of 0"});
}

static bool g_fail = false;
static void testValues() {
    addPlaylist("A", 9);
    Panel p;
    g_onCall = [](const std::string &call) { if (g_fail && call == "playlist_item_format_title") throw std::runtime_error("broken"); };
    const auto values = [&](NSInteger i) { return [p.view().dataSource playlistView:p.view() columnValuesForIndex:i]; };
    CHECK(values(1).count == p.columns().columns.count, "a value for each column");
    CHECK(values(9) == nil, "none past the end");
    g_fail = true;
    CHECK(values(1) != nil && values(1).count == 0, "an empty answer for a row that throws, for the view to keep");
    CHECK(said("[SimPlaylist] Column formatting failed: broken") == 2, "said each time");
    NSArray *rows = [p.view().dataSource playlistView:p.view() rowsTextForIndex:1];
    CHECK(rows != nil && rows.count == 0 && said("[SimPlaylist] Rows text formatting failed: broken") == 1, "Rows' too");
    state().active = SIZE_MAX;
    CHECK(values(1) == nil, "nothing with no active playlist");
}

int main(int argc, char **argv) {
    begin();
    return runCases(argc, argv,
                    {{"plan", testPlan},
                     {"remote", testRemote},
                     {"answers", testAnswers},
                     {"redraw", testRedraw},
                     {"size hold", testSizeHold},
                     {"decorations", testDecorations},
                     {"values", testValues}});
}
