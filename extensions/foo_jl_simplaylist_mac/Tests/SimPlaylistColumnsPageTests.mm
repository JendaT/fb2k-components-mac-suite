//
//  SimPlaylistColumnsPageTests.mm
//  foo_simplaylist_mac
//
//  The Columns and Custom Columns pages (UI/SimPlaylistColumnsPage.h, unified-search design S44), each in a borderless
//  window never ordered in, over ColumnMigration's own rules and documents held in memory, so what a click writes is what
//  the product would store.
//  - The lists: what a set shows first, in its order, then the rest in its chooser's; Rows' begins with what its rows always
//    show, checked and disabled. A component's column is offered, and one whose component is away isn't listed and stays.
//  - A check, a drag and a width write that set's document and no other, byte for byte, and post for that set. The last
//    column of List stays, Rows' goes. A drop in place, a width left as it was and a check of what's there write nothing.
//  - Widths: 20 to 400, "Auto" with Duration alone, one stored outside the limits left until it's edited.
//  - A custom column made on the Columns page is in both lists and on the other page; renamed and deleted it follows.
//  - A document that can't be read, or whose save is refused: its table disabled, a line that says so, nothing written.
//  - The stale page: a header edit and a column made on the other page both show, and the page's next change undoes
//    neither, whether or not it had seen them; a column that has gone drops the change.
//  - A field being edited keeps its editor through a post, and its edit lands on its own column.
//    So do two edits in a row of columns stored with no ids. Escape drops the text and reads what waited.
//  - Every edit keeps ids and a later version's fields. The selection follows its column.
//  - Laid out: nothing overlaps, lies outside or is cut, with the hints and with the line; light and dark renders for eyes.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistColumnsPage.mm src/UI/SimPlaylistPrefsPage.mm src/UI/SimPlaylistPrefsCards.mm
// TEST_DEPS: src/UI/SimPlaylistShellPreview.mm
// TEST_DEPS: src/Core/ColumnDefinition.mm Tests/ColumnFitter.mm src/Core/ColumnMigration.mm src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "ColumnsOverCore.h"
#include "Services.h"
#include "common/Codec.h"
#include "common/Text.h"
#include "simplaylist/PrefsText.h"
#include "../src/Core/CoreNames.h"
#import "../src/Core/SimPlaylistNotifications.h"
#import "../src/UI/SimPlaylistColumnsPage.h"
#import "../src/UI/SimPlaylistPrefsPage.h"
#import "TestHarness.h"

#include <algorithm>
#include <map>
#include <set>
#include <string>

using simplaylist_config::ConfigRead;
namespace prefs_text = simplaylist::prefs_text;

// The "?" brings the suite popover's button along (PreferencesCommon.h); the popover needs the
// foobar2000 SDK, so a button of its size stands in.
extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView *container, NSButton *infoButton) {
    NSButton *button = [NSButton buttonWithTitle:@"" target:nil action:nil];
    button.bordered = NO;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [button.widthAnchor constraintEqualToConstant:19], [button.heightAnchor constraintEqualToConstant:19],
        [button.trailingAnchor constraintEqualToAnchor:infoButton.leadingAnchor constant:-6],
        [button.centerYAnchor constraintEqualToAnchor:infoButton.centerYAnchor],
    ]];
}
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

using Slot = ColumnMigrationSlot;
static const Slot Cat = ColumnMigrationSlotCatalogue, List = ColumnMigrationSlotVisible, Rows = ColumnMigrationSlotRows;

// The stored documents, and what happens to a read and a write of each.
struct Documents {
    std::map<Slot, std::string> values;
    std::set<Slot> unreadable, refused;
    int writes = 0;

    ColumnMigrationIO io() {
        ColumnMigrationIO io;
        io.read = [this](Slot slot, std::string &out) {
            out.clear();
            if (unreadable.count(slot)) return ConfigRead::Unreadable;
            const auto found = values.find(slot);
            if (found == values.end() || found->second.empty()) return ConfigRead::Missing;
            out = found->second;
            return ConfigRead::Value;
        };
        io.write = [this](Slot slot, const std::string &value) {
            if (refused.count(slot)) return false;
            writes++;
            values[slot] = value;
            return true;
        };
        io.newUUID = [] { return [NSUUID UUID].UUIDString; };
        return io;
    }
};

static ColumnDefinition *made(NSString *identifier, NSString *name, NSString *pattern, CGFloat width = 100) {
    ColumnDefinition *column = [ColumnDefinition columnWithName:name pattern:pattern width:width alignment:ColumnAlignmentLeft];
    column.identifier = identifier;
    return column;
}

// What the Preferences' store does, over those, but with other defaults for List and without the launch's move to ids.
static ColumnsPageStore storeOver(Documents &documents, NSArray<ColumnDefinition *> *components) {
    return {
        .load = [&documents, components](columns::Set set) {
            return columns::loadLayout(set, documents.io().core(), columns::templates(), coreColumns(components),
                                       set == columns::Set::Rows
                                           ? columns::defaultRowsColumns()
                                           : coreColumns(@[made(@"builtin.title", @"Title", @"%title%", 250),
                                                           made(@"builtin.duration", @"Duration", @"%length%", 50)]),
                                       false);
        },
        .save = [&documents](const columns::Columns &columns, columns::Set set) {
            return columns::saveLayout(columns, set, documents.io().core()) == columns::Outcome::Saved;
        },
        .customColumns = [&documents] { return columns::catalogueForEditing(documents.io().core()); },
        .saveCustomColumns = [&documents](columns::CatalogueEdit &edit) {
            for (const columns::ColumnPtr &column : edit.columns) {
                // As the product's store, before it writes
                if (!jl::text::isValidUtf8(column->name) || !jl::text::isValidUtf8(column->pattern())) return false;
            }
            columns::DocumentState prior{};
            return columns::saveCatalogueEdit(edit, documents.io().core(), prior) == columns::Outcome::Saved;
        },
        .provided = [components] { return coreColumns(components); },
        .newId = [] { return columns::kCustomPrefix + jl::Uuid::random().text(true); },
    };
}

// Counts the posts by who and about which set, as "list", "rows" and "both".
@interface PostLog : NSObject
@property (nonatomic, readonly) NSMutableArray<NSString *> *sets;
@end

