//
//  SimPlaylistPanelTests.mm
//  foo_simplaylist_mac
//
//  A whole panel over the test's own foobar2000 (PanelFixture.h): which style a playlist brings, where the styles leave the
//  view, what the host's selection follows, what a role panel says and makes, its menus, the tag field, Find, the links, and
//  its end.
//
// TEST_LIBS: panel
//

#import "PanelFixture.h"
#include "../src/Integration/HostServices.h"
#include "../src/Integration/PlaylistKindsService.h"
#import "../src/UI/SimPlaylistMenuSearch.h"
#import "../src/UI/SimPlaylistPanelWindow.h"
#import "../src/UI/SimPlaylistTagField.h"
#include "simplaylist/fb2k/RowDecorators.h"
#include "simplaylist/fb2k/TrackLinks.h"

using namespace panel_fixture;
using simplaylist::PlaylistRef;
using jl::simplaylist::PanelRole;

static void settingsChanged() {
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}
static void showStyle(int64_t style) {
    storeNumber("display_style", style);
    settingsChanged();
}
// The callbacks are there, so what the host tells reaches the panels.
static void callbacksOn() {
    SimPlaylistCallbackManager::instance().initCallbacks();
    settle(0.05);
}

static void testSettings() {
    addPlaylist("A", 300);
    Panel p;
    p.draw();
    settle(0.05);
    g_redraws.clear();
    g_sizes.clear();
    settingsChanged();
    settle(0.05);
    CHECK(g_redraws.empty() && g_sizes.empty(), "a change of nothing draws nothing");
    storeNumber("column_header_size", 2);
    settingsChanged();
    CHECK(!g_redraws.empty(), "a taller header does");
}

static void testAdopt() {
    addPlaylist("A", 60);
    addPlaylist("B", 60);
    const std::string linked = PlaylistRef::fromGuid(state().playlists[1].guid).toString();
    state().config["jl.playlist.kinds"] = linked + " linked:traktor\n";
    simplaylist::startPlaylistKinds();
    settle(0.05);
    storeNumber("linked_display_style", 1);
    callbacksOn();
    Panel p;
    Panel own(@{@"jl_style": @"grid"});
    CHECK_EQ(p.at().settings().displayStyle, 0, "List, as playlists are");
    CHECK_EQ(own.at().settings().displayStyle, 2, "the layout's own style");
    int64_t styleOfRows = -1;
    double headerAtRows = -1;
    p.on().around.landed = [&] {
        styleOfRows = p.at().settings().displayStyle;
        headerAtRows = p.header().hidden ? 0 : NSHeight(p.header().frame);
    };
    activate(1);
    p.settled();
    CHECK(styleOfRows == 1 && headerAtRows == 0, "a linked playlist's style is there as its rows are");
    CHECK_EQ(p.at().settings().displayStyle, 1, "Rows");
    CHECK(p.header().hidden, "with no header");
    CHECK_EQ(own.at().settings().displayStyle, 2, "a panel whose layout has a style keeps it");
    styleOfRows = -1;
    activate(0);
    p.settled();
    CHECK(styleOfRows == 0 && headerAtRows > 0, "and goes with it");
    CHECK_EQ(p.at().settings().displayStyle, 0, "List");
    p.on().around.landed = nullptr;
}

static void testPin() {
    addPlaylist("A", 300);
    Panel p;
    p.scrollTo(2010);
    showStyle(1);
    const double rows = p.top();
    showStyle(2);
    showStyle(0);
    CHECK_DOUBLE_EQ(p.top(), 2010, "round the styles and back at the same place");
    showStyle(1);
    CHECK_DOUBLE_EQ(p.top(), rows, "and in Rows too");
    p.scrollTo(rows + 500);
    showStyle(0);
    CHECK(fabs(p.top() - 2010) > 100, "a scroll in between counts");

    p.scrollTo(2010);
    showStyle(1);
    storeNumber("show_first_subgroup_header", simplaylist::loadSettings().showFirstSubgroup ? 0 : 1);
    settingsChanged();
    p.settled();
    showStyle(0);
    CHECK_DOUBLE_EQ(p.top(), 1998, "and so does another grouping");
}

static void holderLines(const char *what, Lines want, int line) {
    Lines got;
    for (std::string &one : std::exchange(state().log, {})) if (one.starts_with("holder")) got.push_back(std::move(one));
    g_log = got;
    expectLines(want, what, __FILE__, line);
}
#define EXPECT_HOLDERS(what, ...) holderLines(what, Lines __VA_ARGS__, __LINE__)
static NSString *guidOf(size_t playlist) {
    return @(("guid:{" + PlaylistRef::fromGuid(state().playlists[playlist].guid).toString() + "}").c_str());
}

static void newTrack() {
    fake_host::services<play_callback_static>.at(0)->on_playback_new_track(state().playlists[0].items[0]);
    settle(0.02);
}

