// The Cloud Browser panel itself, used through its controls: what it shows, saves, searches, adds and drags.
#import <Cocoa/Cocoa.h>
#include <objc/runtime.h>
#include "../src/UI/CloudBrowserController.h"
#include "cloud_streamer/fb2k/CloudHost.h"
#include "cloud_streamer/tests/FakeCloud.h"
#include "common/tests/Check.h"

using jl::Millis;

static FakeCloud* world = nullptr;
JL_COMPONENT_BEGIN(cloud_streamer)
CloudStreamer& cloud() { return world->cloud; }
JL_COMPONENT_END

@interface CloudBrowserController (Controls) <NSControlTextEditingDelegate>
@end

// Takes the keys that the panel leaves, which AppKit would beep for.
@interface JLKeyCatcher : NSResponder
@property int keys;
@end
@implementation JLKeyCatcher
- (void)keyDown:(NSEvent*)event { ++self.keys; }
@end

// Writes stay in this program's memory, in the domain that reads look at first, and never reach the user's preferences.
@implementation NSUserDefaults (Tests)
- (void)jl_setObject:(id)value forKey:(NSString*)key {
    NSMutableDictionary* all = [[self volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    all[key] = value;
    [self setVolatileDomain:all forName:NSArgumentDomain];
}
- (void)jl_setInteger:(NSInteger)value forKey:(NSString*)key { [self setObject:@(value) forKey:key]; }
- (void)jl_removeObjectForKey:(NSString*)key { [self setObject:nil forKey:key]; }
@end

// Whether the spinner turns, which it doesn't tell itself
static bool spinning = false;
@implementation NSProgressIndicator (Tests)
- (void)jl_startAnimation:(id)sender { spinning = true; }
- (void)jl_stopAnimation:(id)sender { spinning = false; }
@end

// A cell that a table has no use for any more, and gives out again
static NSTableCellView* spare = nil;
@implementation NSTableView (Tests)
- (NSView*)jl_makeViewWithIdentifier:(NSString*)identifier owner:(id)owner { return [spare.identifier isEqualToString:identifier] ? spare : nil; }
@end

namespace {
[[maybe_unused]] const bool inMemory = [] {
    const auto swap = [](Class c, SEL a, SEL b) { method_exchangeImplementations(class_getInstanceMethod(c, a), class_getInstanceMethod(c, b)); };
    swap(NSUserDefaults.class, @selector(setObject:forKey:), @selector(jl_setObject:forKey:));
    swap(NSUserDefaults.class, @selector(setInteger:forKey:), @selector(jl_setInteger:forKey:));
    swap(NSUserDefaults.class, @selector(removeObjectForKey:), @selector(jl_removeObjectForKey:));
    swap(NSProgressIndicator.class, @selector(startAnimation:), @selector(jl_startAnimation:));
    swap(NSProgressIndicator.class, @selector(stopAnimation:), @selector(jl_stopAnimation:));
    swap(NSTableView.class, @selector(makeViewWithIdentifier:owner:), @selector(jl_makeViewWithIdentifier:owner:));
    return true;
}();
using Texts = std::vector<std::string>;
NSString* const kQuery = @"CloudBrowserLastSearch";
NSString* const kSite = @"CloudBrowserSelectedService";
std::string text(NSString* s) { return s.UTF8String ?: "(nil)"; }
NSUserDefaults* defaults() { return NSUserDefaults.standardUserDefaults; }

struct Panel {
    __strong CloudBrowserController* controller;
    JLKeyCatcher* catcher = [JLKeyCatcher new];
    NSSegmentedControl* sites = nil;
    NSTextField *field = nil, *status = nil;
    NSButton* button = nil;
    NSProgressIndicator* spinner = nil;
    NSScrollView* scroller = nil;
    NSTableView* table = nil;

    // query, site: what was saved before; nil: nothing
    explicit Panel(NSString* query = nil, id site = nil) {
        [NSApplication sharedApplication];
        delete world;
        world = new FakeCloud;
        world->ytDlp.answer = FakeCloud::kTwoTracks;
        playlist_manager::get()->playlists = {{"old"}};
        playlist_manager::get()->active = 0;
        playlist_manager::get()->played.clear();
        playlist_incoming_item_filter_v2::get()->asked.clear();
        [defaults() removeObjectForKey:kQuery];
        [defaults() removeObjectForKey:kSite];
        if (query) [defaults() setObject:query forKey:kQuery];
        if (site) [defaults() setObject:site forKey:kSite];
        open();
    }
    void open() {
        controller = [[CloudBrowserController alloc] init];
        for (NSView* v in controller.view.subviews) {
            if ([v isKindOfClass:NSSegmentedControl.class]) sites = (NSSegmentedControl*)v;
            else if ([v isKindOfClass:NSButton.class]) button = (NSButton*)v;
            else if ([v isKindOfClass:NSProgressIndicator.class]) spinner = (NSProgressIndicator*)v;
            else if ([v isKindOfClass:NSScrollView.class]) scroller = (NSScrollView*)v;
            else if (((NSTextField*)v).editable) field = (NSTextField*)v;
            else status = (NSTextField*)v;
        }
        table = scroller.documentView;
        controller.nextResponder = catcher;
    }
    static void act(NSControl* c) { [NSApp sendAction:c.action to:c.target from:c]; }
    void type(NSString* s) {
        field.stringValue = s;
        [controller controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
    }
    void choose(NSInteger site) { sites.selectedSegment = site; act(sites); }
    void press(NSString* characters, NSEventModifierFlags flags = 0) {
        [controller keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil
                                           characters:characters charactersIgnoringModifiers:characters isARepeat:NO keyCode:0]];
    }
    void select(NSInteger row) { [table selectRowIndexes:row < 0 ? [NSIndexSet indexSet] : [NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO]; }
    NSTableCellView* cell(NSInteger column, NSInteger row) { return (NSTableCellView*)[(id<NSTableViewDelegate>)controller tableView:table viewForTableColumn:table.tableColumns[(NSUInteger)column] row:row]; }
    // Each row as it reads
    Texts rows() {
        Texts out;
        for (NSInteger i = 0; i < table.numberOfRows; ++i) out.push_back(text(cell(1, i).textField.stringValue) + " | " + text(cell(2, i).textField.stringValue));
        return out;
    }
    std::string shows() const { return text(status.stringValue) + " / " + text(button.title); }
};

void run() { world->executor->runAll(); }
void pass(Millis time) { world->executor->advance(time); }
const Texts kRows = {"Alpha - DJ One | 3:45", "Beta | --:--"};
}

TEST(opensEmpty) {
    Panel p;
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    CHECK_EQ(text(p.field.placeholderString), "Search SoundCloud...");
    CHECK_EQ(text(p.field.stringValue), "");
    CHECK_EQ(p.sites.segmentCount, 3);
    CHECK_EQ(text([p.sites labelForSegment:0]) + text([p.sites labelForSegment:1]) + text([p.sites labelForSegment:2]), "SoundCloudMixcloudYouTube");
    CHECK_EQ(p.sites.selectedSegment, 0);
    CHECK(p.rows().empty());
    run();
    CHECK(world->ytDlp.searches().empty());
}

TEST(savedSearchRunsAgain) {
    Panel p(@" řeka ", @2);
    CHECK_EQ(text(p.field.stringValue), " řeka ");                 // as it was saved
    CHECK_EQ(text(p.field.placeholderString), "Search YouTube...");
    CHECK_EQ(p.shows(), "Searching... / Cancel");
    run();
    CHECK(world->ytDlp.searches() == Texts{"ytsearch50: řeka "});
    CHECK(world->ytDlp.specs.back().timeLimit == std::chrono::seconds(30));
    CHECK_EQ(p.shows(), "2 results / Search");
    CHECK(p.rows() == kRows);
}

TEST(savedSiteOutOfRange) {
    for (id bad in @[@3, @-1, @"x"]) CHECK_EQ(Panel(nil, bad).sites.selectedSegment, 0);
    CHECK_EQ(Panel(nil, @"1").sites.selectedSegment, 1);           // text with a number in it counts
}

TEST(buttonSearchesAndCancels) {
    Panel p;
    p.field.stringValue = @"\u3000 a b\n";
    Panel::act(p.button);
    CHECK_EQ(p.shows(), "Searching... / Cancel");
    CHECK_EQ(text([defaults() stringForKey:kQuery]), "a b");
    CHECK(spinning);
    Panel::act(p.button);
    CHECK(!spinning);
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    run();
    CHECK(world->ytDlp.searches().empty());
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    Panel::act(p.field);                                           // Return in the field
    CHECK(spinning);
    run();
    CHECK(!spinning);
    CHECK(world->ytDlp.searches() == Texts{"scsearch50:a b"});
    CHECK(p.rows() == kRows);

    p.field.stringValue = @"";
    Panel::act(p.button);
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    CHECK(p.rows().empty());
    CHECK_EQ(text([defaults() stringForKey:kQuery]), "a b");       // still there for the next panel
}

TEST(failureKeepsTheRows) {
    Panel p(@"a");
    run();
    world->ytDlp.answer = R"({"entries": []})";
    Panel::act(p.button);
    run();
    CHECK_EQ(p.shows(), "No results found / Search");
    CHECK(p.rows() == kRows);
    p.choose(1);                                                   // Mixcloud finds nothing, and says so without an error
    CHECK_EQ(text(p.field.placeholderString), "Search Mixcloud...");
    CHECK_EQ([defaults() integerForKey:kSite], 1);
    CHECK(p.rows().empty());
    run();
    CHECK_EQ(p.shows(), "No results found / Search");
}

TEST(typingWaits) {
    Panel p;
    p.type(@"a");
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    p.type(@"ab ");
    pass(Millis(700));
    CHECK_EQ(p.shows(), "Searching... / Cancel");
    run();
    CHECK(world->ytDlp.searches() == Texts{"scsearch50:ab"});
    p.type(@" ");
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    CHECK(p.rows().empty());
}

TEST(closedWhileTyping) {
    Panel p;
    __weak CloudBrowserController* gone = p.controller;
    @autoreleasepool {
        p.type(@"kept");
        p.controller = nil;
        p.table.delegate = nil;
    }
    CHECK([defaults() stringForKey:kQuery] == nil);
    @autoreleasepool { pass(Millis(700)); }
    CHECK_EQ(text([defaults() stringForKey:kQuery]), "kept");      // the panel lives until the delay is over
    CHECK(gone == nil);
    run();
    CHECK(world->ytDlp.searches().empty());
}

TEST(closedWhileSearching) {
    Panel p;
    __weak CloudBrowserController* gone = p.controller;
    @autoreleasepool {
        p.field.stringValue = @"a";
        Panel::act(p.button);
        p.controller = nil;
    }
    CHECK(gone == nil);
    run();
    CHECK(world->ytDlp.searches().empty());
}

TEST(keys) {
    Panel p(@"a");
    run();
    p.press(@"\r");                                                // nothing is selected
    CHECK(playlist_incoming_item_filter_v2::get()->asked.empty());
    p.select(1);
    p.press(@"\r");
    p.press(@"\x03", NSEventModifierFlagCommand);
    const auto& asked = playlist_incoming_item_filter_v2::get()->asked;
    CHECK_EQ(asked.size(), 2);
    CHECK(asked.at(0).urls == Texts{"soundcloud://dj-two/beta"});
    CHECK_EQ(asked.at(0).flags, 1u | 4u);
    asked.at(0).notify->on_completion({{"beta"}});
    CHECK(playlist_manager::get()->played.empty());
    asked.at(1).notify->on_completion({{"beta"}});
    CHECK_EQ(playlist_manager::get()->played, "beta");
    CHECK_EQ(p.catcher.keys, 0);
    p.press(@"x");
    p.press(@"\n");                                                // not one of the two Return keys
    CHECK_EQ(p.catcher.keys, 2);
    CHECK_EQ(asked.size(), 2);

    Panel::act(p.button);
    p.press(@"\x1B");
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    CHECK_EQ(text(p.field.stringValue), "a");
    CHECK(p.rows() == kRows);
    p.press(@"\x1B");
    CHECK_EQ(text(p.field.stringValue), "");
    CHECK(p.rows().empty());
    CHECK_EQ(text([defaults() stringForKey:kQuery]), "a");

    bool raised = false;                                           // a dead key has no characters
    @try { p.press(@""); } @catch (NSException*) { raised = true; }
    CHECK(raised);
}

TEST(doubleClickPlays) {
    Panel p(@"a");
    run();
    p.select(0);
    CHECK(p.table.target == p.controller);
    [NSApp sendAction:p.table.doubleAction to:p.table.target from:p.table];
    CHECK(world->cloud.metadata->get("soundcloud://dj-one/alpha").has_value());   // before foobar2000 asks for it
    run();
    CHECK_EQ(world->http->waiting(), 1);                           // and its picture is on the way
    auto* pm = playlist_manager::get();
    auto& asked = playlist_incoming_item_filter_v2::get()->asked;
    CHECK(asked.at(0).urls == Texts{"soundcloud://dj-one/alpha"});
    pm->playlists[0].push_back("later");                           // the place is the end as it was
    asked.at(0).notify->on_completion({{"alpha", "more"}});
    CHECK(pm->playlists[0] == (Texts{"old", "alpha", "more", "later"}));
    CHECK_EQ(pm->played, "alpha");

    pm->played.clear();
    asked.at(0).notify->on_completion({});
    asked.at(0).notify->on_aborted();
    CHECK(pm->played.empty());
    pm->playlists.clear();                                         // removed meanwhile
    asked.at(0).notify->on_completion({{"alpha"}});
    CHECK(pm->playlists.empty());
}

TEST(addsWithoutAnActivePlaylist) {
    Panel p(@"a");
    run();
    p.select(0);
    auto* pm = playlist_manager::get();
    pm->active = pfc::infinite_size;
    pm->playlists = {{"x"}, {}};
    p.press(@"\r");
    CHECK_EQ(pm->active, 0);
    CHECK_EQ(pm->playlists.size(), 2);
    pm->active = pfc::infinite_size;
    pm->playlists.clear();
    p.press(@"\r");
    CHECK_EQ(pm->active, 0);
    CHECK_EQ(pm->playlists.size(), 1);
}

TEST(drag) {
    Panel p(@"a");
    run();
    ConsoleLine::all.clear();
    const id<NSTableViewDataSource> source = (id<NSTableViewDataSource>)p.controller;
    NSPasteboardItem* item = (NSPasteboardItem*)[source tableView:p.table pasteboardWriterForRow:1];
    CHECK_EQ(text([item stringForType:NSPasteboardTypeURL]), "soundcloud://dj-two/beta");
    CHECK_EQ(text([item stringForType:NSPasteboardTypeString]), "soundcloud://dj-two/beta");
    CHECK_EQ(item.types.count, 2);
    NSDraggingSession* none = nil;
    for (const auto where : {NSDraggingContextWithinApplication, NSDraggingContextOutsideApplication})
        CHECK([(id<NSDraggingSource>)p.table draggingSession:none sourceOperationMaskForDraggingContext:where] == NSDragOperationCopy);
    CHECK(world->cloud.metadata->get("soundcloud://dj-two/beta").has_value());
    CHECK([source tableView:p.table pasteboardWriterForRow:2] == nil);
    CHECK([source tableView:p.table pasteboardWriterForRow:-1] == nil);
    CHECK(ConsoleLine::all == (Texts{
        "[CloudBrowser] pasteboardWriterForRow:1", "[CloudBrowser] urlString: soundcloud://dj-two/beta",
        "[CloudBrowser] returning pasteboard item with URL: soundcloud://dj-two/beta",
        "[CloudBrowser] pasteboardWriterForRow:2", "[CloudBrowser] row out of bounds",
        "[CloudBrowser] pasteboardWriterForRow:-1", "[CloudBrowser] row out of bounds"}));
}

// Every picture is 2 by 3 pixels.
static void answerPictures() {
    NSBitmapImageRep* pixel = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil pixelsWide:2 pixelsHigh:3 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
                                                                         isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSData* png = [pixel representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    const std::string bytes((const char*)png.bytes, png.length);
    world->http->setAnswer([bytes](const jl::HttpRequest&) { return jl::FakeHttp::text(200, bytes); });
}
static bool shows(NSImageView* view) {
    NSDate* end = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!view.image && end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    return view.image != nil;
}

TEST(pictures) {
    Panel p(@"a");
    run();
    answerPictures();
    CHECK(p.cell(0, 1).imageView.image == nil);
    CHECK_EQ(world->http->waiting(), 0);
    NSImageView* view = p.cell(0, 0).imageView;
    run();
    CHECK_EQ(world->http->requests().back().url, "https://img.example/alpha.png");
    world->http->deliverAll();
    run();
    CHECK(shows(view) && NSEqualSizes(view.image.size, NSMakeSize(2, 3)));
    CHECK(p.cell(1, 2) == nil && p.cell(0, -1) == nil);
}

TEST(pictureOfAnotherRow) {
    Panel p(@"a");
    run();
    answerPictures();
    spare = p.cell(0, 0);
    NSImageView* view = spare.imageView;
    view.image = [[NSImage alloc] initWithSize:NSMakeSize(9, 9)];
    CHECK(p.cell(0, 1) == spare);                                  // the second row has no picture
    CHECK(view.image == nil);
    run();
    world->http->deliverAll();
    run();
    CHECK(shows(view));                                            // the first row's, which comes too late
    spare = nil;
}

TEST(layout) {
    Panel p;
    NSView* root = p.controller.view;
    CHECK(NSEqualRects(root.frame, NSMakeRect(0, 0, 300, 400)));
    [root layoutSubtreeIfNeeded];
    const auto box = [&](NSView* v) {                              // y down
        const NSRect r = [v alignmentRectForFrame:v.frame];
        return NSStringFromRect(NSMakeRect(NSMinX(r), 400 - NSMaxY(r), NSWidth(r), NSHeight(r))).UTF8String;
    };
    CHECK_EQ(std::string(box(p.sites)), "{{8, 8}, {284, 24}}");
    CHECK_EQ(std::string(box(p.field)), "{{8, 40}, {206, 24}}");
    CHECK_EQ(NSWidth([p.button alignmentRectForFrame:p.button.frame]), 70);
    CHECK_EQ(NSMaxX([p.button alignmentRectForFrame:p.button.frame]), 292);
    CHECK_EQ(std::string(box(p.spinner)), "{{194, 44}, {16, 16}}");
    CHECK_EQ(std::string(box(p.scroller)), "{{0, 68}, {300, 308}}");
    CHECK_EQ(std::string(box(p.status)), "{{8, 380}, {284, 16}}");
    CHECK_EQ(p.table.rowHeight, 44);
    const auto widths = [&](NSUInteger i) { NSTableColumn* c = p.table.tableColumns[i]; return std::vector<double>{c.minWidth, c.width, c.maxWidth}; };
    CHECK(widths(0) == (std::vector<double>{48, 48, 48}));
    CHECK_EQ(widths(1).at(0), 100);
    CHECK(widths(2) == (std::vector<double>{60, 60, 60}));

    Panel found(@"a");
    run();
    NSTableCellView* cell = found.cell(0, 0);
    cell.frame = NSMakeRect(0, 0, 48, 44);
    [cell layoutSubtreeIfNeeded];
    CHECK(NSEqualRects([cell.imageView alignmentRectForFrame:cell.imageView.frame], NSMakeRect(4, 2, 40, 40)));
    CHECK_EQ(cell.imageView.layer.cornerRadius, 4);
    CHECK(found.cell(2, 0).textField.alignment == NSTextAlignmentRight);
}