@implementation PostLog
- (instancetype)init {
    self = [super init];
    if (self) {
        _sets = [NSMutableArray array];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(posted:)
                                                   name:SimPlaylistColumnsChangedNotification object:nil];
    }
    return self;
}
- (void)posted:(NSNotification *)post {
    [_sets addObject:post.userInfo[SimPlaylistColumnsChangedSetKey] ?: @"both"];
}
- (std::string)text {
    return [_sets componentsJoinedByString:@" "].UTF8String;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end

@interface ColumnsDrag : NSObject <NSDraggingInfo>
@property (nonatomic, strong) id draggingSource;
@end

@implementation ColumnsDrag
@synthesize draggingFormation, animatesToDestination, numberOfValidItemsForDrop;
- (NSWindow *)draggingDestinationWindow { return nil; }
- (NSDragOperation)draggingSourceOperationMask { return NSDragOperationMove; }
- (NSPoint)draggingLocation { return NSZeroPoint; }
- (NSPoint)draggedImageLocation { return NSZeroPoint; }
- (NSImage *)draggedImage { return nil; }
- (NSPasteboard *)draggingPasteboard { return [NSPasteboard pasteboardWithName:@"columns-page-tests"]; }
- (NSInteger)draggingSequenceNumber { return 1; }
- (void)slideDraggedImageTo:(NSPoint)point {}
- (NSSpringLoadingHighlight)springLoadingHighlight { return NSSpringLoadingHighlightNone; }
- (void)resetSpringLoading {}
- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)options
                                  forView:(NSView *)view
                                  classes:(NSArray<Class> *)classes
                            searchOptions:(NSDictionary *)searchOptions
                               usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {}
@end

namespace {

std::string g_outDir;

// What was dispatched to the main queue up to now has run: a page reads again a turn after its own change.
void drainMain() {
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        done = YES;
    });
    while (!done) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true);
}

struct Page {
    std::shared_ptr<jl::Executor> executor = jl::makeExecutor();
    SimPlaylistColumnsPage *page = nil;
    NSWindow *window = nil;

    Page(Documents &documents, bool lists, NSArray<ColumnDefinition *> *components = nil) {
        page = [[SimPlaylistColumnsPage alloc] initWithStore:storeOver(documents, components)
                                                    executor:*executor
                                                  showsLists:lists
                                                    showInfo:^(NSButton *) {}];
        window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 900)
                                             styleMask:NSWindowStyleMaskBorderless
                                               backing:NSBackingStoreBuffered
                                                 defer:YES];
        window.releasedWhenClosed = NO;
        page.view.frame = window.contentView.bounds;
        [window.contentView addSubview:page.view];
        [window.contentView layoutSubtreeIfNeeded];
    }
    ~Page() {
        [page.view removeFromSuperview];
        [window close];
    }
    Page(const Page &) = delete;
    Page &operator=(const Page &) = delete;

    NSTableView *custom() const { return page.controls.tableView; }
    NSTableView *list() const { return page.controls.listColumns.tableView; }
    NSTableView *rows() const { return page.controls.rowsColumns.tableView; }

    static NSTableCellView *cell(NSTableView *table, NSString *column, NSInteger row) {
        return [table viewAtColumn:[table columnWithIdentifier:column] row:row makeIfNecessary:YES];
    }
    static NSTextField *field(NSTableView *table, NSString *column, NSInteger row) { return cell(table, column, row).textField; }
    static NSButton *check(NSTableView *table, NSInteger row) { return cell(table, @"shown", row).subviews.firstObject; }
    static NSInteger rowNamed(NSTableView *table, NSString *name) {
        for (NSInteger row = 0; row < table.numberOfRows; row++) {
            if ([field(table, @"name", row).stringValue isEqualToString:name]) return row;
        }
        return -1;
    }

    // The checked rows' names in order, * after one that can't be unchecked.
    static std::string shown(NSTableView *table) {
        std::string text;
        for (NSInteger row = 0; row < table.numberOfRows; row++) {
            NSButton *box = check(table, row);
            if (box.state != NSControlStateValueOn) break;
            if (!text.empty()) text += ", ";
            text += field(table, @"name", row).stringValue.UTF8String;
            if (!box.enabled) text += "*";
        }
        return text;
    }
    // The names under those, in order.
    static NSArray<NSString *> *others(NSTableView *table) {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSInteger row = 0; row < table.numberOfRows; row++) {
            if (check(table, row).state != NSControlStateValueOn) [names addObject:field(table, @"name", row).stringValue];
        }
        return names;
    }
    static std::string width(NSTableView *table, NSString *name) {
        return field(table, @"width", rowNamed(table, name)).stringValue.UTF8String;
    }

    // As a click: the box turns first, then sends its action.
    void click(NSTableView *table, NSString *name) const {
        NSButton *box = check(table, rowNamed(table, name));
        box.state = box.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
        [box sendAction:box.action to:box.target];
        drainMain();
    }
    void type(NSTableView *table, NSString *column, NSInteger row, NSString *text) const {
        NSTextField *into = field(table, column, row);
        into.stringValue = text;
        [into sendAction:into.action to:into.target];
        drainMain();
    }
    // A drag of that column to just above that row of the table. NO where any step refuses it.
    bool drag(NSTableView *table, NSString *name, NSInteger to, NSTableView *from = nil) const {
        id<NSTableViewDataSource> source = table.dataSource;
        if (![source tableView:from ?: table pasteboardWriterForRow:rowNamed(from ?: table, name)]) return false;
        ColumnsDrag *info = [[ColumnsDrag alloc] init];
        info.draggingSource = from ?: table;
        if ([source tableView:table validateDrop:info proposedRow:to proposedDropOperation:NSTableViewDropAbove] ==
            NSDragOperationNone) {
            return false;
        }
        const BOOL done = [source tableView:table acceptDrop:info row:to dropOperation:NSTableViewDropAbove];
        drainMain();
        return done;
    }
    void addRemove(NSInteger segment) const {
        NSSegmentedControl *control = page.controls.addRemoveControl;
        control.selectedSegment = segment;
        [control sendAction:control.action to:control.target];
        drainMain();
    }
};

std::string idsIn(const std::string &json) {
    std::string ids;
    for (ColumnDefinition *column in [ColumnDefinition columnsFromJSON:@(json.c_str())]) {
        if (!ids.empty()) ids += " ";
        ids += column.identifier.UTF8String ?: "-";
    }
    return ids;
}

ColumnDefinition *storedIn(const std::string &json, NSString *identifier) {
    for (ColumnDefinition *column in [ColumnDefinition columnsFromJSON:@(json.c_str())]) {
        if ([column.identifier isEqualToString:identifier]) return column;
    }
    return nil;
}

std::string json(NSArray<ColumnDefinition *> *columns) {
    return [ColumnDefinition columnsToJSON:columns].UTF8String;
}