static void testHolder() {
    addPlaylist("A", 6);
    addPlaylist("B", 6);
    callbacksOn();
    state().log.clear();
    Panel a;
    EXPECT_HOLDERS("a panel on the active playlist tracks", {"holder 1 tracks"});
    newTrack();
    EXPECT_HOLDERS("a new track", {"holder 1 tracks again"});
    [a.window makeFirstResponder:a.view()];
    EXPECT_HOLDERS("its focus", {});
    Panel b(@{@"jl_bind": guidOf(1)});
    EXPECT_HOLDERS("a panel of its own playlist takes none", {});
    [b.window makeFirstResponder:b.view()];
    EXPECT_HOLDERS("until it has the focus: its own tracks, and the other lets go",
                   {"holder 2 sets nothing", "holder 1 goes"});
    state().playlists[1].selected[2] = true;
    fake_host::tell<playlist_callback>(playlist_callback::flag_on_items_selection_change, [](playlist_callback &c) {
        c.on_items_selection_change(1, pfc::bit_array_true(), pfc::bit_array_true());
    });
    settle(0.02);
    EXPECT_HOLDERS("its selection", {"holder 2 sets /music/B/2"});
    newTrack();
    EXPECT_HOLDERS("a new track", {"holder 2 sets /music/B/2"});
    [a.window makeFirstResponder:nil];
    [a.window makeFirstResponder:a.view()];
    EXPECT_HOLDERS("the other's focus takes it back anew", {"holder 4 tracks", "holder 3 goes"});
}

// --- Role panels ---

static SimPlaylistPanelPart *bandOf(const Panel &p) { return p.part(jl::simplaylist::PanelPart::Band); }
static std::string said(const Panel &p) {
    SimPlaylistPanelPart *band = bandOf(p);
    return p.at().bandText() + (band.button.hidden ? "" : std::string(" [") + band.button.title.UTF8String + "]");
}
// As the host tells of a playlist made or removed, which the fake one doesn't.
static void playlistsChanged() {
    fake_host::tell<playlist_callback>(playlist_callback::flag_on_playlists_reorder, [](playlist_callback &c) {
        std::vector<t_size> same(state().playlists.size());
        for (size_t i = 0; i < same.size(); i++) same[i] = i;
        c.on_playlists_reorder(same.data(), same.size());
    });
    settle(0.05);
}
static void browsingOn() {
    state().numbers["jl.browsing.enabled"] = 1;
    simplaylist::startPlayRouter();
    settle(0.05);
    CHECK(simplaylist::browsingOn(), "Browsing is on");
}
static size_t indexNamed(const std::string &name) {
    for (size_t i = 0; i < state().playlists.size(); i++) if (state().playlists[i].name == name) return i;
    return SIZE_MAX;
}

static void testRole() {
    addPlaylist("A", 6);
    Panel early(@{@"jl_bind": @"role:browser"});
    CHECK_STR(said(early), "", "before Browsing is applied");
    callbacksOn();
    CHECK_STR(said(early), "Browsing is off [Turn On…]", "Browsing off");
    CHECK_EQ(indexNamed("Browser"), SIZE_MAX, "none made");
    CHECK(simplaylist::storeBrowsingMode(1), "turned on");
    settle(0.05);
    const size_t browser = indexNamed("Browser");
    CHECK(browser != SIZE_MAX, "the Browser is made");
    CHECK_STR(said(early), "Browser", "the Browser");
    CHECK(simplaylist::showTracksAt(0, {1, 2}), "a Show");
    settle(0.05);
    playlistsChanged();
    early.at().refreshBand();
    CHECK_STR(said(early), "Browser · A [Save as Playlist]", "with its list");
    [bandOf(early).button performClick:nil];
    CHECK_STR(said(early), "Saved as A", "saved");
    CHECK(indexNamed("A") == 0 && state().playlists.size() == 3, "a playlist of its own");
    CHECK(waitFor([&] { return said(early).find("Saved") == std::string::npos; }), "for a moment");

    state().playlists.erase(state().playlists.begin() + (long)browser);
    playlistsChanged();
    CHECK_STR(said(early), "Browser was removed [Create]", "removed");
    Panel late(@{@"jl_bind": @"role:browser"});
    settle(0.05);
    CHECK_EQ(indexNamed("Browser"), SIZE_MAX, "another panel doesn't make it again");
    [bandOf(early).button performClick:nil];
    CHECK(indexNamed("Browser") != SIZE_MAX, "Create does");
    CHECK_STR(said(early), "Browser", "there again");

    @autoreleasepool {
        SimPlaylistPanelController *loading = [[SimPlaylistPanelController alloc] initWithParameters:@{@"jl_bind": @"role:nowplaying"}];
        CHECK(loading.view && indexNamed("Now Playing") == SIZE_MAX, "Now Playing isn't made while a panel loads");
        CHECK_STR(jl::simplaylist::PanelAccess(*loading.input).bandText(), "", "it says so");
    }
    Panel ensuring(@{@"jl_bind": @"role:nowplaying"});
    settle(0.05);
    CHECK_STR(said(ensuring), "Now Playing", "a turn later it is there or not");

    Panel plain;
    Panel lost(@{@"jl_bind": @"guid:{11111111-2222-3333-4444-555555555555}"});
    CHECK_STR(said(lost), "Playlist not found", "a playlist that is gone");
    Panel own(@{@"jl_bind": guidOf(0)});
    CHECK_STR(said(own), "A", "a playlist by its name");
}

