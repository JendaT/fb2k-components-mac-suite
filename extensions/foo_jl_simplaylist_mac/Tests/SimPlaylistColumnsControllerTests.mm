//
//  SimPlaylistColumnsControllerTests.mm
//  foo_simplaylist_mac
//
//  A panel's columns with the real header bar and view, against a foobar2000 of the test's own (Tests/FakeSdkHost): what
//  each gesture and menu item leaves shown, when that is saved and the other panels are told, which stored layouts are kept
//  from being overwritten, the group column's width, a preview's hold, the texts of a row, and the queue's positions.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/UI/SimPlaylistColumnsController.mm src/UI/SimPlaylistHeaderBar.mm
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm src/UI/AlbumArtPlaceholder.mm
// TEST_DEPS: src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm src/Core/DecorationStore.mm
// TEST_DEPS: src/Core/GroupLists.mm src/Core/SimPlaylistNotifications.mm src/Core/ColumnMigration.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/ColumnTexts.cpp
// TEST_DEPS: src/Core/ColumnDefinition.mm src/Core/ColumnDefinitionStore.mm src/Integration/HostServices.mm
// TEST_DEPS: src/Integration/SimPlaylistSettingsLoader.mm src/Core/GroupPreset.mm src/Core/GroupPresetStore.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/ColumnProviders.cpp ../../core/simplaylist/fb2k/ConfigStore.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp
// TEST_FRAMEWORKS: AppKit QuartzCore
//

#import "../src/UI/SimPlaylistColumnsController.h"
#import "../src/Core/SimPlaylistNotifications.h"
#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/PlayRouterService.h"
#import "ViewFixtures.h"

#import "HostFakes.h"

#include "simplaylist/Columns.h"

#import <objc/runtime.h>

using namespace host_fakes;
using fake_host::state;

namespace {

using Lines = std::vector<std::string>;
Lines g_log;
Lines g_sorts;            // what the controller asked its host to sort
std::map<std::string, std::string> g_texts;     // the config as the log last knew it
std::map<std::string, int64_t> g_numbers;
NSMenu *g_menu = nil;     // the last one popped up
simplaylist::PlaylistRole g_role = simplaylist::PlaylistRole::None;
int g_roleAsked = 0;

const std::string kPrefix = "foo_simplaylist_mac.";

std::string textOf(const jl::simplaylist::columns::Columns &columns) {
    std::string out;
    for (const auto &column : columns) {
        char width[32];
        std::snprintf(width, sizeof width, "%g", column->width);
        out += (out.empty() ? "" : ", ") + column->name + " " + width + (column->stretch ? "*" : "");
    }
    return out.empty() ? "none" : out;
}
std::string textOf(NSArray<ColumnDefinition *> *columns) {
    std::string out;
    for (ColumnDefinition *column in columns) {
        char width[32];
        std::snprintf(width, sizeof width, "%g", column.width);
        out += (out.empty() ? "" : ", ") + std::string(column.name.UTF8String) + " " + width + (column.autoResize ? "*" : "");
    }
    return out.empty() ? "none" : out;
}
std::string stored(const char *key) {
    const auto found = state().config.find(kPrefix + key);
    if (found == state().config.end()) return "nothing";
    const auto parsed = jl::simplaylist::columns::parse(found->second);
    return parsed.columns ? textOf(*parsed.columns) : "damaged";
}

// What was written since the last line: before the line that follows it.
void noteWrites() {
    for (const auto &[key, value] : state().config) {
        const auto had = g_texts.find(key);
        if (had == g_texts.end() || had->second != value) g_log.push_back("write " + key.substr(kPrefix.size()) + ": " + stored(key.c_str() + kPrefix.size()));
    }
    for (const auto &[key, value] : state().numbers) {
        const auto had = g_numbers.find(key);
        if (had == g_numbers.end() || had->second != value) g_log.push_back("write " + key.substr(kPrefix.size()) + ": " + std::to_string(value));
    }
    g_texts = state().config;
    g_numbers = state().numbers;
}
void note(const std::string &line) {
    noteWrites();
    g_log.push_back(line);
}
void expect(const Lines &want, const char *what, const char *file, int line) {
    noteWrites();
    const Lines got = std::exchange(g_log, {});
    g_checks++;
    if (got == want) return;
    FAIL_AT(file, line, "%s", what);
    for (const std::string &one : got) printf("    got  %s\n", one.c_str());
    for (const std::string &one : want) printf("    want %s\n", one.c_str());
}
#define EXPECT(what, ...) expect(Lines __VA_ARGS__, what, __FILE__, __LINE__)

const char *const kThree =
    R"({"schema":2,"columns":[{"id":"builtin.title","name":"Title","pattern":"%title%","width":200,"alignment":"left"},)"
    R"({"id":"builtin.artist","name":"Artist","pattern":"%artist%","width":150,"alignment":"left","auto_resize":true},)"
    R"({"id":"builtin.duration","name":"Duration","pattern":"%length%","width":60,"alignment":"right"}]})";

// As up to 2.0.1: a load gives it today's pattern.
const char *const kOldKey = R"({"schema":2,"columns":[{"id":"builtin.key","name":"Key","pattern":"%INITIALKEY%","width":50,"alignment":"left"}]})";

void store(const char *key, const std::string &value) {
    state().config[kPrefix + key] = value;
    g_texts = state().config;
}
void storeNumber(const char *key, int64_t value) {
    state().numbers[kPrefix + key] = value;
    g_numbers = state().numbers;
}

void addPlaylist(size_t tracks) {
    fake_host::Playlist list;
    list.guid = GUID{(uint32_t)state().playlists.size() + 1, 7, 7, {1, 2, 3, 4, 5, 6, 7, 8}};
    for (size_t i = 0; i < tracks; i++) {
        const std::string n = std::to_string(i);
        list.items.push_back(std::make_shared<metadb_handle>(fake_host::Track{
            "track" + n, 0, 1, {{"%title%", "T" + n}, {"%artist%", "A" + n}, {"[%artist%]", "A" + n}, {"%length%", "3:0" + n}}}));
    }
    list.selected.assign(tracks, false);
    state().playlists.push_back(std::move(list));
}

}  // namespace