// A panel's header edit, as the panel makes it: stored, then posted about List by something that isn't the page.
void headerEdit(Documents &documents, NSArray<ColumnDefinition *> *layout, bool posts = true) {
    documents.values[List] = json(layout);
    if (!posts) return;
    [NSNotificationCenter.defaultCenter
        postNotificationName:SimPlaylistColumnsChangedNotification
                      object:[NSObject new]
                    userInfo:@{SimPlaylistColumnsChangedSetKey: SimPlaylistColumnsChangedList}];
}

ColumnDefinition *title() { return made(@"builtin.title", @"Title", @"%title%", 250); }
ColumnDefinition *album() { return made(@"builtin.album", @"Album", @"%album%", 150); }
ColumnDefinition *codec() { return made(@"builtin.codec", @"Codec", @"%codec%", 60); }
ColumnDefinition *bpm() { return made(@"builtin.bpm", @"BPM", @"%BPM%", 50); }
ColumnDefinition *duration() { return [ColumnDefinition defaultRowsColumns][0]; }

NSArray<NSString *> *templateNames(NSSet<NSString *> *less) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (ColumnDefinition *column in [ColumnDefinition availableColumnTemplates]) {
        if (![less containsObject:column.name]) [names addObject:column.name];
    }
    return names;
}

void testWhatTheListsShow() {
    g_context = "nothing stored";
    Documents documents;
    {
        Page page(documents, true);
        CHECK(Page::shown(page.list()) == "Title, Duration", "List's defaults, in order");
        CHECK([Page::others(page.list()) isEqualToArray:templateNames([NSSet setWithArray:@[@"Title", @"Duration"]])],
              "then the rest of its chooser, in the chooser's order");
        CHECK(Page::shown(page.rows()) == "Playing*, Title*, Artist*, Duration", "Rows' after what its rows always show");
        CHECK([Page::others(page.rows())
                  isEqualToArray:templateNames([NSSet setWithArray:@[@"Playing", @"Title", @"Artist", @"Duration"]])],
              "then the rest, without those three");
        CHECK(Page::width(page.rows(), @"Artist") == prefs_text::kAlwaysShown, "\"Always shown\"");
        CHECK(Page::width(page.rows(), @"Codec") == "", "no width for a column that isn't shown");
        CHECK(documents.writes == 0 && documents.values.empty(), "and opening the page wrote nothing");
    }

    g_context = "a component's columns";
    NSArray<ColumnDefinition *> *components = @[made(@"sdk.A", @"Play Count", @"%play_count%")];
    documents.values[Cat] = json(@[made(@"custom.1", @"Mine", @"%mine%")]);
    documents.values[List] = json(@[title(), made(@"sdk.B", @"Rating", @"%rating%", 77), album()]);
    documents.values[Rows] = json(@[made(@"sdk.B", @"Rating", @"%rating%", 88), codec(), title()]);
    Page page(documents, true, components);
    CHECK(Page::shown(page.list()) == "Title, Album", "one whose component is away isn't listed");
    CHECK(Page::shown(page.rows()) == "Playing*, Title*, Artist*, Codec", "nor a stored entry Rows always shows, twice");
    for (NSTableView *table : {page.list(), page.rows()}) {
        NSArray<NSString *> *others = Page::others(table);
        CHECK([[others subarrayWithRange:NSMakeRange(others.count - 2, 2)] isEqualToArray:(@[@"Play Count", @"Mine"])],
              "a component's that is here is offered, then the custom ones");
    }
    page.click(page.rows(), @"Play Count");
    CHECK(idsIn(documents.values[Rows]) == "sdk.B builtin.codec builtin.title sdk.A", "the hidden entries stay stored");
    CHECK_FLOAT_EQ(storedIn(documents.values[Rows], @"sdk.B").width, 88, "with their fields");
}

void testChecks() {
    Documents documents;
    documents.values[Cat] = json(@[made(@"custom.1", @"Mine", @"%mine%")]);
    documents.values[List] = json(@[title(), album()]);
    const Documents before = documents;
    Page page(documents, true);
    PostLog *log = [[PostLog alloc] init];

    g_context = "a check in Rows";
    page.click(page.rows(), @"Codec");
    CHECK(idsIn(documents.values[Rows]) == "builtin.duration builtin.codec", "after the shown ones");
    CHECK(Page::shown(page.rows()) == "Playing*, Title*, Artist*, Duration, Codec", "and shown so");
    CHECK(documents.values[List] == before.values.at(List) && documents.values[Cat] == before.values.at(Cat),
          "List's document and the custom columns byte for byte");
    CHECK(log.text == "rows", "one post, about Rows");
    page.click(page.rows(), @"Mine");
    page.click(page.rows(), @"Duration");
    page.click(page.rows(), @"Duration");
    CHECK(idsIn(documents.values[Rows]) == "builtin.codec custom.1 builtin.duration", "taken off and put back");
    CHECK([storedIn(documents.values[Rows], @"builtin.duration").pattern isEqualToString:@"[%length%]"],
          "Rows' Duration with Rows' pattern");
    for (NSString *name in @[@"Codec", @"Mine", @"Duration"]) page.click(page.rows(), name);
    CHECK(documents.values[Rows].find("\"columns\" : [") != std::string::npos ||
              documents.values[Rows].find("\"columns\":[") != std::string::npos,
          "the last one goes too, and the empty list is stored");
    CHECK(idsIn(documents.values[Rows]).empty() && Page::shown(page.rows()) == "Playing*, Title*, Artist*", "none");

    g_context = "a check in List";
    const std::string rows = documents.values[Rows];
    [log.sets removeAllObjects];
    page.click(page.list(), @"Codec");
    CHECK(idsIn(documents.values[List]) == "builtin.title builtin.album builtin.codec", "after the shown ones");
    CHECK(documents.values[Rows] == rows && documents.values[Cat] == before.values.at(Cat), "and nothing else changed");
    CHECK(log.text == "list", "one post, about List");
    page.click(page.list(), @"Codec");
    page.click(page.list(), @"Album");
    CHECK(Page::shown(page.list()) == "Title*", "the last one can't be unchecked");
    const int writes = documents.writes;
    page.click(page.list(), @"Title");
    CHECK(documents.writes == writes && idsIn(documents.values[List]) == "builtin.title", "nor by a click that gets there");
    CHECK(Page::shown(page.list()) == "Title*", "which shows as it was");

    g_context = "a check of what is already so";
    documents.values[List] = json(@[title(), bpm()]);  // added by a panel, unseen here
    const std::string stored = documents.values[List];
    page.click(page.list(), @"BPM");
    CHECK(documents.values[List] == stored, "changes nothing");
    CHECK(Page::shown(page.list()) == "Title, BPM", "and shows it");
}