// --- Menus ---

static void listMenu(NSMenu *menu, const std::string &indent, Lines &out) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isSeparatorItem) {
            out.push_back(indent + "-");
            continue;
        }
        std::string line = indent + (item.title.UTF8String ?: "");
        if (item.state == NSControlStateValueOn) line += " (on)";
        if (!item.enabled) line += " (off)";
        if (item.keyEquivalent.length) line += " <key>";
        out.push_back(line);
        if (item.submenu && item.submenu.itemArray.count < 12) listMenu(item.submenu, indent + "  ", out);
    }
}
static Lines linesOf(NSMenu *menu) {
    Lines out;
    listMenu(menu, "", out);
    return out;
}
static NSMenuItem *itemNamed(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title]) return item;
        if (NSMenuItem *found = item.submenu ? itemNamed(item.submenu, title) : nil) return found;
    }
    return nil;
}
static void choose(NSMenuItem *item) {
    if (item) [NSApp sendAction:item.action to:item.target from:item];
}
// A right click on the first of these, all of them selected, and a choice in the menu it brings.
static void chooseFor(const Panel &p, NSRange tracks, NSArray<NSString *> *way) {
    p.trackMenu(tracks, [&](NSMenu *menu) {
        NSMenuItem *item = nil;
        for (NSString *title in way) menu = (item = itemNamed(menu, title)).submenu;
        CHECK(item && item.enabled, way.lastObject.UTF8String);
        choose(item);
    });
}

static void testMenus() {
    addPlaylist("A", 6);
    Panel p;
    state().log.clear();
    g_log.clear();
    p.trackMenu(NSMakeRange(1, 2), [](NSMenu *) { note("open"); });
    EXPECT("the menu", {"open"});
    g_log = linesOf(g_menu);
    EXPECT("the track menu",
           {"Reload Info", "Remove", "-", "Sort Selection", "  Sort by disc and track number", "  Sort by...",
            "  Randomize", "  Reverse", "  Sort by album", "  Sort by artist", "  Sort by file path", "  Sort by title",
            "  Sort by track number", "Display Style", "Add Note", "  Above This Track...", "  Over This Track...", "  Above This Album...",
            "  At End of Playlist...", "-", "-", "Focus Playing Now (off)"});
    EXPECT_HOST("made for the selection", {"track menu for /music/A/1 /music/A/2"});
    state().playingPlaylist = 0;
    state().playingItem = 4;
    p.trackMenu(NSMakeRange(1, 1), [](NSMenu *menu) {
        g_onCall = [](const std::string &call) {
            if (call == "get_playing_item_location") state().log.push_back(call);
        };
        CHECK(itemNamed(menu, @"Focus Playing Now").enabled, "one plays");
        choose(itemNamed(menu, @"Focus Playing Now"));
    });
    g_onCall = nullptr;
    settle(0.02);
    EXPECT_HOST("focus, then selection", {"track menu for /music/A/1 /music/A/2", "get_playing_item_location", "focus 4", "select 000010"});
    p.click(p.view(), *p.track(1));
    state().log.clear();
    chooseFor(p, NSMakeRange(1, 1), @[@"Remove"]);
    EXPECT_HOST("Remove", {"track menu for /music/A/1", "select 010000", "undo point", "remove 1", "focus 1", "select 01000"});

    const auto open = [&](NSPoint at) {
        g_menu = nil;
        [p.view() rightMouseDown:p.mouse(NSEventTypeRightMouseDown, at)];
        return g_menu;
    };
    open(*p.track(1));
    g_log.clear();
    for (NSMenuItem *item in itemNamed(g_menu, @"Display Style").submenu.itemArray) {
        g_log.push_back(item.separatorItem ? "-" : std::string(item.title.UTF8String) + (item.state == NSControlStateValueOn ? " (on)" : "") + (item.enabled ? "" : " (off)"));
    }
    EXPECT("the style menu",
           {"List (Classic SimPlaylist) (off)", "Above tracks (on)", "Album art aligned", "Inline (no header row)",
            "Under album art", "-", "Rows (Experimental) (off)", "With Group Headers", "Without Group Headers", "-",
            "Grid (Prototype) (off)", "Small Tiles", "Medium Tiles", "Large Tiles", "-", "Album Colors (Experimental)"});
    p.at().deselectAll();
    CHECK(open(NSMakePoint(5, 5)) == nil, "no menu for no tracks in List");
    showStyle(2);
    CHECK(open(NSMakePoint(5, 5)) != nil, "the style menu where there is no header");
}

@interface FakeSearch : NSView <SimPlaylistSearchFieldOwner>
@property (nonatomic) std::string label;
@property (nonatomic) BOOL back;
@end
@implementation FakeSearch
- (NSView *)searchFieldOwnerView { return self; }
- (void)focusField {}
- (BOOL)canGoBackFromBrowser { return self.back; }
- (void)navigateTo:(const BrowserLinks::Navigation &)go {
    note(self.label + " goes to " + go.target.label + " key " + go.target.key + " from " + go.location + (go.fromBrowserPanel ? " in the Browser" : "") +
         (go.provider.empty() ? "" : " of " + go.provider));
}
@end