namespace simplaylist {
PlaylistRole playlistRoleOfIndex(size_t) { return g_roleAsked++, g_role; }
}  // namespace simplaylist

@interface ColumnsHost : NSObject <SimPlaylistColumnsHost>
@property (nonatomic) NSInteger playlist;
@property (nonatomic) BOOL noStyleItem;
@end
@implementation ColumnsHost
- (void)columnsControllerDidChangeColumns:(SimPlaylistColumnsController *)controller {
    note("host: columns changed to " + textOf(controller.columns));
}
- (NSInteger)columnsControllerCurrentPlaylist:(SimPlaylistColumnsController *)controller { return _playlist; }
- (NSMenuItem *)columnsControllerDisplayStyleItem:(SimPlaylistColumnsController *)controller {
    return _noStyleItem ? nil : [[NSMenuItem alloc] initWithTitle:@"Display Style" action:nil keyEquivalent:@""];
}
- (std::vector<simplaylist::HeaderSortItem>)columnsController:(SimPlaylistColumnsController *)controller
                                           sortStateForColumn:(ColumnDefinition *)column {
    simplaylist::SortMark mark;
    mark.columnId = "builtin.title";
    mark.madeUndoPoint = true;
    return simplaylist::headerSortItems(column.name.UTF8String, column.identifier.UTF8String, true,
                                        simplaylist::ColumnSortState::Enabled, mark);
}
- (void)columnsController:(SimPlaylistColumnsController *)controller sortByColumn:(ColumnDefinition *)column direction:(NSNumber *)descending {
    g_sorts.push_back(std::string(column.name.UTF8String) + (descending ? descending.boolValue ? " down" : " up" : " next"));
}
- (void)columnsControllerUndoSort:(SimPlaylistColumnsController *)controller { g_sorts.push_back("undo"); }
@end

// Counts what the view is asked to redraw as a whole.
@interface ReloadCountingView : CountingPlaylistView
@property (nonatomic) NSInteger reloads;
@property (nonatomic) NSInteger queueChanges;
@property (nonatomic) NSInteger rowsColumnsSet;
@end
@implementation ReloadCountingView
- (void)reloadData {
    _reloads++;
    [super reloadData];
}
- (void)queuePositionsChanged {
    _queueChanges++;
    [super queuePositionsChanged];
}
- (void)setRowsColumns:(NSArray<ColumnDefinition *> *)columns {
    _rowsColumnsSet++;
    [super setRowsColumns:columns];
}
@end

namespace {

struct Panel {
    ColumnsHost *host = [[ColumnsHost alloc] init];
    SimPlaylistColumnsController *controller = nil;
    SimPlaylistHeaderBar *bar = nil;
    ReloadCountingView *view = nil;
    NSScrollView *scroll = nil;
    id observer = nil;

    explicit Panel(CGFloat width = 600, BOOL forced = NO, bool refit = true) {
        controller = [[SimPlaylistColumnsController alloc] initWithHost:host forceFill:forced];
        const fixtures::HostedView hosted = fixtures::hostedView(NSMakeSize(width, 300), fixtures::settings(), [ReloadCountingView class]);
        view = (ReloadCountingView *)hosted.view;
        scroll = hosted.scrollView;
        hosts.push_back(hosted);
        bar = [[SimPlaylistHeaderBar alloc] initWithFrame:NSMakeRect(0, 0, width, 24)];
        [controller attachHeaderBar:bar view:view scrollView:scroll];
        if (refit) [controller refit];
        __unsafe_unretained SimPlaylistColumnsController *mine = controller;
        observer = [[NSNotificationCenter defaultCenter] addObserverForName:SimPlaylistColumnsChangedNotification
                                                                     object:nil
                                                                      queue:nil
                                                                 usingBlock:^(NSNotification *n) {
            // From core, or by its name.
            NSValue *sender = n.userInfo[@"sender"];
            if (n.object != mine && !(sender && sender.pointerValue == (__bridge void *)mine)) return;
            NSString *set = n.userInfo[SimPlaylistColumnsChangedSetKey];
            note(std::string("told the others: ") + (set ? set.UTF8String : "all"));
        }];
        view.reloads = 0;
    }
    ~Panel() { [[NSNotificationCenter defaultCenter] removeObserver:observer]; }
    NSInteger reloads() const { const NSInteger n = view.reloads; view.reloads = 0; return n; }
    void setWidth(CGFloat width) const { [scroll setFrameSize:NSMakeSize(width, 300)]; }
    std::string columns() const { return textOf(controller.columns); }
    std::string drawn() const {
        CHECK(view.columns == bar.columns, "the header and the view draw one list");
        return textOf(bar.columns);
    }

private:
    std::vector<fixtures::HostedView> hosts;
};

}  // namespace