void testDrags() {
    Documents documents;
    documents.values[List] = json(@[title(), album(), codec()]);
    documents.values[Rows] = json(@[made(@"sdk.B", @"Rating", @"%rating%"), codec(), bpm(), duration()]);
    const std::string list = documents.values[List];
    Page page(documents, true);
    PostLog *log = [[PostLog alloc] init];

    g_context = "a drag in Rows";
    CHECK(page.drag(page.rows(), @"Duration", 3), "Duration above the first shown row");
    CHECK(Page::shown(page.rows()) == "Playing*, Title*, Artist*, Duration, Codec, BPM", "is first");
    CHECK(idsIn(documents.values[Rows]) == "sdk.B builtin.duration builtin.codec builtin.bpm", "stored so");
    CHECK(documents.values[List] == list && log.text == "rows", "List's as it was, one post about Rows");
    CHECK(page.drag(page.rows(), @"Codec", 6), "and one to the end of the shown ones");
    CHECK(Page::shown(page.rows()) == "Playing*, Title*, Artist*, Duration, BPM, Codec", "is last");

    g_context = "a drag in List";
    CHECK(page.drag(page.list(), @"Codec", 1), "Codec above Album");
    CHECK(idsIn(documents.values[List]) == "builtin.title builtin.codec builtin.album", "stored so");

    g_context = "drags that change nothing";
    const int writes = documents.writes;
    [log.sets removeAllObjects];
    CHECK(page.drag(page.list(), @"Codec", 1), "to where it is");
    CHECK(page.drag(page.list(), @"Codec", 2), "or just after itself");
    CHECK(documents.writes == writes && log.sets.count == 0, "writes and posts nothing");
    CHECK(!page.drag(page.list(), @"BPM", 0), "a column that isn't shown doesn't drag");
    CHECK(!page.drag(page.rows(), @"Title", 4), "nor one Rows always shows");
    CHECK([page.list().dataSource tableView:page.list() pasteboardWriterForRow:1] != nil, "one that is let go elsewhere");
    ColumnsDrag *fromRows = [[ColumnsDrag alloc] init];
    fromRows.draggingSource = page.rows();
    CHECK([page.list().dataSource tableView:page.list() validateDrop:fromRows proposedRow:0
                      proposedDropOperation:NSTableViewDropAbove] == NSDragOperationNone,
          "then one table doesn't offer a place to the other's");
    CHECK(!page.drag(page.list(), @"Codec", 0, page.rows()), "nor one table's into the other");
    CHECK(documents.writes == writes, "and nothing is written");
}

void testWidths() {
    Documents documents;
    documents.values[Rows] = json(@[made(@"builtin.codec", @"Codec", @"%codec%", 12), duration()]);
    Page page(documents, true);
    NSTableView *rows = page.rows();
    const auto row = [&](NSString *name) { return Page::rowNamed(rows, name); };

    g_context = "a stored width outside the limits";
    CHECK(Page::width(rows, @"Codec") == "12", "shows as it is");
    page.type(rows, @"width", row(@"Codec"), @"12");
    CHECK(documents.writes == 0, "and an edit that leaves it writes nothing");
    page.click(rows, @"BPM");
    CHECK_FLOAT_EQ(storedIn(documents.values[Rows], @"builtin.codec").width, 12, "nor does another column's change touch it");

    struct Case {
        NSString *typed;
        double stored;
    };
    NSString *fraction = [NSString stringWithFormat:@" 80%@4 ", NSLocale.currentLocale.decimalSeparator];
    const Case cases[] = {{@"90", 90}, {@"5", 20}, {@"20", 20}, {@"400", 400}, {@"4000", 400}, {fraction, 80}, {@"-3", 20}};
    for (const Case &c : cases) {
        g_context = std::string("a width typed as ") + c.typed.UTF8String;
        page.type(rows, @"width", row(@"Codec"), c.typed);
        CHECK_FLOAT_EQ(storedIn(documents.values[Rows], @"builtin.codec").width, c.stored, "stored");
        CHECK(Page::width(rows, @"Codec") == std::to_string((int)c.stored), "and shown");
    }
    CHECK(idsIn(documents.values[Rows]) == "builtin.codec builtin.duration builtin.bpm", "in its place among the others");
    for (NSString *typed in @[@"", @"wide", @"30 wide", @"nan"]) {
        g_context = std::string("a width typed as \"") + typed.UTF8String + "\"";
        const int writes = documents.writes;
        page.type(rows, @"width", row(@"Codec"), typed);
        CHECK(documents.writes == writes && Page::width(rows, @"Codec") == "20", "isn't one, and the old one is back");
    }

    g_context = "Duration alone";
    CHECK(Page::field(rows, @"width", row(@"Duration")).editable, "has a width beside others");
    page.click(rows, @"Codec");
    page.click(rows, @"BPM");
    CHECK(Page::width(rows, @"Duration") == prefs_text::kAutoWidth, "reads Auto");
    CHECK(!Page::field(rows, @"width", row(@"Duration")).editable, "and can't be edited");
    CHECK(!Page::field(rows, @"width", row(@"Codec")).editable, "nor can a column's that isn't shown");
    page.click(rows, @"Codec");
    page.click(rows, @"Duration");
    CHECK(Page::width(rows, @"Codec") == "60" && Page::field(rows, @"width", row(@"Codec")).editable, "another alone has one");
    CHECK(page.page.controls.listColumns.tableView.tableColumns.count == 2, "List's are the header's, not here");
}