// What "Sort by..." is answered with, and what it showed.
static NSString *g_typed;
static std::string g_prompt;
static NSModalResponse answerPrompt(NSAlert *alert, SEL) {
    NSTextField *field = (NSTextField *)alert.accessoryView;
    g_prompt = std::string(alert.messageText.UTF8String) + " | " + alert.informativeText.UTF8String + " |";
    for (NSButton *button in alert.buttons) g_prompt += std::string(" ") + button.title.UTF8String;
    g_prompt += std::string(" | ") + field.stringValue.UTF8String;
    if (!g_typed) return NSAlertSecondButtonReturn;
    field.stringValue = g_typed;
    return NSAlertFirstButtonReturn;
}

static void testMenuSort() {
    method_setImplementation(class_getInstanceMethod([NSAlert class], @selector(runModal)), (IMP)answerPrompt);
    addPlaylist("A", 4);
    Panel p;
    state().log.clear();
    const auto sort = [&](NSUInteger tracks, NSString *title) {
        if (tracks == 1) p.click(p.view(), *p.track(1));
        chooseFor(p, NSMakeRange(1, tracks), @[tracks > 1 ? @"Sort Selection" : @"Sort", title]);
        std::erase_if(state().log, [](const std::string &line) { return line.starts_with("track menu for") || line.starts_with("select ") || line.starts_with("focus "); });
    };
    sort(1, @"Sort by album");
    EXPECT_HOST("a pattern",
           {"undo point", "sort %album%"});
    sort(2, @"Sort by disc and track number");
    EXPECT_HOST("of the selection",
           {"undo point", "sort $num(%discnumber%,3)$num(%tracknumber%,4) selection"});
    sort(1, @"Randomize");
    EXPECT_HOST("shuffled",
           {"undo point", "sort (random)"});
    sort(1, @"Reverse");
    EXPECT_HOST("reversed",
           {"undo point", "reorder 3 2 1 0"});
    g_typed = nil;
    sort(1, @"Sort by...");
    EXPECT_HOST("the prompt cancelled", {});
    g_log = {g_prompt};
    EXPECT("what it asks",
           {"Sort by | Title formatting pattern, for example %album artist% - %date% - %album% | Sort Cancel | %artist%"});
    g_typed = @" \n\u00a0";
    sort(1, @"Sort by...");
    EXPECT_HOST("answered with nothing", {});
    g_typed = @" %codec%\u00a0\n";
    sort(2, @"Sort by...");
    EXPECT_HOST("answered",
           {"undo point", "sort %codec% selection"});
    g_typed = nil;
    sort(1, @"Sort by...");
    CHECK(g_prompt.ends_with(" | %codec%"), "it is there the next time");
}

// A provider of the test's own, asked for its commands alone.
struct MenuDecorator final : jl_row_decorator_provider {
    std::vector<jl_context_action> offers;
    void offer(const char *title, uint32_t id, bool enabled) {
        jl_context_action action;
        action.title = title;
        action.action_id = id;
        action.enabled = enabled;
        offers.push_back(action);
    }
    void decorate(metadb_handle_list_cref, pfc::list_t<jl_row_decoration> &) override {}
    bool decorate_group(const jl_group_key &, metadb_handle_list_cref, jl_group_decoration &) override { return false; }
    void context_actions(metadb_handle_list_cref tracks, pfc::list_t<jl_context_action> &out) override {
        note("commands for" + fake_host::pathsOf(tracks));
        for (const jl_context_action &one : offers) out.add_item(one);
    }
    void execute_context_action(uint32_t id, metadb_handle_list_cref tracks) override {
        note("command " + std::to_string(id) + " on" + fake_host::pathsOf(tracks));
    }
    void register_invalidate_callback(jl_decoration_invalidate_callback *) override {}
    void unregister_invalidate_callback(jl_decoration_invalidate_callback *) override {}
};
static void testMenuDecorators() {
    const auto provider = std::make_shared<MenuDecorator>();
    fake_host::services<jl_row_decorator_provider> = {provider};
    fake_host::trackMenu = {{"Properties", 7, 0, {}}};
    addPlaylist("A", 4);
    Panel p;
    const auto lastOf = [](NSMenu *menu, size_t count) {
        Lines lines = linesOf(menu);
        lines.erase(lines.begin(), lines.end() - std::min<ptrdiff_t>((ptrdiff_t)lines.size(), (ptrdiff_t)count));
        return lines;
    };
    g_log.clear();
    NSMenu *menu = p.trackMenu(NSMakeRange(1, 2));
    EXPECT("asked with the menu's tracks", {"commands for /music/A/1 /music/A/2"});
    g_log = lastOf(menu, 5);
    EXPECT("none offers any: no separator of theirs", {"  At End of Playlist...", "-", "Properties", "-", "Focus Playing Now (off)"});
    provider->offer("Correct", 4000000000u, true);
    provider->offer("Skip", 6, false);
    menu = p.trackMenu(NSMakeRange(1, 2));
    g_log = lastOf(menu, 8);
    EXPECT("after the host's commands and a separator",
           {"  At End of Playlist...", "-", "Properties", "-", "Correct", "Skip (off)", "-", "Focus Playing Now (off)"});
    chooseFor(p, NSMakeRange(1, 2), @[@"Correct"]);
    g_log.erase(g_log.begin());   // asked for its commands
    EXPECT("run by its provider on the menu's tracks", {"command 4000000000 on /music/A/1 /music/A/2"});
    state().log.clear();
    chooseFor(p, NSMakeRange(1, 2), @[@"Properties"]);
    state().log.erase(state().log.begin());
    EXPECT_HOST("the host's stay the host's", {"track menu command 7"});
}