static void checkText(const std::string &got, const std::string &want, const char *what, const char *file, int line) {
    g_checks++;
    if (got == want) return;
    FAIL_AT(file, line, "%s: got \"%s\", expected \"%s\"", what, got.c_str(), want.c_str());
}
#define CHECK_STR(got, want, what) checkText(got, want, what, __FILE__, __LINE__)
#define SHOWN(panel, want, what) CHECK_STR((panel).columns(), want, what)

static void begin(int64_t groupWidth = 80) {
    startAppKitWithNoWindow();
    store("columns", kThree);
    storeNumber("group_column_width", groupWidth);
}

// --- Loading ---

static void testLoad() {
    begin();
    {
        Panel p;
        EXPECT("a layout that needs no repair is only shown", {"host: columns changed to Title 200, Artist 150*, Duration 60"});
        CHECK_STR(p.columns(), "Title 200, Artist 260*, Duration 60", "the stretch column takes the room left of the group column");
        CHECK_STR(p.drawn(), p.columns(), "drawn as stored");
        CHECK_EQ(p.bar.lockedColumnIndex, -1, "no locked column");
        CHECK_DOUBLE_EQ(p.view.groupColumnWidth, 80.0, "the view's group column as stored");
        CHECK_DOUBLE_EQ(p.bar.groupColumnWidth, 80.0, "and the header's");
    }
    {
        Panel p(600, YES);
        EXPECT("the same for a shell's panel", {"host: columns changed to Title 200, Artist 150*, Duration 60"});
        CHECK_STR(p.columns(), "Title 200, Artist 260*, Duration 60", "fitted");
        CHECK_EQ(p.bar.lockedColumnIndex, 0, "the widest left column as stored is the one that fills, and is locked");
    }
    store("columns", R"({"columns":[{"id":"builtin.title","name":"Title","pattern":"%title%","width":200,"alignment":"left"},{"name":7}]})");
    {
        Panel p;
        SHOWN(p, "Title 200", "the entry that says something");
        EXPECT("the damaged document is copied before it is shown, and stays as it is", {"write columns.corrupt: Title 200", "host: columns changed to Title 200"});
    }
    state().config.clear();
    store("columns", kOldKey);
    {
        Panel p;
        EXPECT("a repair is saved once, after it is shown, and no panel is told", {"host: columns changed to Key 50", "write columns: Key 50"});
    }
    state().config.erase(kPrefix + "columns");
    g_texts = state().config;
    {
        Panel p;
        CHECK(p.controller.columns.count > 3, "the defaults with nothing stored");
        CHECK_STR(stored("columns"), "nothing", "which aren't saved by showing them");
    }
}

static bool g_refuseReads = false, g_refuseWrites = false;

static void testFallback() {
    begin();
    g_onCall = [](const std::string &call) {
        if (g_refuseReads && call == "getConfigString") throw std::runtime_error("no answer");
        if (g_refuseWrites && call == "setConfigString") throw std::runtime_error("refused");
    };
    g_refuseReads = true;
    Panel p;
    g_refuseReads = false;
    g_log.clear();
    const size_t before = saidLines();
    CHECK(p.controller.columns.count > 3, "the defaults, when the stored ones can't be read");
    [p.controller headerBar:p.bar didFinishResizingColumn:0];
    EXPECT("a fallback isn't saved, but the others are told", {"told the others: list"});
    CHECK_EQ(saidLines(), before + 1, "one line");
    CHECK_EQ(said("[SimPlaylist] Column layout not saved (panel column layout): the stored one couldn't be read or kept, and this is a "
                  "fallback"), 1, "the console says why");
    CHECK_STR(stored("columns"), "Title 200, Artist 150*, Duration 60", "what's stored is as it was");

    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification object:nil];
    SHOWN(p, "Title 200, Artist 260*, Duration 60", "the next change that is told reads it");
    g_log.clear();
    [p.controller headerBar:p.bar didFinishResizingColumn:0];
    EXPECT("and it may be saved again", {"write columns: Title 200, Artist 260*, Duration 60", "told the others: list"});

    g_refuseReads = true;
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification object:nil];
    g_refuseReads = false;
    EXPECT("a reload that fails changes nothing", {});
    SHOWN(p, "Title 200, Artist 260*, Duration 60", "the panel keeps its layout");
}

// --- The header's gestures ---