void testCustomColumns() {
    g_context = "a custom column made on the Columns page";
    Documents documents;
    Page columns(documents, true);
    Page custom(documents, false);
    PostLog *log = [[PostLog alloc] init];
    columns.addRemove(0);
    CHECK(log.text == "both", "one post, about both sets");
    for (NSTableView *table : {columns.custom(), custom.custom()}) {
        CHECK(table.numberOfRows == 1 && [Page::field(table, @"name", 0).stringValue isEqualToString:@"New Column"],
              "is on both pages");
    }
    CHECK_EQ(columns.custom().selectedRow, (NSInteger)0, "selected on the page that made it");
    CHECK([columns.page.controls.addRemoveControl isEnabledForSegment:1], "which can take it away");
    CHECK([Page::others(columns.list()).lastObject isEqualToString:@"New Column"] &&
              [Page::others(columns.rows()).lastObject isEqualToString:@"New Column"],
          "and in both lists");

    g_context = "changed";
    columns.click(columns.rows(), @"New Column");
    columns.type(columns.custom(), @"name", 0, @"Label");
    columns.type(columns.custom(), @"pattern", 0, @"%label%");
    NSPopUpButton *popup = Page::cell(columns.custom(), @"align", 0).subviews.firstObject;
    [popup selectItemAtIndex:2];
    [popup sendAction:popup.action to:popup.target];
    drainMain();
    ColumnDefinition *stored = [ColumnDefinition columnsFromJSON:@(documents.values[Cat].c_str())].firstObject;
    CHECK([stored.name isEqualToString:@"Label"] && [stored.pattern isEqualToString:@"%label%"] &&
              stored.alignment == ColumnAlignmentRight,
          "each field is stored");
    CHECK(Page::shown(columns.rows()) == "Playing*, Title*, Artist*, Duration, Label", "the list shows the new name");
    CHECK([Page::field(custom.custom(), @"pattern", 0).stringValue isEqualToString:@"%label%"], "and so does the other page");
    const int writes = documents.writes;
    columns.type(columns.custom(), @"name", 0, @"Label");
    [popup sendAction:popup.action to:popup.target];
    CHECK_EQ(documents.writes, writes, "an edit that changes nothing writes nothing");

    g_context = "deleted on the other page";
    [custom.custom() selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    custom.addRemove(1);
    CHECK(columns.custom().numberOfRows == 0 && custom.custom().numberOfRows == 0, "gone from both");
    CHECK(Page::shown(columns.rows()) == "Playing*, Title*, Artist*, Duration", "and from the lists");
    CHECK(![custom.page.controls.addRemoveControl isEnabledForSegment:1], "nothing left to take away");
}

void testDocumentsThatCantBeKept() {
    struct Case {
        const char *what;
        Slot slot;
        bool refused;  // the save is, rather than the read
    };
    const Case cases[] = {
        {"List unreadable", List, false},   {"Rows unreadable", Rows, false},   {"custom columns unreadable", Cat, false},
        {"List's save refused", List, true}, {"Rows' save refused", Rows, true}, {"custom columns' save refused", Cat, true},
    };
    for (const Case &c : cases) {
        g_context = c.what;
        Documents documents;
        documents.values[Cat] = json(@[made(@"custom.1", @"Mine", @"%mine%")]);
        documents.values[List] = json(@[title(), album()]);
        documents.values[Rows] = json(@[codec(), bpm()]);
        const auto before = documents.values;
        (c.refused ? documents.refused : documents.unreadable).insert(c.slot);
        Page page(documents, true);
        SimPlaylistCustomColumnsControls *controls = page.page.controls;
        const auto change = [&](Slot slot) {
            if (slot == Cat) {
                page.addRemove(0);
            } else {
                page.click(slot == Rows ? page.rows() : page.list(), @"Key");
            }
        };
        const auto hint = [&](Slot slot) {
            return slot == Cat ? controls.hintLabel : (slot == Rows ? controls.rowsColumns : controls.listColumns).hintLabel;
        };
        const auto table = [&](Slot slot) { return slot == Cat ? page.custom() : slot == Rows ? page.rows() : page.list(); };
        if (c.refused) {
            CHECK(table(c.slot).enabled, "a table that reads is there to use");
            change(c.slot);
        }
        for (Slot slot : {Cat, List, Rows}) {
            const BOOL usable = slot != c.slot;
            CHECK_EQ(table(slot).enabled, usable, "only its table is disabled");
            CHECK_EQ([hint(slot).stringValue isEqualToString:@(prefs_text::kColumnsUnavailable)], !usable,
                     "with the line that says so");
        }
        if (c.slot == Cat) {
            CHECK(![controls.addRemoveControl isEnabledForSegment:0], "no +");
            if (c.refused) CHECK(!Page::field(page.custom(), @"name", 0).editable, "and no field to edit");
        } else {
            NSTableView *disabled = table(c.slot);
            bool enabled = false;
            for (NSInteger row = 0; row < disabled.numberOfRows; row++) {
                enabled = enabled || Page::check(disabled, row).enabled;
                if (c.slot == Rows) enabled = enabled || Page::field(disabled, @"width", row).editable;
            }
            CHECK(!enabled, "nothing in it can be clicked or edited");
            CHECK(!page.drag(disabled, c.slot == Rows ? @"Duration" : @"Title", 0), "or dragged");
        }
        const SimPlaylistPrefsLayoutReport report = [controls layoutReport];
        CHECK_EQ(report.cut + report.overlaps + report.outside, 0u, "the line shows whole");
        change(c.slot);  // an action that gets there all the same
        CHECK(documents.values == before, "and what's stored stays, byte for byte");

        (c.refused ? documents.refused : documents.unreadable).clear();
        headerEdit(documents, @[title(), album()]);
        CHECK(table(c.slot).enabled && ![hint(c.slot).stringValue isEqualToString:@(prefs_text::kColumnsUnavailable)],
              "back once it works again");
    }

    g_context = "a malformed Rows document";
    Documents documents;
    documents.values[Rows] = "{\"columns\":[{\"name\":3}]}";
    documents.refused.insert(ColumnMigrationSlotRowsCorrupt);
    Page page(documents, true);
    CHECK(!page.rows().enabled, "that can't be copied aside: disabled");
    page.click(page.rows(), @"Codec");
    CHECK(documents.values[Rows] == "{\"columns\":[{\"name\":3}]}", "and it stays");
}

void testTheStalePage() {
    for (const bool posts : {true, false}) {
        g_context = posts ? "a header edit the page saw" : "a header edit the page didn't see";
        Documents documents;
        documents.values[List] = json(@[title(), album()]);
        Page page(documents, true);
        headerEdit(documents, @[codec(), title(), made(@"builtin.album", @"Album", @"%album%", 321)], posts);
        CHECK(Page::shown(page.list()) == (posts ? "Codec, Title, Album" : "Title, Album"), "shown or not");
        page.click(page.list(), @"BPM");
        CHECK(idsIn(documents.values[List]) == "builtin.codec builtin.title builtin.album builtin.bpm",
              "the page's next change is made over it");
        CHECK_FLOAT_EQ(storedIn(documents.values[List], @"builtin.album").width, 321, "its width too");
        headerEdit(documents, @[title(), bpm(), codec()], posts);
        CHECK(page.drag(page.list(), @"BPM", 0), "and so is a drag");
        CHECK(idsIn(documents.values[List]) == (posts ? "builtin.bpm builtin.title builtin.codec"
                                                      : "builtin.title builtin.bpm builtin.codec"),
              "by the columns' ids, not their rows");
    }

    g_context = "a custom column made on the other page";
    Documents documents;
    documents.values[Cat] = json(@[made(@"custom.1", @"One", @"%one%"), made(@"custom.2", @"Two", @"%two%")]);
    Page columns(documents, true);
    Page custom(documents, false);
    custom.addRemove(0);
    CHECK_EQ(columns.custom().numberOfRows, (NSInteger)3, "shows");
    columns.type(columns.custom(), @"name", 0, @"First");
    custom.type(custom.custom(), @"name", 1, @"Second");
    CHECK([[[ColumnDefinition columnsFromJSON:@(documents.values[Cat].c_str())] valueForKey:@"name"]
              isEqualToArray:(@[@"First", @"Second", @"New Column"])],
          "and neither page's change undoes the other's");

    g_context = "custom columns changed unseen";
    documents.values[Cat] = json(@[made(@"custom.2", @"Second", @"%two%"), made(@"custom.3", @"Three", @"%three%")]);
    columns.type(columns.custom(), @"pattern", 1, @"%2%");
    CHECK(idsIn(documents.values[Cat]) == "custom.2 custom.3", "the list is the stored one");
    CHECK([storedIn(documents.values[Cat], @"custom.2").pattern isEqualToString:@"%2%"], "changed by id, not by row");
    documents.values[Cat] = json(@[made(@"custom.3", @"Three", @"%three%")]);
    const std::string stored = documents.values[Cat];
    columns.type(columns.custom(), @"name", 0, @"Back");
    CHECK(documents.values[Cat] == stored, "a column that has gone isn't brought back");
    CHECK(columns.custom().numberOfRows == 1 && [Page::field(columns.custom(), @"name", 0).stringValue isEqualToString:@"Three"],
          "and the table shows what there is");

    g_context = "a list's column gone";
    documents.values[Rows] = json(@[codec(), bpm()]);
    [columns.page viewWillAppear];
    CHECK(Page::shown(columns.rows()) == "Playing*, Title*, Artist*, Codec, BPM", "a page that appears reads again");
    documents.values[Rows] = json(@[bpm()]);
    columns.type(columns.rows(), @"width", 3, @"200");
    CHECK(documents.values[Rows] == json(@[bpm()]), "its width goes nowhere");
    CHECK(Page::shown(columns.rows()) == "Playing*, Title*, Artist*, BPM", "and the table shows what there is");

    g_context = "a page that isn't in a window";
    [columns.page.view removeFromSuperview];
    headerEdit(documents, @[bpm()]);
    CHECK(Page::shown(columns.list()) != "BPM*", "doesn't follow");
    [columns.page viewWillAppear];
    CHECK(Page::shown(columns.list()) == "BPM*", "and reads as it appears");
}

void testAnEditUnderWay() {
    g_context = "a post during an edit";
    Documents documents;
    documents.values[Cat] = json(@[made(@"custom.1", @"One", @"%one%"), made(@"custom.2", @"Two", @"%two%")]);
    documents.values[List] = json(@[title(), album()]);
    Page page(documents, true);
    NSTextField *field = Page::field(page.custom(), @"name", 1);
    CHECK([page.window makeFirstResponder:field] && field.currentEditor, "a field being edited");
    field.currentEditor.string = @"Second";
    // One ahead of it went, and a panel changed List.
    documents.values[Cat] = json(@[made(@"custom.2", @"Two", @"%two%")]);
    headerEdit(documents, @[codec()]);
    CHECK(field.currentEditor && [field.currentEditor.string isEqualToString:@"Second"], "keeps its editor and its text");
    CHECK(Page::shown(page.list()) == "Title, Album", "and the tables wait");
    [page.window makeFirstResponder:nil];
    drainMain();
    drainMain();
    CHECK(Page::shown(page.list()) == "Codec*", "until it ends");
    CHECK(idsIn(documents.values[Cat]) == "custom.2" &&
              [storedIn(documents.values[Cat], @"custom.2").name isEqualToString:@"Second"],
          "and the edit is on its own column");
    CHECK(page.custom().numberOfRows == 1 && [Page::field(page.custom(), @"name", 0).stringValue isEqualToString:@"Second"],
          "shown so");

    g_context = "a check during an edit";
    field = Page::field(page.custom(), @"name", 0);
    CHECK([page.window makeFirstResponder:field] && field.currentEditor, "a field being edited");
    field.currentEditor.string = @"Deux";
    page.click(page.rows(), @"Codec");
    drainMain();
    CHECK([storedIn(documents.values[Cat], @"custom.2").name isEqualToString:@"Deux"], "the edit is saved");
    CHECK(Page::shown(page.rows()) == "Playing*, Title*, Artist*, Duration, Codec", "and the check made");

    g_context = "Escape during an edit";
    field = Page::field(page.custom(), @"name", 0);
    CHECK([page.window makeFirstResponder:field] && field.currentEditor, "a field being edited");
    field.currentEditor.string = @"Never";
    headerEdit(documents, @[title(), codec()]);
    [(NSText *)page.window.firstResponder doCommandBySelector:@selector(cancelOperation:)];
    drainMain();
    drainMain();
    CHECK(Page::shown(page.list()) == "Title, Codec", "the tables that waited are read again");
    CHECK([storedIn(documents.values[Cat], @"custom.2").name isEqualToString:@"Deux"] &&
              [Page::field(page.custom(), @"name", 0).stringValue isEqualToString:@"Deux"],
          "and the text typed is gone, in the table and the store");
}

// An edit in 1.6.x drops the catalogue's ids, and the launch's migration can stop before it puts them back.
void testEditsOfColumnsWithNoIds() {
    g_context = "one edit after another, with no ids stored";
    Documents documents;
    documents.values[Cat] = json(@[made(nil, @"One", @"%one%"), made(nil, @"Two", @"%two%")]);
    Page page(documents, true);
    NSTextField *first = Page::field(page.custom(), @"name", 0), *second = Page::field(page.custom(), @"name", 1);
    CHECK([page.window makeFirstResponder:first] && first.currentEditor, "a field being edited");
    first.currentEditor.string = @"Uno";
    CHECK([page.window makeFirstResponder:second] && second.currentEditor, "then the next one's");
    drainMain();
    second.currentEditor.string = @"Due";
    [page.window makeFirstResponder:nil];
    drainMain();
    drainMain();
    NSArray<ColumnDefinition *> *stored = [ColumnDefinition columnsFromJSON:@(documents.values[Cat].c_str())];
    CHECK(stored.count == 2 && [stored[0].name isEqualToString:@"Uno"] && [stored[1].name isEqualToString:@"Due"],
          "both are stored");
    CHECK([Page::field(page.custom(), @"name", 1).stringValue isEqualToString:@"Due"], "and shown");
}

// A later version's fields and the ids, through every edit the pages make.
void testWhatEditsKeep() {
    g_context = "a custom column's id and fields of a later version";
    Documents documents;
    documents.values[Cat] = R"({"later":1,"schema":9,"columns":[)"
                            R"({"id":"custom.1","name":"One","pattern":"%one%","width":77,"alignment":"left","glow":"warm"},)"
                            R"({"id":"custom.2","name":"Two","pattern":"%two%","width":50,"alignment":"center"}]})";
    documents.values[Rows] = R"({"later":2,"columns":[)"
                             R"({"id":"custom.1","name":"One","pattern":"%one%","width":60,"alignment":"left","frame":3},)"
                             R"({"id":"builtin.codec","name":"Codec","pattern":"%codec%","width":60,"alignment":"left"}]})";
    Page page(documents, true);
    const auto has = [&](Slot slot, const char *part) {
        std::string stored = documents.values[slot];
        stored.erase(std::remove_if(stored.begin(), stored.end(), [](char c) { return c == ' ' || c == '\n'; }), stored.end());
        return stored.find(part) != std::string::npos;
    };
    page.type(page.custom(), @"name", 0, @"Uno");
    page.type(page.custom(), @"pattern", 0, @"%uno%");
    NSPopUpButton *popup = Page::cell(page.custom(), @"align", 0).subviews.firstObject;
    CHECK([popup.itemTitles isEqualToArray:(@[@"Left", @"Center", @"Right"])] && popup.indexOfSelectedItem == 0, "the alignments");
    [popup selectItemAtIndex:1];
    [popup sendAction:popup.action to:popup.target];
    drainMain();
    CHECK(idsIn(documents.values[Cat]) == "custom.1 custom.2", "the ids stay");
    CHECK(has(Cat, "\"glow\":\"warm\"") && has(Cat, "\"later\":1") && has(Cat, "\"schema\":9"), "and so do the fields");
    ColumnDefinition *one = storedIn(documents.values[Cat], @"custom.1");
    CHECK([one.name isEqualToString:@"Uno"] && [one.pattern isEqualToString:@"%uno%"] && one.alignment == ColumnAlignmentCenter,
          "beside the edits");
    CHECK_FLOAT_EQ(one.width, 77, "its width isn't the page's");

    page.type(page.rows(), @"width", Page::rowNamed(page.rows(), @"Uno"), @"120");
    CHECK(page.drag(page.rows(), @"Codec", 3), "a width and a drag in Rows");
    CHECK(idsIn(documents.values[Rows]) == "builtin.codec custom.1" && has(Rows, "\"frame\":3") && has(Rows, "\"later\":2"),
          "keep them as well");
    CHECK_FLOAT_EQ(storedIn(documents.values[Rows], @"custom.1").width, 120, "with the width");
    CHECK_FLOAT_EQ(storedIn(documents.values[Cat], @"custom.1").width, 77, "which is that list's alone");

    g_context = "a new column";
    page.addRemove(0);
    ColumnDefinition *added = [ColumnDefinition columnsFromJSON:@(documents.values[Cat].c_str())].lastObject;
    CHECK([added.name isEqualToString:@"New Column"] && [added.pattern isEqualToString:@"%field%"] &&
              added.alignment == ColumnAlignmentLeft && !added.autoResize,
          "its texts");
    CHECK_FLOAT_EQ(added.width, 100, "and width");
    CHECK([added.identifier hasPrefix:@"custom."] && [[NSUUID alloc] initWithUUIDString:[added.identifier substringFromIndex:7]] &&
              [added.identifier.uppercaseString hasSuffix:[added.identifier substringFromIndex:7]],
          "an id of its own");
    page.addRemove(0);
    CHECK(![[ColumnDefinition columnsFromJSON:@(documents.values[Cat].c_str())].lastObject.identifier isEqualToString:added.identifier],
          "each its own");
}

void testSelection() {
    g_context = "the selection";
    Documents documents;
    documents.values[Cat] = json(@[made(@"custom.1", @"One", @"%1%"), made(@"custom.2", @"Two", @"%2%"), made(@"custom.3", @"Three", @"%3%")]);
    Page page(documents, true);
    NSSegmentedControl *control = page.page.controls.addRemoveControl;
    CHECK(page.custom().selectedRow == -1 && ![control isEnabledForSegment:1], "none at first");
    const int writes = documents.writes;
    page.addRemove(1);
    CHECK_EQ(documents.writes, writes, "with none, - does nothing");
    [page.custom() selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    CHECK([control isEnabledForSegment:1], "- can be used");
    documents.values[Cat] = json(@[made(@"custom.2", @"Two", @"%2%"), made(@"custom.3", @"Three", @"%3%")]);
    [page.page viewWillAppear];
    CHECK_EQ(page.custom().selectedRow, (NSInteger)0, "follows its column");
    page.type(page.custom(), @"name", 0, @"Zwei");
    CHECK_EQ(page.custom().selectedRow, (NSInteger)0, "through a rename");
    page.addRemove(1);
    CHECK(idsIn(documents.values[Cat]) == "custom.3", "which is what - takes");
    CHECK(page.custom().selectedRow == -1 && ![control isEnabledForSegment:1], "and nothing is selected then");

    g_context = "the selected last row, in a table that got shorter";
    documents.values[Cat] = json(@[made(@"custom.1", @"One", @"%1%"), made(@"custom.2", @"Two", @"%2%"), made(@"custom.3", @"Three", @"%3%")]);
    [page.page viewWillAppear];
    [page.custom() selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    documents.values[Cat] = json(@[made(@"custom.3", @"Three", @"%3%")]);
    [page.page viewWillAppear];
    CHECK(page.custom().selectedRow == 0 && [control isEnabledForSegment:1], "still selected");
    page.addRemove(1);
    CHECK(idsIn(documents.values[Cat]).empty(), "and what - takes");
}

void testHowRowsLook() {
    g_context = "how the rows look";
    Documents documents;
    documents.values[Rows] = json(@[codec(), bpm()]);
    Page page(documents, true);
    NSTableView *rows = page.rows();
    const auto dim = [&](NSString *column, NSInteger row) {
        return [Page::field(rows, column, row).textColor isEqual:[NSColor disabledControlTextColor]];
    };
    CHECK(dim(@"name", 0) && dim(@"width", 0), "one Rows always shows is dim");
    CHECK(!dim(@"name", 3) && !dim(@"width", 3) && !dim(@"name", 6), "the others aren't");
    CHECK([Page::check(rows, 3).accessibilityLabel isEqualToString:@"Codec"], "a box is spoken by its column");
    CHECK([Page::field(rows, @"width", 3).accessibilityLabel isEqualToString:@"Codec width"], "and a width too");
    CHECK(!Page::field(rows, @"name", 3).editable && Page::field(rows, @"width", 3).alignment == NSTextAlignmentRight, "the fields");
    page.click(rows, @"Codec");
    page.click(rows, @"BPM");
    page.click(rows, @"Duration");
    CHECK(dim(@"width", 3) && !dim(@"name", 3), "Auto is dim, its name isn't");
    documents.unreadable.insert(Rows);
    [page.page viewWillAppear];
    CHECK(dim(@"name", 3) && dim(@"width", 3) && dim(@"name", 6), "and all are when the table can't be used");
    CHECK([page.page.controls.rowsColumns.hintLabel.textColor isEqual:[NSColor systemOrangeColor]] &&
              [page.page.controls.listColumns.hintLabel.textColor isEqual:[NSColor secondaryLabelColor]],
          "under a line in orange");
}

void testTextsThatCantBeKept() {
    g_context = "half a character";
    Documents documents;
    documents.values[Cat] = json(@[made(@"custom.1", @"One", @"%one%")]);
    const auto before = documents.values;
    Page page(documents, true);
    const unichar half = 0xD83D;
    page.type(page.custom(), @"name", 0, [@"One" stringByAppendingString:[NSString stringWithCharacters:&half length:1]]);
    CHECK(documents.values == before, "isn't stored, nor another text for it");
    CHECK(!page.custom().enabled && [Page::field(page.custom(), @"name", 0).stringValue isEqualToString:@"One"],
          "the table says so and shows what is");
    [page.page viewWillAppear];
    CHECK(page.custom().enabled, "until the page is opened again");

    g_context = "a name that begins with U+FEFF";
    documents.values[Cat] = json(@[made(@"custom.1", @"\uFEFFOne", @"%one%")]);
    [page.page viewWillAppear];
    CHECK([Page::field(page.custom(), @"name", 0).stringValue characterAtIndex:0] == 0xFEFF, "keeps it in its field");
}

void testRefusedThenAPostDuringAnEdit() {
    g_context = "a post during an edit, after a refused save";
    Documents documents;
    documents.values[Cat] = json(@[made(@"custom.1", @"One", @"%one%")]);
    documents.values[List] = json(@[title(), album()]);
    Page page(documents, true);
    documents.refused.insert(List);
    page.click(page.list(), @"Codec");
    CHECK(!page.list().enabled, "List's table is disabled");
    documents.refused.clear();
    NSTextField *field = Page::field(page.custom(), @"name", 0);
    CHECK([page.window makeFirstResponder:field] && field.currentEditor, "a field being edited");
    headerEdit(documents, @[title()]);
    [page.window makeFirstResponder:nil];
    drainMain();
    drainMain();
    CHECK(Page::shown(page.list()) == "Title*" && !page.list().enabled, "it's read again and stays disabled");
    headerEdit(documents, @[title(), album()]);
    CHECK(page.list().enabled, "until the next post");
}

bool writePNG(NSView *page, NSAppearanceName name, const char *file) {
    page.appearance = [NSAppearance appearanceNamed:name];
    NSBitmapImageRep *rep = [page bitmapImageRepForCachingDisplayInRect:page.bounds];
    [page.appearance performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [[NSColor windowBackgroundColor] setFill];
        NSRectFill(page.bounds);
        [NSGraphicsContext restoreGraphicsState];
    }];
    [page cacheDisplayInRect:page.bounds toBitmapImageRep:rep];
    const std::string path = g_outDir + "/" + file;
    return [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(path.c_str()) atomically:YES];
}

void testLayout() {
    g_context = "the Columns page laid out";
    Documents documents;
    documents.values[Cat] = json(@[made(@"custom.1", @"Label", @"[%label%]"), made(@"custom.2", @"Catalogue number", @"%catalog%")]);
    documents.values[List] = json(@[title(), album(), codec(), made(@"custom.1", @"Label", @"[%label%]")]);
    documents.values[Rows] = json(@[codec(), bpm(), made(@"custom.1", @"Label", @"[%label%]"), duration()]);
    Page page(documents, true);
    SimPlaylistCustomColumnsControls *c = page.page.controls;
    const SimPlaylistPrefsLayoutReport report = [c layoutReport];
    CHECK_EQ(report.cards, 3u, "three cards");
    CHECK_EQ(report.overlaps, 0u, "no overlap");
    CHECK_EQ(report.outside, 0u, "nothing outside");
    CHECK_EQ(report.cut, 0u, "no text cut");
    CHECK_DOUBLE_EQ(report.width, 660, "the other page's width");
    CHECK([c.titleLabel.stringValue isEqualToString:@(prefs_text::kColumnsPageTitle)], "its title");
    const NSRect list = c.listColumns.tableView.enclosingScrollView.frame, rows = c.rowsColumns.tableView.enclosingScrollView.frame;
    CHECK(NSMinY(list) == NSMinY(rows) && NSHeight(list) == NSHeight(rows) && NSMaxX(list) < NSMinX(rows),
          "List's table left of Rows', level");
    CHECK(NSMinY(list) > NSMaxY(c.addRemoveControl.frame), "both under the custom columns");
    for (SimPlaylistColumnListControls *one in @[c.listColumns, c.rowsColumns]) {
        NSTableView *table = one.tableView;
        CHECK_DOUBLE_EQ(NSHeight(one.hintLabel.frame), 28, "two lines for its hint");
        CHECK_DOUBLE_EQ(NSMinY(table.enclosingScrollView.frame), NSMaxY(one.hintLabel.frame) + 8, "and the table 8 under it");
        CGFloat wide = 0;
        for (NSTableColumn *column in table.tableColumns) wide += column.width;
        CHECK(wide <= NSWidth(table.enclosingScrollView.contentView.bounds) + 0.5, "its columns fit it");
        for (NSInteger row = 0; row < table.numberOfRows; row++) {
            for (NSTableColumn *column in table.tableColumns) {
                NSTextField *field = Page::field(table, column.identifier, row);
                if (field) {
                    CHECK(field.attributedStringValue.size.width + 4 <= NSWidth(field.frame), "every name and width shows whole");
                }
            }
        }
    }
    NSView *view = c.page;
    CHECK(writePNG(view, NSAppearanceNameAqua, "prefs-columns-page-light.png") &&
              writePNG(view, NSAppearanceNameDarkAqua, "prefs-columns-page-dark.png"),
          "rendered for eyes");
}

}  // namespace

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyProhibited;
        g_outDir = [[@(argv[0]) stringByDeletingLastPathComponent] UTF8String];
        testWhatTheListsShow();
        testChecks();
        testDrags();
        testWidths();
        testCustomColumns();
        testDocumentsThatCantBeKept();
        testTheStalePage();
        testAnEditUnderWay();
        testEditsOfColumnsWithNoIds();
        testWhatEditsKeep();
        testSelection();
        testHowRowsLook();
        testTextsThatCantBeKept();
        testRefusedThenAPostDuringAnEdit();
        testLayout();
    }
    TEST_MAIN_END();
}