static void testMenuActions() {
    addPlaylist("A", 4);
    Panel p;
    state().log.clear();
    chooseFor(p, NSMakeRange(1, 2), @[@"Reload Info"]);
    EXPECT_HOST("the menu's tracks are read again",
           {"track menu for /music/A/1 /music/A/2", "reload info of /music/A/1 /music/A/2"});
    NSMenu *menu = p.trackMenu(NSMakeRange(0, 1));
    CHECK(itemNamed(menu, @"Reloading: 0 / 2") && !itemNamed(menu, @"Reloading: 0 / 2").enabled, "said while it goes on");
    fake_host::reloads.at(0)->on_completion(0);
    CHECK(itemNamed(p.trackMenu(NSMakeRange(0, 1)), @"Reloading: 0 / 2") != nil, "to the end of this turn");
    settle(0.05);
    CHECK(!itemNamed(p.trackMenu(NSMakeRange(0, 1)), @"Reloading: 0 / 2"), "then not");

    browsingOn();
    CHECK(simplaylist::ensureRole(PanelRole::Browser, simplaylist::RoleEnsure::UserAsked).has_value(), "a Browser");
    Panel browser(@{@"jl_bind": @"role:browser"});
    settle(0.05);
    FakeSearch *search = [[FakeSearch alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    [p.window.contentView addSubview:search];
    simplaylist::registerSearchFieldOwner(search);
    fake_host::tags["/music/A/1"] = {{"date", {"2001-05-06"}}, {"bpm", {"128.0"}}, {"genre", {"House", "Dub", "house"}}};
    jl::simplaylist::search::TrackSource source;
    source.provider = "{P}";
    source.name = "Tide";
    source.has = {SourceRelations::Relation::Album, SourceRelations::Relation::Radio};
    g_source = source;
    menu = p.trackMenu(NSMakeRange(1, 1));
    g_log = linesOf(menu);
    g_log.resize(std::min<size_t>(g_log.size(), 14));
    EXPECT("where it goes",
           {"Go to Album \"A 0\"", "Go to Album \"A 0\" on Tide", "Go to Artist \"A\"", "Go to", "  Year 2001",
            "  128 BPM", "  -", "  Genre \"House\"", "  Genre \"Dub\"", "Tide Track Radio", "-",
            "Show in Browser <key>", "-", "Reload Info"});
    for (NSString *title in @[@"Go to Album \"A 0\"", @"Go to Album \"A 0\" on Tide", @"Go to Artist \"A\"", @"Tide Track Radio"]) chooseFor(p, NSMakeRange(1, 1), @[title]);
    for (NSMenuItem *item in itemNamed(menu, @"Go to").submenu.itemArray) if (!item.separatorItem) chooseFor(p, NSMakeRange(1, 1), @[@"Go to", item.title]);
    EXPECT("each goes there",
           {" goes to A 0 key A|A 0 from /music/A/1", " goes to A 0 key  from /music/A/1 of {P}",
            " goes to A key A from /music/A/1", " goes to Radio: A track 1 key  from /music/A/1 of {P}",
            " goes to 2001 key 2001 from /music/A/1", " goes to 128 BPM key 128 from /music/A/1",
            " goes to House key house from /music/A/1", " goes to Dub key dub from /music/A/1"});
    g_source->state = SearchSession::SourceState::SignedOut;
    menu = p.trackMenu(NSMakeRange(1, 2));
    g_log = linesOf(menu);
    g_log.resize(std::min<size_t>(g_log.size(), 14));
    EXPECT("a source signed out, for two",
           {"Go to Album \"A 0\"", "Go to Artist \"A\"", "Go to", "  Year 2001", "  128 BPM", "  -",
            "  Genre \"House\"", "  Genre \"Dub\"", "-", "Show in Browser <key>", "-", "Reload Info", "Remove", "-"});
    CHECK(!itemNamed(p.trackMenu(NSMakeRange(1, 1)), @"Tide Track Radio").enabled, "its radio is off for one");
    p.click(p.view(), *p.track(1));
    settle(0.05);
    state().log.clear();
    chooseFor(p, NSMakeRange(1, 1), @[@"Show in Browser"]);
    settle(0.05);
    EXPECT_HOST("the selection shown in the Browser",
           {"track menu for /music/A/1", "undo point", "clear 1", "insert 1 at 0"});
    fake_host::trackMenu = {{"Properties", 7, 0, {}}, {"", 0, 0, {}}, {"More", 0, 0, {{"Deeper", 8, 0, {}}}}};
    menu = p.trackMenu(NSMakeRange(3, 1));
    g_log = linesOf(menu);
    g_log.erase(g_log.begin(), g_log.end() - std::min<ptrdiff_t>((ptrdiff_t)g_log.size(), 8));
    EXPECT("the host's own commands",
           {"  At End of Playlist...", "-", "Properties", "-", "More", "  Deeper", "-", "Focus Playing Now (off)"});
    state().log.clear();
    chooseFor(p, NSMakeRange(3, 1), @[@"Properties"]);
    state().log.erase(state().log.begin());
    EXPECT_HOST("which are the host's to run",
           {"track menu command 7"});
}

// --- The tag field ---

static SimPlaylistTagField *fieldOf(const Panel &p) { return p.on().tagField(); }
// The track number of track 1, whose file is there to write to: a second click on it.
static SimPlaylistTagField *openField(const Panel &p) {
    NSPoint at = NSZeroPoint;
    for (const auto &row : p.plan().rows) {
        if (row.index != 1 || row.heading) continue;
        for (const auto &one : row.texts) {
            const auto &shown = p.at().shownColumns();
            if (one.place >= 0 && (size_t)one.place < shown.size() && shown[one.place]->id() == "builtin.tracknumber") {
                at = [p.view() convertPoint:NSMakePoint(NSMidX(jl::cg(one.line)), NSMidY(jl::cg(one.line))) toView:nil];
            }
        }
    }
    [p.window makeFirstResponder:p.view()];
    p.at().selection().deselectAll();
    settle(NSEvent.doubleClickInterval + 0.1);
    p.click(p.view(), at);
    p.click(p.view(), at);
    CHECK(waitFor([&] { return fieldOf(p) != nil; }), "the field opens");
    return fieldOf(p);
}
static void typeIn(SimPlaylistTagField *field, NSString *typed) { field.currentEditor.string = typed; }
static BOOL command(const Panel &p, SimPlaylistTagField *field, SEL what) {
    return [(id<NSTextFieldDelegate>)field.delegate control:field textView:(NSTextView *)field.currentEditor doCommandBySelector:what];
}
static Lines writes() {
    Lines out;
    for (std::string &one : std::exchange(state().log, {})) if (one.starts_with("write tags")) out.push_back(one.substr(0, 13));
    return out;
}
#define EXPECT_WRITES(what, ...) (g_log = writes(), EXPECT(what, __VA_ARGS__))

static void testTagField() {
    addPlaylist("A", 6);
    const std::string path = state().profile + "/one";
    fclose(fopen(path.c_str() + strlen("file://"), "w"));
    fake_host::Track track = state().playlists[0].items[1]->track;
    track.path = path;
    track.texts["%tracknumber%"] = "3";
    fake_host::tags[path] = {{"tracknumber", {"3"}}};
    state().playlists[0].items[1] = std::make_shared<metadb_handle>(track);
    g_keyWindow = true;
    Panel p;
    p.draw();

    SimPlaylistTagField *field = openField(p);
    CHECK(field && field.hasFocus && [field.stringValue isEqualToString:@"3"], "the field holds the tag and has the focus");
    if (!field) return;
    typeIn(field, @"4");
    CHECK(command(p, field, @selector(cancelOperation:)), "Escape");
    CHECK(fieldOf(p) == nil && p.window.firstResponder == p.view(), "closes to the list");
    settle(0.05);
    EXPECT_WRITES("and saves nothing", {});

    field = openField(p);
    typeIn(field, @"4");
    CHECK(command(p, field, @selector(insertNewline:)), "Return");
    CHECK(fieldOf(p) == nil && p.window.firstResponder == p.view(), "closes to the list");
    settle(0.05);
    EXPECT_WRITES("and saves", {"write tags of"});

    field = openField(p);
    CHECK(command(p, field, @selector(insertNewline:)), "Return with nothing changed");
    settle(0.05);
    EXPECT_WRITES("writes nothing", {});

    field = openField(p);
    typeIn(field, @"4/12");
    g_beeps = 0;
    CHECK(command(p, field, @selector(insertNewline:)), "Return on what can't be saved");
    CHECK(g_beeps == 1 && fieldOf(p) == field && field.hasFocus, "beeps, and the field stays");
    EXPECT_WRITES("unsaved", {});
    CHECK(command(p, field, @selector(insertTab:)) && fieldOf(p) == field, "Tab does nothing");
    typeIn(field, @"5");
    [p.window makeFirstResponder:p.view()];
    EXPECT_WRITES("the focus gone: not in that turn", {});
    settle(0.05);
    CHECK(fieldOf(p) == nil, "the field closes");
    EXPECT_WRITES("and saves", {"write tags of"});

    field = openField(p);
    typeIn(field, @"6");
    p.at().closeTagEdit();
    settle(0.05);
    CHECK(fieldOf(p) == nil, "closed from outside, as at quit");
    EXPECT_WRITES("saves nothing", {});
}

// --- Find ---

static void testFind() {
    addPlaylist("A", 60);
    for (const auto &item : state().playlists[0].items) fake_host::tags[item->get_path()] = {{"title", {item->track.texts.at("%title%")}}};
    Panel p;
    p.input->run(jl::simplaylist::PanelCommand::Find);
    SimPlaylistFindBar *bar = p.on().findBar();
    CHECK(bar && bar.hasFocus, "the bar, with the focus");
    bar.text = @"track 4";
    bar.onTextChanged(@"track 4");
    CHECK(waitFor([&] { return (bool)bar.canStep; }), "found");
    CHECK_STR(std::string(bar.status.UTF8String), "1 of 15", "its place");
    bar.onStep(NO);
    CHECK_STR(std::string(bar.status.UTF8String), "2 of 15", "the next");
    bar.onStep(YES);
    bar.onStep(YES);
    CHECK_STR(std::string(bar.status.UTF8String), "15 of 15", "back round the start");
    const size_t selected = p.at().selection().selected().count();
    bar.onDone();
    CHECK(p.on().findBar() == nil && p.window.firstResponder == p.view(), "Done closes");
    CHECK_EQ(p.at().selection().selected().count(), selected, "and selects nothing");
    p.input->run(jl::simplaylist::PanelCommand::Find);
    bar = p.on().findBar();
    CHECK_STR(std::string(bar.text.UTF8String), "track 4", "the words stay");
    CHECK(waitFor([&] { return (bool)bar.canStep; }), "found again");
    state().log.clear();
    bar.onEscape();
    CHECK(p.on().findBar() == nil && p.window.firstResponder == p.view(), "Escape closes");
    settle(0.05);
    EXPECT_HOST("and selects the one it is on",
                {"focus 4", "select 000010000000000000000000000000000000000000000000000000000000"});
    g_beeps = 0;
    CHECK(!p.input->can(jl::simplaylist::PanelCommand::FindNext) && g_beeps == 0, "no step with no bar");
    p.input->run(jl::simplaylist::PanelCommand::Find);
    bar = p.on().findBar();
    bar.onTextChanged(@"nothing like it");
    bar.onStep(NO);
    CHECK_EQ(g_beeps, 1, "a step with none beeps");
}

// --- Links ---

static void testLinks() {
    addPlaylist("A", 6);
    Panel p;
    g_beeps = 0;
    const auto toArtist = [&] { p.at().goTo({.kind = BrowserLinks::LinkKind::Artist, .index = 1}); };
    toArtist();
    CHECK_EQ(g_beeps, 1, "no search: a beep");
    browsingOn();
    CHECK(simplaylist::ensureRole(PanelRole::Browser, simplaylist::RoleEnsure::UserAsked).has_value(), "a Browser");
    Panel browser(@{@"jl_bind": @"role:browser"});
    settle(0.05);
    CHECK(!p.at().linksLive(), "no links with no search");
    FakeSearch *here = [[FakeSearch alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)], *there = [[FakeSearch alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    here.label = "here";
    there.label = "there";
    [browser.window.contentView addSubview:there];
    simplaylist::registerSearchFieldOwner(there);
    CHECK(p.at().linksLive(), "links with one");
    g_log.clear();
    toArtist();
    EXPECT("any search in a window", {"there goes to A key A from /music/A/1"});
    [p.window.contentView addSubview:here];
    simplaylist::registerSearchFieldOwner(here);
    toArtist();
    EXPECT("the one in its window first", {"here goes to A key A from /music/A/1"});
    there.back = YES;
    toArtist();
    EXPECT("which another's Show doesn't change", {"here goes to A key A from /music/A/1"});
    p.at().goTo({.kind = BrowserLinks::LinkKind::Artist, .index = 77});
    EXPECT("no track: nothing goes", {});
    jl::simplaylist::search::TrackSource source;
    source.provider = "{P}";
    source.name = "Tide";
    source.has = {SourceRelations::Relation::Album, SourceRelations::Relation::Artist, SourceRelations::Relation::Radio};
    g_source = source;
    toArtist();
    EXPECT("a source that has it is asked, with the library's key", {"here goes to A key A from /music/A/1 of {P}"});
    g_source->state = SearchSession::SourceState::SignedOut;
    toArtist();
    EXPECT("not one that isn't ready", {"here goes to A key A from /music/A/1"});
}

// --- An open, an edit and the knob ---

static void testOrder() {
    addPlaylist("A", 60);
    addPlaylist("B", 9);
    callbacksOn();
    Panel p, b(@{@"jl_bind": guidOf(1)});
    [p.window makeFirstResponder:p.view()];
    state().playlists[1].selected[4] = true;
    state().playlists[1].focus = 4;
    state().playingPlaylist = 1;
    state().playingItem = 5;
    activate(1);
    p.settled();
    const auto has = [](const Panel &panel, const char *what, int64_t focus, int64_t playing) {
        CHECK_EQ(panel.at().selection().focus, focus, what);
        CHECK_EQ(panel.at().playing(), playing, what);
        CHECK_EQ(panel.at().echo(), -1, what);
        CHECK(panel.at().selection().selected().contains(4), what);
    };
    has(p, "what the host has", 4, 5);
    // The last two tracks go.
    fake_host::Playlist &list = state().playlists[1];
    list.items.resize(7);
    list.selected.resize(7);
    pfc::bit_array_bittable gone(9);
    gone.set(7, true);
    gone.set(8, true);
    fake_host::tell<playlist_callback>(playlist_callback::flag_on_items_removed, [&](playlist_callback &c) { c.on_items_removed(1, gone, 9, 7); });
    fake_host::tell<playlist_callback_single>(playlist_callback_single::flag_on_items_removed,
                                              [&](playlist_callback_single &c) { c.on_items_removed(gone, 9, 7); });
    settle(0.05);
    p.settled();
    CHECK_EQ(p.at().rows().itemCount, 7, "an edit");
    has(p, "keeps the selection, the focus and the playing track", 4, 5);
    CHECK_EQ(b.at().rows().itemCount, 7, "in a panel of that playlist too");
    has(b, "with the same", 4, 5);
    state().playingItem = 6;
    newTrack();
    has(p, "a new track", 4, 6);
    list.selected[2] = true;
    SimPlaylistCallbackManager::instance().onSelectionChanged();
    settle(0.02);
    CHECK(p.at().selection().selected().contains(2) && b.at().selection().selected().contains(2), "a selection");
    activate(SIZE_MAX);
    p.settled();
    CHECK(p.at().rows().itemCount == 0 && p.plan().rows.empty(), "none");
    CHECK_EQ(b.at().rows().itemCount, 7, "which is nothing to the other");
}

static void liveScroll(const Panel &p, NSNotificationName name) {
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:p.scroll()];
}
static void testKnob() {
    for (int i = 0; i < 6; i++) addPlaylist("P" + std::to_string(i), 3000);
    callbacksOn();
    Panel p;
    const auto detected = [&] { return p.at().rows().detectedPartOf({0, 1000}).end - p.at().rows().detectedPartOf({0, 1000}).begin; };
    const auto open = [&](size_t playlist) { activate(playlist); };
    CHECK_EQ(detected(), 1000, "all groups");
    liveScroll(p, NSScrollViewWillStartLiveScrollNotification);
    open(1);
    CHECK(waitFor([&] { return detected() == 1000; }), "a gesture holds nothing back");
    g_buttons = 1;
    open(2);
    CHECK(waitFor([&] { return detected() < 1000; }), "a window first");
    settle(0.4);
    CHECK(detected() < 1000 && !simplaylist::openPanels().forBuilder().idle, "the rest waits while the knob is held");
    liveScroll(p, NSScrollViewDidEndLiveScrollNotification);
    CHECK_EQ(detected(), 1000, "and is taken as it's let go");
    open(3);
    CHECK(waitFor([&] { return detected() == 1000; }), "a button alone holds nothing back");
    liveScroll(p, NSScrollViewWillStartLiveScrollNotification);
    open(4);
    settle(0.3);
    CHECK(detected() < 1000, "held again");
    g_buttons = 0;
    CHECK(detected() < 1000, "not at once");
    CHECK(waitFor([&] { return detected() == 1000; }), "an end that isn't told is found");
    g_buttons = 1;
    open(5);
    CHECK(waitFor([&] { return detected() == 1000; }), "and that scroll is over");
}

// --- The end ---

static void testEnd() {
    addPlaylist("A", 60);
    callbacksOn();
    Panel p;
    auto gone = std::make_unique<Panel>();
    p.scrollTo(400);
    g_log.clear();
    state().log.clear();
    @autoreleasepool { gone.reset(); }
    settle(0.05);
    g_log.clear();
    CHECK_EQ(simplaylist::openPanels().all().size(), 1, "a closed panel is told nothing more");
    SimPlaylistCallbackManager::instance().shutdownCallbacks();
    EXPECT("the quit", {"search: stop", "welcome: stop", "status: stop", "art: stop", "background builder: stop"});
    CHECK(simplaylist::hostIsShuttingDown(), "the gate is closed");
    const std::map<std::string, std::string> kept = state().config;
    SimPlaylistCallbackManager::instance().shutdownCallbacks();
    EXPECT("a second one", {"search: stop", "welcome: stop", "status: stop", "art: stop", "background builder: stop"});
    CHECK(kept == state().config, "writes nothing new");
    settingsChanged();
    p.draw();
    settle(0.05);
    CHECK(true, "and a panel that outlives it does no harm");
}

int main(int argc, char **argv) {
    begin();
    return runCases(argc, argv,
                    {{"settings", testSettings},
                     {"adopt", testAdopt},
                     {"pin", testPin},
                     {"holder", testHolder},
                     {"role", testRole},
                     {"menus", testMenus},
                     {"menu sort", testMenuSort},
                     {"menu actions", testMenuActions},
                     {"menu decorators", testMenuDecorators},
                     {"tag field", testTagField},
                     {"find", testFind},
                     {"links", testLinks},
                     {"order", testOrder},
                     {"knob", testKnob},
                     {"end", testEnd}});
}