static void testResize() {
    begin();
    Panel p;
    g_log.clear();
    p.view.reloads = 0;
    [p.controller headerBar:p.bar didResizeColumn:1 toWidth:120];
    SHOWN(p, "Title 200, Artist 120, Duration 60", "a drag sets the width and ends the stretch");
    CHECK_EQ(p.reloads(), 1, "drawn at each tick");
    [p.controller headerBar:p.bar didResizeColumn:1 toWidth:130];
    [p.controller headerBar:p.bar didResizeColumn:3 toWidth:10];
    [p.controller headerBar:p.bar didResizeColumn:-1 toWidth:10];
    CHECK_EQ(p.reloads(), 1, "a column that isn't there is no tick");
    EXPECT("nothing saved while it goes on", {});
    [p.controller headerBar:p.bar didFinishResizingColumn:1];
    EXPECT("its end saves, then tells", {"write columns: Title 200, Artist 130, Duration 60", "told the others: list"});

    Panel shell(600, YES);
    g_log.clear();
    CHECK_EQ(shell.bar.lockedColumnIndex, 0, "the widest left column fills");
    CHECK_STR(shell.drawn(), "Title 330, Artist 130, Duration 60", "a copy of it takes the room");
    [shell.controller headerBar:shell.bar didResizeColumn:0 toWidth:50];
    CHECK_STR(shell.columns(), "Title 200, Artist 130, Duration 60", "it takes no drag");
    CHECK_EQ(shell.reloads(), 0, "and draws nothing for one");
    [shell.controller headerBar:shell.bar didResizeColumn:1 toWidth:100];
    CHECK_STR(shell.drawn(), "Title 360, Artist 100, Duration 60", "it takes up what another's drag leaves, at once");
    CHECK_STR(shell.columns(), "Title 200, Artist 100, Duration 60", "in the copy alone");
    [shell.controller headerBar:shell.bar didFinishResizingColumn:1];
    EXPECT("the copy's width isn't saved", {"write columns: Title 200, Artist 100, Duration 60",
                                            "host: columns changed to Title 200, Artist 100, Duration 60", "told the others: list"});
    SHOWN(p, "Title 200, Artist 100, Duration 60", "the other panel has it");
}

static void testReorder() {
    begin();
    store("columns", R"({"schema":2,"columns":[{"id":"builtin.title","name":"Title","pattern":"%title%","width":200,"alignment":"left"},)"
                     R"({"id":"sdk.11111111-2222-3333-4444-555555555555","name":"Plays","pattern":"%plays%","width":40,"alignment":"left"},)"
                     R"({"id":"builtin.artist","name":"Artist","pattern":"%artist%","width":150,"alignment":"left"},)"
                     R"({"id":"builtin.duration","name":"Duration","pattern":"%length%","width":60,"alignment":"right"}]})");
    Panel p;
    SHOWN(p, "Title 200, Artist 150, Duration 60", "a component's column that isn't there now is hidden");
    g_log.clear();
    p.view.reloads = 0;
    [p.controller headerBar:p.bar didReorderColumnFrom:2 to:0];
    SHOWN(p, "Duration 60, Title 200, Artist 150", "moved before the first");
    EXPECT("the host, the save, the others", {"host: columns changed to Duration 60, Title 200, Artist 150",
                                              "write columns: Duration 60, Title 200, Plays 40, Artist 150", "told the others: list"});
    CHECK_EQ(p.reloads(), 1, "drawn once");
    [p.controller headerBar:p.bar didReorderColumnFrom:0 to:3];
    EXPECT("moved to the end", {"host: columns changed to Title 200, Artist 150, Duration 60",
                                "write columns: Title 200, Plays 40, Artist 150, Duration 60", "told the others: list"});
    [p.controller headerBar:p.bar didReorderColumnFrom:0 to:4];
    [p.controller headerBar:p.bar didReorderColumnFrom:3 to:0];
    EXPECT("nothing for places that aren't there", {});
}

static void testSortsAndStretch() {
    begin();
    Panel p;
    [p.controller headerBar:p.bar didClickColumn:1];
    [p.controller headerBar:p.bar didClickColumn:9];
    NSArray<NSMenuItem *> *sorts = [p.controller sortMenuItemsForColumn:0];
    CHECK_EQ(sorts.count, 3, "two sorts and an undo");
    CHECK_EQ([p.controller sortMenuItemsForColumn:3].count, 0, "none past the columns");
    for (NSMenuItem *item in sorts) [NSApp sendAction:item.action to:item.target from:item];
    CHECK((g_sorts == Lines{"Artist next", "Title up", "Title down", "undo"}), "each asks the host for its sort");
    CHECK([sorts[2].keyEquivalent isEqualToString:@"z"] && sorts[2].keyEquivalentModifierMask == NSEventModifierFlagCommand, "Undo Sort shows Cmd+Z");
    CHECK([p.controller sortMenuItemsForColumn:0][0] != sorts[0], "new items each time");
    [p.controller headerBar:p.bar didReorderColumnFrom:0 to:3];
    [NSApp sendAction:sorts[0].action to:sorts[0].target from:sorts[0]];
    CHECK_EQ(g_sorts.size(), 5, "an item stays with its column where that has moved");
    CHECK_STR(g_sorts.back(), "Title up", "by that column");
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification object:nil];
    [NSApp sendAction:sorts[0].action to:sorts[0].target from:sorts[0]];
    CHECK_EQ(g_sorts.size(), 5, "and does nothing once the columns were read again");

    [p.controller setSortIndicatorColumnIdentifier:@"builtin.artist" descending:YES];
    CHECK([p.bar.sortIndicatorIdentifier isEqualToString:@"builtin.artist"] && p.bar.sortIndicatorDescending, "the chevron");
    [p.controller headerBar:p.bar didReorderColumnFrom:2 to:0];
    CHECK([p.bar.sortIndicatorIdentifier isEqualToString:@"builtin.artist"], "stays over a change of the columns");
}

// --- The column menu ---

static std::string described(NSMenu *menu) {
    std::string out;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.separatorItem) {
            out += "---\n";
            continue;
        }
        out += std::string(item.state == NSControlStateValueOn ? "* " : "") + item.title.UTF8String + (item.enabled ? "" : " (off)") +
               (item.keyEquivalent.length ? std::string(" [") + item.keyEquivalent.UTF8String + "]" : "") + "\n";
    }
    return out;
}
static NSMenuItem *itemTitled(NSString *title) {
    for (NSMenuItem *item in g_menu.itemArray) if ([item.title isEqualToString:title]) return item;
    return nil;
}
static void choose(NSString *title) {
    NSMenuItem *item = itemTitled(title);
    CHECK(item != nil && item.enabled, title.UTF8String);
    if (item) [NSApp sendAction:item.action to:item.target from:item];
}

static void testMenu() {
    begin();
    fake_host::columnProviders = {{{"Play Count", "%play_count%", {}, 1, GUID{0x11, 2, 3, {4, 5, 6, 7, 8, 9, 10, 11}}}}};
    store("custom_columns", R"({"schema":2,"columns":[{"id":"custom.AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","name":"Mood","pattern":"%mood%","width":70,"alignment":"left"}]})");
    Panel p;
    g_log.clear();
    [p.controller headerBar:p.bar showColumnMenuForColumn:1 atScreenPoint:NSMakePoint(10, 10)];
    CHECK_STR(described(g_menu),
              "Sort Ascending by “Artist”\nSort Descending by “Artist”\nUndo Sort [z]\n---\n* Stretch “Artist” to Fill\n---\n"
              "#\nItem index\n* Artist\nAlbum\nArtist/album\n* Title\nTitle / track artist\nDate\nGenre\n* Duration\nCodec\nBitrate\n"
              "Sample Rate\nBPM\nKey\nQueue #\nPlaying\nFile name\nFile extension\nFile path\nFile size\n"
              "---\nFrom Components (off)\nPlay Count\n---\nCustom (off)\nMood\n---\nEdit Custom Columns...\n---\nDisplay Style\n",
              "the menu over a column");
    choose(@"Stretch “Artist” to Fill");
    EXPECT("the stretch is saved, with no change of columns", {"write columns: Title 200, Artist 260, Duration 60", "told the others: list"});
    choose(@"Stretch “Artist” to Fill");
    g_log.clear();
    g_texts = state().config;

    [p.controller headerBar:p.bar showColumnMenuForColumn:-1 atScreenPoint:NSMakePoint(10, 10)];
    CHECK(!itemTitled(@"Undo Sort") && !itemTitled(@"Stretch “Artist” to Fill"), "neither block beside the columns");
    choose(@"Play Count");
    EXPECT("a column taken on goes last", {"host: columns changed to Title 200, Artist 160*, Duration 60, Play Count 100",
                                           "write columns: Title 200, Artist 160*, Duration 60, Play Count 100", "told the others: list"});
    choose(@"Artist");
    EXPECT("one taken off, over the columns as they are now", {"host: columns changed to Title 200, Duration 60, Play Count 100",
                                                               "write columns: Title 200, Duration 60, Play Count 100", "told the others: list"});
    choose(@"Edit Custom Columns...");
    CHECK(!state().log.empty() && state().log.back() == "preferences 7B8E1C32-4A6D-5E43-8F2B-6D9A4E7F5C3B", "the page of custom columns");
    p.host.noStyleItem = YES;
    choose(@"Duration");
    choose(@"Play Count");
    [p.controller headerBar:p.bar showColumnMenuForColumn:-1 atScreenPoint:NSMakePoint(10, 10)];
    CHECK(itemTitled(@"Title") && !itemTitled(@"Title").enabled, "the last column can't be taken off");
    CHECK([g_menu.itemArray.lastObject.title isEqualToString:@"Edit Custom Columns..."], "no style item, no separator for it");
    g_log.clear();
    g_texts = state().config;

    NSMenuItem *stale = itemTitled(@"Album");
    stale.tag = 0x1999;
    [NSApp sendAction:stale.action to:stale.target from:stale];
    EXPECT("nothing for an item that isn't there", {});
}

// --- The group column ---

static void testGroupColumn() {
    begin();
    Panel p, other;
    g_log.clear();
    [p.controller headerBar:p.bar didResizeGroupColumnToWidth:100];
    CHECK_DOUBLE_EQ(p.view.groupColumnWidth, 100.0, "a tick shows its width");
    CHECK_DOUBLE_EQ(p.bar.groupColumnWidth, 100.0, "in the header too");
    SHOWN(p, "Title 200, Artist 240*, Duration 60", "and the columns fit what's left");
    storeNumber("group_column_width", 90);
    [p.controller applyStoredGroupColumnWidth];
    CHECK_DOUBLE_EQ(p.view.groupColumnWidth, 100.0, "a stored width doesn't move a drag under way");
    EXPECT("nothing saved yet", {});
    [p.controller headerBar:p.bar didFinishResizingGroupColumn:100];
    EXPECT("its end saves it and tells", {"write group_column_width: 100", "host: columns changed to Title 200, Artist 240*, Duration 60",
                                          "told the others: list"});
    CHECK_DOUBLE_EQ(other.view.groupColumnWidth, 100.0, "the other panel follows");

    [p.controller viewDidChangeGroupColumnWidth:110];
    settle(0.15);
    [p.controller viewDidChangeGroupColumnWidth:120];
    settle(0.15);
    EXPECT("a scroll goes on while its ticks come", {});
    CHECK(waitFor([] { noteWrites(); return !g_log.empty(); }), "and ends when they stop");
    CHECK(!g_log.empty() && g_log[0] == "write group_column_width: 120", "saved as it was left");
    g_log.clear();

    [p.controller viewDidChangeGroupColumnWidth:130];
    [p.controller headerBar:p.bar didResizeGroupColumnToWidth:140];
    settle(0.5);
    EXPECT("a drag has its own end, not the scroll's before it", {});
    [p.controller setGroupColumnHidden:YES];
    EXPECT("hiding ends a gesture first", {"write group_column_width: 140", "host: columns changed to Title 200, Artist 200*, Duration 60",
                                          "told the others: list"});
    CHECK_DOUBLE_EQ(p.view.groupColumnWidth, 0.0, "hidden is 0");
    [p.controller viewDidChangeGroupColumnWidth:50];
    [p.controller headerBar:p.bar didFinishResizingGroupColumn:0];
    settle(0.4);
    EXPECT("which no gesture moves and nothing saves", {});
    [p.controller setGroupColumnHidden:NO];
    CHECK_DOUBLE_EQ(p.view.groupColumnWidth, 140.0, "shown again as stored");

    [p.controller viewDidChangeGroupColumnWidth:150];
    [p.controller setGroupColumnHiddenDeferringPost:YES];
    EXPECT("inside an open it's saved at once", {"write group_column_width: 150"});
    settle(0.05);
    EXPECT("and told a turn later", {"host: columns changed to Title 200, Artist 190*, Duration 60", "told the others: list"});
    [p.controller setGroupColumnHidden:NO];

    [p.controller viewDidChangeGroupColumnWidth:160];
    [p.controller storeGroupColumnGestureForQuit];
    settle(0.4);
    EXPECT("at quit it's saved and nobody is told", {"write group_column_width: 160"});
    [p.controller storeGroupColumnGestureForQuit];
    [p.controller viewDidChangeGroupColumnWidth:170];
    simplaylist::hostShutdownGate().beginShutdown();
    [p.controller headerBar:p.bar didFinishResizingGroupColumn:170];
    settle(0.4);
    EXPECT("an end after the quit saves nothing", {});
}

static void testClosedInAGesture() {
    begin();
    Panel other;
    @autoreleasepool {
        Panel p;
        g_log.clear();
        [p.controller viewDidChangeGroupColumnWidth:130];
    }
    CHECK(waitFor([] { return state().numbers[kPrefix + "group_column_width"] == 130; }), "a scroll's width is stored though its panel closed");
    settle(0.05);
    CHECK_DOUBLE_EQ(other.view.groupColumnWidth, 130.0, "and the other panel follows");
    @autoreleasepool {
        Panel p;
        [p.controller headerBar:p.bar didResizeGroupColumnToWidth:140];
    }
    settle(0.5);
    CHECK_EQ(state().numbers[kPrefix + "group_column_width"], 130, "a drag whose end never came isn't");
}

// --- Fits and a preview's hold ---

static void testFit() {
    begin();
    Panel p;
    p.setWidth(500);
    SHOWN(p, "Title 200, Artist 260*, Duration 60", "a new width alone fits nothing");
    [p.controller refitIfClipWidthChanged];
    SHOWN(p, "Title 200, Artist 160*, Duration 60", "until the panel says so");
    CHECK_EQ(p.reloads(), 1, "drawn");
    [p.controller refitIfClipWidthChanged];
    [p.controller refit];
    CHECK_EQ(p.reloads(), 0, "not again for the same width");

    [p.controller holdColumnWidthsForPreview];
    [p.controller setGroupColumnHidden:YES];
    SHOWN(p, "Title 200, Artist 240*, Duration 60", "a preview hides the group column");
    CHECK(![p.controller restoreColumnWidthsForPreview], "another room keeps its fit");
    [p.controller setGroupColumnHidden:NO];
    [p.controller headerBar:p.bar didResizeColumn:0 toWidth:210];
    CHECK([p.controller restoreColumnWidthsForPreview], "back at the room the widths come back");
    SHOWN(p, "Title 200, Artist 160*, Duration 60", "as they were held");
    [p.controller notePreviewStepLanded];
    [p.controller headerBar:p.bar didResizeColumn:0 toWidth:210];
    [p.controller holdPreviewAgainIfMovedInList:YES];
    [p.controller headerBar:p.bar didResizeColumn:0 toWidth:220];
    CHECK([p.controller restoreColumnWidthsForPreview], "a session holds again what the user moved");
    CHECK(p.controller.columns[0].width == 210, "so that comes back");
    [p.controller releaseColumnWidthsForPreview];
    CHECK(![p.controller restoreColumnWidthsForPreview], "nothing after the release");
}

static void testHorizontalHold() {
    begin();
    Panel p(200);
    NSClipView *clip = p.scroll.contentView;
    [clip scrollToPoint:NSMakePoint(60, 0)];
    [p.controller holdHorizontalOriginForPreview];
    [clip scrollToPoint:NSZeroPoint];
    [p.controller restoreHorizontalOriginForPreview];
    CHECK_DOUBLE_EQ(clip.bounds.origin.x, 60.0, "the horizontal scroll comes back");
    [p.controller releaseColumnWidthsForPreview];
    [clip scrollToPoint:NSZeroPoint];
    [p.controller restoreHorizontalOriginForPreview];
    CHECK_DOUBLE_EQ(clip.bounds.origin.x, 0.0, "not after the release");
}

// --- Another panel, the editor ---

static void testToldOfChanges() {
    begin();
    Panel p;
    g_log.clear();
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center postNotificationName:SimPlaylistColumnsChangedNotification object:p.controller];
    EXPECT("its own post is nothing to it", {"told the others: all"});
    storeNumber("group_column_width", 100);
    [center postNotificationName:SimPlaylistColumnsChangedNotification
                          object:nil
                        userInfo:@{SimPlaylistColumnsChangedSetKey: SimPlaylistColumnsChangedRows}];
    EXPECT("Rows' set alone reloads no layout", {});
    CHECK_DOUBLE_EQ(p.view.groupColumnWidth, 100.0, "but the group column is read each time");
    CHECK(p.view.rowsColumns == nil, "Rows' set isn't read before its first use");

    [p.controller loadRowsColumnsReadOnly:YES];
    CHECK_STR(textOf(p.view.rowsColumns), "Duration 50", "the default set");
    CHECK_EQ(p.view.rowsColumnsSet, 1, "shown once");
    [p.controller loadRowsColumnsReadOnly:YES];
    [p.controller loadRowsColumnsReadOnly:NO];
    [p.controller loadRowsColumnsReadOnly:NO];
    CHECK_EQ(p.view.rowsColumnsSet, 1, "the same set is shown once");
    store("rows_columns", kOldKey);
    [center postNotificationName:SimPlaylistColumnsChangedNotification
                          object:nil
                        userInfo:@{SimPlaylistColumnsChangedSetKey: SimPlaylistColumnsChangedRows}];
    CHECK_STR(textOf(p.view.rowsColumns), "Key 50", "another set is shown");
    EXPECT("and its repair saved, with nobody told", {"write rows_columns: Key 50"});
}

static void testRowsReadOnly() {
    begin();
    store("rows_columns", kOldKey);
    Panel p;
    g_log.clear();
    [p.controller loadRowsColumnsReadOnly:YES];
    CHECK_STR(textOf(p.view.rowsColumns), "Key 50", "a preview shows the set");
    EXPECT("and writes nothing", {});
    [p.controller loadRowsColumnsReadOnly:NO];
    EXPECT("the next load does what it left", {"write rows_columns: Key 50"});
    CHECK_EQ(p.view.rowsColumnsSet, 1, "with the set as it was");
}

// --- A row's texts and the queue ---

static std::string joined(NSArray<NSString *> *texts) {
    return texts ? std::string([texts componentsJoinedByString:@"|"].UTF8String) : "nil";
}
static t_playback_queue_item queued(size_t playlist, size_t item) {
    t_playback_queue_item out;
    out.m_handle = state().playlists[playlist].items[item];
    out.m_playlist = playlist;
    out.m_item = item;
    return out;
}
static t_playback_queue_item queuedByTrack(size_t playlist, size_t item) {
    t_playback_queue_item out = queued(playlist, item);
    out.m_playlist = out.m_item = pfc_infinite;
    return out;
}

static void testTexts() {
    begin();
    addPlaylist(4);
    addPlaylist(4);
    store("columns", R"({"schema":2,"columns":[{"id":"builtin.title","name":"Title","pattern":"%title%","width":200,"alignment":"left"},)"
                     R"({"id":"custom.AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","name":"Q","pattern":"__queue_position__","width":40,"alignment":"left"},)"
                     R"({"id":"builtin.artist","name":"Artist","pattern":"$bad(","width":150,"alignment":"left"}]})");
    store("custom_columns", R"({"schema":2,"columns":[{"id":"custom.AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","name":"Q","pattern":"__queue_position__","width":40,"alignment":"left"}]})");
    int queueReads = 0, compiles = 0;
    g_onCall = [&](const std::string &call) {
        if (call == "queue_get_count") queueReads++;
        if (call == "compile_safe_ex") compiles++;
    };
    Panel p;
    CHECK_EQ(compiles, 2, "each column's script compiled once, none for the queue");
    CHECK_STR(joined([p.controller valuesForIndex:1 inPlaylist:0 queueStyle:0]), "T1||?", "one text for each column");
    CHECK_EQ(queueReads, 1, "the queue is read at the first text");
    state().queue = {queued(0, 2), queued(1, 1), queued(0, 1), queued(0, 2), queuedByTrack(0, 3)};
    CHECK_STR(joined([p.controller valuesForIndex:1 inPlaylist:0 queueStyle:0]), "T1||?", "and kept");
    [p.controller invalidateQueueMap];
    CHECK_EQ(p.view.queueChanges, 1, "the view is told of a change of the queue");
    CHECK_STR(joined([p.controller valuesForIndex:1 inPlaylist:0 queueStyle:0]), "T1|[3]|?", "in brackets");
    CHECK_STR(joined([p.controller valuesForIndex:2 inPlaylist:0 queueStyle:1]), "T2|1|?", "the first of two places, without");
    CHECK_STR(joined([p.controller valuesForIndex:3 inPlaylist:0 queueStyle:1]), "T3||?", "a track queued by itself is no row's");
    CHECK_EQ(g_roleAsked, 1, "which is asked once, as there's such an entry");
    CHECK_EQ(queueReads, 2, "read once for all of them");
    CHECK_STR(joined([p.controller valuesForIndex:4 inPlaylist:0 queueStyle:1]), "nil", "past the end");
    CHECK_STR(joined([p.controller valuesForIndex:-1 inPlaylist:0 queueStyle:1]), "nil", "before the start");

    g_role = simplaylist::PlaylistRole::Browser;
    state().queue = {queuedByTrack(0, 3), queued(0, 1), queuedByTrack(0, 1), queued(0, 0), queuedByTrack(0, 3), queuedByTrack(1, 2)};
    state().playlists[0].items.push_back(state().playlists[0].items[3]);
    state().playlists[0].items.push_back(state().playlists[0].items[1]);
    state().playlists[0].selected.resize(6);
    [p.controller invalidateQueueMap];
    std::string places;
    for (int i = 0; i < 6; i++) places += joined([p.controller valuesForIndex:i inPlaylist:0 queueStyle:0]) + " ";
    CHECK_STR(places, "T0|[4]|? T1|[2]|? T2||? T3|[1]|? T3|[1]|? T1|[3]|? ", "in the Browser it is every row with that track");

    p.host.playlist = -1;
    [p.controller invalidateQueueMap];
    CHECK_STR(joined([p.controller valuesForIndex:1 inPlaylist:0 queueStyle:0]), "T1||?", "no places with no playlist");
}

static void testRowsTexts() {
    begin();
    addPlaylist(2);
    store("rows_columns", R"({"schema":2,"columns":[{"id":"builtin.album","name":"Album","pattern":"%album%","width":90,"alignment":"left"},)"
                          R"({"id":"custom.AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","name":"Q","pattern":"__queue_position__","width":40,"alignment":"left"},)"
                          R"({"id":"custom.AAAAAAAA-BBBB-CCCC-DDDD-FFFFFFFFFFFF","name":"Length","pattern":"%length%","width":40,"alignment":"left"}]})");
    int compiles = 0;
    g_onCall = [&](const std::string &call) { compiles += call == "compile_safe_ex"; };
    state().queue = {queued(0, 1)};
    Panel p;
    compiles = 0;
    [p.controller loadRowsColumnsReadOnly:NO];
    CHECK_EQ(compiles, 0, "nothing compiled before a row is asked for");
    CHECK_STR(joined([p.controller rowsTextForIndex:1 inPlaylist:0 queueStyle:0]), "T1|A1||[1]|3:01", "title, artist, then the set");
    CHECK_STR(joined([p.controller rowsTextForIndex:0 inPlaylist:0 queueStyle:0]), "T0|A0|||3:00", "another row");
    CHECK_EQ(compiles, 4, "each script compiled once");
    CHECK_STR(joined([p.controller rowsTextForIndex:2 inPlaylist:0 queueStyle:0]), "nil", "past the end");
}

static BOOL popUp(NSMenu *self, SEL, NSMenuItem *, NSPoint, NSView *) {
    g_menu = self;
    return NO;
}

int main(int argc, char **argv) {
    method_setImplementation(class_getInstanceMethod([NSMenu class], @selector(popUpMenuPositioningItem:atLocation:inView:)), (IMP)popUp);
    return runCases(argc, argv,
                    {{"load", testLoad},
                     {"fallback", testFallback},
                     {"resize", testResize},
                     {"reorder", testReorder},
                     {"sorts", testSortsAndStretch},
                     {"menu", testMenu},
                     {"group column", testGroupColumn},
                     {"closed in a gesture", testClosedInAGesture},
                     {"fit", testFit},
                     {"horizontal hold", testHorizontalHold},
                     {"told of changes", testToldOfChanges},
                     {"rows read only", testRowsReadOnly},
                     {"texts", testTexts},
                     {"rows texts", testRowsTexts}});
}
