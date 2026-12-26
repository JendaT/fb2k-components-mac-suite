//
//  BrowserTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/fb2k/tests/BrowserScenarios.h on the browser
//  panel itself, in a window that is never shown. The sign-in, the user
//  defaults, the clipboard, the pictures and the network are stand-ins. Then
//  where the panel's parts are. With two paths the program writes the recorded
//  texts there instead of comparing with them.
//

#include "../src/fb2k_sdk.h"
#include "tidal/fb2k/tests/BrowserRig.h"
#include "../../../shared/UIStyles.h"
#include "../../../shared/mac/Bridge.h"
#import "../src/API/TidalAPI.h"
#import "../src/API/TidalAPITesting.h"
#import "../src/Services/TidalAuthService.h"
#import "../src/Services/TidalSharedServices.h"
#import "../src/UI/TidalAlbumArtCache.h"
#import "../src/UI/TidalBrowserController.h"
#include "TestHarness.h"
#include <objc/runtime.h>
#include <mach/mach_time.h>

using namespace jl::tidal;
using namespace jl::tidal::browsing;
using jl::Millis;
using jl::ns;
using jl::str;

#pragma mark - Stand-ins

static double g_now = 0;  // seconds, of the timers below

NSNotificationName const JLTidalAuthStateDidChangeNotification = @"JLTidalAuthStateDidChange";

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
@implementation JLTidalAuthService
@dynamic state, userCode, verificationURL, errorMessage, authenticated, lastRefreshWasTerminal, lastRefreshAttempt, lastRefreshError,
    browserSignInPending, browserExchangeInFlight, browserSignInMessage;
+ (instancetype)shared {
    static JLTidalAuthService *const service = [[JLTidalAuthService alloc] init];
    return service;
}
- (BOOL)hasSession { return browsing::hasSession(); }
- (JLTidalSession *)session {
    const auto session = browsing::api().session();
    return session ? [[JLTidalSession alloc] initWithCore:*session] : nil;
}
@end
#pragma clang diagnostic pop

const TidalServices &tidal::sharedServices() { return browsing::services(); }

@interface BrowserDefaults : NSUserDefaults
@property (nonatomic) NSMutableDictionary<NSString *, id> *values;
@end
@implementation BrowserDefaults
- (BOOL)isOwn:(NSString *)key { return [key hasPrefix:@"JLTidal"]; }
- (id)objectForKey:(NSString *)key { return [self isOwn:key] ? self.values[key] : [super objectForKey:key]; }
- (NSInteger)integerForKey:(NSString *)key { return [self isOwn:key] ? [self.values[key] integerValue] : [super integerForKey:key]; }
- (NSString *)stringForKey:(NSString *)key { return [self isOwn:key] ? self.values[key] : [super stringForKey:key]; }
- (void)setObject:(id)value forKey:(NSString *)key { if ([self isOwn:key]) self.values[key] = value; }
- (void)setInteger:(NSInteger)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
@end
static BrowserDefaults *g_defaults;

struct Later {
    double due;
    dispatch_block_t block;
};
static std::vector<Later> g_later;
// In place of the system's.
extern "C" void dispatch_after(dispatch_time_t when, dispatch_queue_t, dispatch_block_t block) {
    // It counts in the clock's own ticks.
    mach_timebase_info_data_t tick;
    mach_timebase_info(&tick);
    const double seconds = static_cast<double>(when - dispatch_time(DISPATCH_TIME_NOW, 0)) * tick.numer / tick.denom / NSEC_PER_SEC;
    g_later.push_back({g_now + std::round(seconds * 100) / 100, [block copy]});
}

static NSInteger g_clickedRow = -1;
static NSPasteboard *g_pasteboard;
static std::string g_askedPicture;
static char g_width;  // key of a column's first width

static void replace(Class c, SEL selector, BOOL isClassMethod, id block) {
    Method method = isClassMethod ? class_getClassMethod(c, selector) : class_getInstanceMethod(c, selector);
    method_setImplementation(method, imp_implementationWithBlock(block));
}
static void replaceSystem() {
    static JLTidalAPI *const shared = [[JLTidalAPI alloc] initWithSessionConfiguration:[NSURLSessionConfiguration ephemeralSessionConfiguration]];
    const Ivar client = class_getInstanceVariable([JLTidalAPI class], "_client");
    auto *place = reinterpret_cast<std::unique_ptr<const ApiClient> *>(static_cast<char *>((__bridge void *)shared) + ivar_getOffset(client));
    *place = std::make_unique<const ApiClient>(browsing::api());
    replace([JLTidalAPI class], @selector(shared), YES, ^(id) { return shared; });

    g_defaults = [[BrowserDefaults alloc] initWithSuiteName:nil];
    replace([NSUserDefaults class], @selector(standardUserDefaults), YES, ^(id) { return g_defaults; });
    g_pasteboard = [NSPasteboard pasteboardWithUniqueName];
    replace([NSPasteboard class], @selector(generalPasteboard), YES, ^(id) { return g_pasteboard; });
    replace([NSTableView class], @selector(clickedRow), NO, ^NSInteger(id) { return g_clickedRow; });

    // The table changes the width of a column that it has.
    const Method add = class_getInstanceMethod([NSTableView class], @selector(addTableColumn:));
    const auto original = reinterpret_cast<void (*)(id, SEL, NSTableColumn *)>(method_getImplementation(add));
    replace([NSTableView class], @selector(addTableColumn:), NO, ^(id table, NSTableColumn *column) {
        objc_setAssociatedObject(column, &g_width, @(column.width), OBJC_ASSOCIATION_RETAIN);
        original(table, @selector(addTableColumn:), column);
    });

    // No picture is there, and what is asked for shows with the cell.
    replace([JLTidalAlbumArtCache class], @selector(cachedImageForCoverID:size:), NO, ^NSImage *(id, NSString *, NSInteger) { return nil; });
    replace([JLTidalAlbumArtCache class], @selector(loadImageForCoverID:size:kind:completion:), NO,
            ^(id, NSString *, NSInteger size, JLTidalArtKind kind, void (^)(NSImage *)) {
        static constexpr const char *kKinds[] = {"album", "artist", "playlist"};
        g_askedPicture = std::to_string(size) + " " + kKinds[kind];
    });
}

#pragma mark - The panel

static const char *toneOf(NSColor *color) {
    if ([color isEqual:NSColor.labelColor]) return "text";
    if ([color isEqual:NSColor.secondaryLabelColor]) return "secondary";
    if ([color isEqual:NSColor.systemOrangeColor]) return "orange";
    if ([color isEqual:NSColor.systemGreenColor]) return "green";
    return "another colour";
}
static const char *fontOf(NSFont *font) {
    if ([font isEqual:fb2k_ui::rowFont()]) return "row";
    if ([font isEqual:fb2k_ui::monospacedDigitFont()]) return "digits";
    if ([font isEqual:fb2k_ui::statusBarFont()]) return "small";
    return "another font";
}

struct MacRig final : Rig {
    JLTidalBrowserController *controller = nil;
    NSWindow *window = nil;
    double typedAt = 0;

    template <class T = NSView> T *part(const char *name) { return [controller valueForKey:@(name)]; }
    NSTableView *table() { return part<NSTableView>("tableView"); }

    void open() override {
        controller = [[JLTidalBrowserController alloc] init];
        window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        window.contentView = controller.view;
        [window layoutIfNeeded];
    }
    void close() override {
        @autoreleasepool {
            [window makeFirstResponder:nil];
            window.contentView = [[NSView alloc] init];
            window = nil;
            controller = nil;
        }
        g_clickedRow = -1;
        run();
    }

    void press(NSSegmentedControl *control, NSInteger segment) {
        control.selectedSegment = segment;
        [control sendAction:control.action to:control.target];
    }
    void press(NSButton *button) {
        if (button.isEnabled) [button sendAction:button.action to:button.target];
    }
    void choosePanel(PanelMode mode) override { press(part<NSSegmentedControl>("panelModeControl"), static_cast<NSInteger>(mode)); }
    void chooseType(SearchType type) override { press(part<NSSegmentedControl>("searchTypeControl"), static_cast<NSInteger>(type)); }
    void chooseSection(LibrarySection section) override { press(part<NSSegmentedControl>("librarySectionControl"), static_cast<NSInteger>(section)); }
    void type(const std::string &text) override {
        NSSearchField *const field = part<NSSearchField>("searchField");
        if (!isTyping()) [window makeFirstResponder:field];
        field.currentEditor.string = ns(text);
        typedAt = g_now;
        [controller controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
    }
    void endTyping(bool isEnter) override {
        // The field's own editing goes on after Enter, as it does in the program.
        NSDictionary *const info = @{@"NSTextMovement": @(isEnter ? NSTextMovementReturn : NSTextMovementOther)};
        if (!isEnter) return (void)[window makeFirstResponder:nil];
        [controller controlTextDidEndEditing:[NSNotification notificationWithName:NSControlTextDidEndEditingNotification object:part("searchField") userInfo:info]];
    }
    bool isTyping() override {
        NSText *const editor = part<NSSearchField>("searchField").currentEditor;
        return editor && window.firstResponder == editor;
    }
    void select(const std::vector<int> &rows) override {
        NSMutableIndexSet *const all = [NSMutableIndexSet indexSet];
        for (const int row : rows) [all addIndex:static_cast<NSUInteger>(row)];
        [table() selectRowIndexes:all byExtendingSelection:NO];
    }
    void doubleClick(int row) override {
        g_clickedRow = row;
        [table() sendAction:table().doubleAction to:table().target];
        g_clickedRow = -1;
    }
    void back() override { press(part<NSButton>("backButton")); }
    void parent() override { press(part<NSButton>("breadcrumbParentButton")); }
    void sync(bool isPull) override { press(part<NSButton>(isPull ? "syncPullButton" : "syncPushButton")); }
    void scrollTo(int row) override {
        NSClipView *const clip = part<NSScrollView>("scrollView").contentView;
        const CGFloat end = table().frame.size.height - clip.bounds.size.height;
        [clip scrollToPoint:NSMakePoint(0, row < 0 ? std::max(end, -clip.contentInsets.top) : row * 46.0)];
    }

    NSMenu *openMenu(int row) {
        g_clickedRow = row;
        NSMenu *const menu = table().menu;
        for (NSMenuItem *item in menu.itemArray) {
            // One with a submenu is always on: the system doesn't ask.
            if (item.action && !item.submenu) item.enabled = [(id<NSMenuItemValidation>)controller validateMenuItem:item];
            for (NSMenuItem *child in item.submenu.itemArray) child.enabled = [(id<NSMenuItemValidation>)controller validateMenuItem:child];
        }
        return menu;
    }
    static void write(NSMenu *menu, const std::string &indent, std::vector<std::string> &out) {
        for (NSMenuItem *item in menu.itemArray) {
            out.push_back(indent + (item.isSeparatorItem ? "-" : str(item.title) + (item.isEnabled ? "" : " (off)")));
            if (item.submenu) write(item.submenu, indent + "  ", out);
        }
    }
    std::vector<std::string> menu(int row) override {
        std::vector<std::string> out;
        write(openMenu(row), "", out);
        g_clickedRow = -1;
        return out;
    }
    static NSMenuItem *find(NSMenu *menu, NSString *title) {
        for (NSMenuItem *item in menu.itemArray) {
            if ([item.title isEqual:title]) return item;
            if (NSMenuItem *const below = find(item.submenu, title)) return below;
        }
        return nil;
    }
    void choose(int row, const std::string &title) override {
        NSMenuItem *const item = find(openMenu(row), ns(title));
        if (!item.isEnabled) line("!! can't be chosen");
        else [NSApp sendAction:item.action to:item.target ?: controller from:item];
        g_clickedRow = -1;
    }
    DragRead drag(const std::vector<int> &rows) override {
        NSMutableIndexSet *const all = [NSMutableIndexSet indexSet];
        std::vector<NSPasteboardItem *> items;
        for (const int row : rows) {
            [all addIndex:static_cast<NSUInteger>(row)];
            items.push_back((NSPasteboardItem *)[controller tableView:table() pasteboardWriterForRow:row]);
        }
        [controller tableView:table() draggingSession:(NSDraggingSession *_Nonnull)[[NSObject alloc] init] willBeginAtPoint:NSZeroPoint forRowIndexes:all];
        DragRead out;
        for (NSPasteboardItem *item : items) {
            if (!item) {
                out.items.push_back("nothing");
                continue;
            }
            std::string said;
            for (NSPasteboardType type : [item.types sortedArrayUsingSelector:@selector(compare:)]) {
                std::string value;
                if ([type isEqual:@"com.foobar2000.tidal.browser.rows"]) {
                    NSSet *const classes = [NSSet setWithObjects:NSDictionary.class, NSArray.class, NSString.class, nil];
                    NSDictionary *const archive = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:[item dataForType:type] error:nil];
                    value = str(archive[@"type"]) + ": " + jl::text::join(jl::strs(archive[@"urls"]), " ");
                } else {
                    value = jl::text::replaceAll(str([item stringForType:type]), "\n", " ");
                }
                said += (said.empty() ? "" : "; ") + str(type) + " = " + value;
            }
            out.items.push_back(said);
        }
        return out;
    }

    void signInChanged() override { [NSNotificationCenter.defaultCenter postNotificationName:JLTidalAuthStateDidChangeNotification object:nil]; }
    void pass(Millis time) override {
        const double end = g_now + static_cast<double>(time.count()) / 1000;
        NSTimer *const timer = controller ? [controller valueForKey:@"searchDebounceTimer"] : nil;
        if (timer.isValid && typedAt + 0.4 <= end + 1e-6) [timer fire];
        g_now = end;
        std::vector<Later> due;
        std::erase_if(g_later, [&](const Later &l) {
            if (l.due > end + 1e-6) return false;
            due.push_back(l);
            return true;
        });
        for (const Later &l : due) l.block();
        run();
    }
    void run() override {
        // Each round also does what the one before it posted.
        for (int i = 0; i < 4; ++i) {
            __block bool isDone = false;
            dispatch_async(dispatch_get_main_queue(), ^{ isDone = true; });
            while (!isDone) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true);
            executor()->runAll();
        }
    }

    NSTableCellView *cell(NSTableColumn *column, NSInteger row) {
        return (NSTableCellView *)[controller tableView:table() viewForTableColumn:column row:row];
    }
    std::vector<std::string> rows(bool isStyled) {
        std::vector<std::string> out;
        const auto count = table().numberOfRows;
        for (NSInteger row = 0; row < count; ++row) {
            // Panel::writeRows shows no more of a long list.
            if (!isStyled && count > 6 && row >= 2 && row + 1 < count) {
                out.push_back("");
                continue;
            }
            std::string said;
            for (NSTableColumn *column in table().tableColumns) {
                g_askedPicture.clear();
                NSTableCellView *const view = cell(column, row);
                if (column != table().tableColumns.firstObject) said += " | ";
                if (!view) said += "(none)";
                else if ([column.identifier isEqual:@"art"]) said += "[" + str(view.imageView.identifier) + "]" + (isStyled ? " {" + g_askedPicture + "}" : "");
                else said += str(view.textField.stringValue) + (isStyled ? std::string(" {") + toneOf(view.textField.textColor) + " " + fontOf(view.textField.font) + "}" : "");
            }
            out.push_back(said);
        }
        return out;
    }
    std::string segments(const char *name) {
        NSSegmentedControl *const control = part<NSSegmentedControl>(name);
        std::string out;
        for (NSInteger i = 0; i < control.segmentCount; ++i) {
            out += (i ? " " : "") + (i == control.selectedSegment ? "[" + str([control labelForSegment:i]) + "]" : str([control labelForSegment:i]));
        }
        return out;
    }

    Look look() override {
        Look out;
        for (NSTableColumn *column in table().tableColumns) {
            out.columns += (out.columns.empty() ? "" : ", ") + str(column.identifier) + " \"" + str(column.title) + "\" " + str([objc_getAssociatedObject(column, &g_width) stringValue]) + "/" +
                           std::to_string((int)column.minWidth) + (column.maxWidth < 10000 ? "/" + std::to_string((int)column.maxWidth) : "");
        }
        out.rows = rows(false);
        out.controls = segments("panelModeControl");
        NSSearchField *const field = part<NSSearchField>("searchField");
        if (!field.isHidden) out.controls += ", \"" + jl::text::replaceAll(str(field.stringValue), "\n", " ") + "\"";
        for (const char *name : {"searchTypeControl", "librarySectionControl"}) {
            if (!part(name).isHidden) out.controls += ", " + segments(name);
        }
        for (const char *name : {"syncPullButton", "syncPushButton"}) {
            if (!part(name).isHidden) out.controls += ", " + str(part<NSButton>(name).title);
        }
        if (!part("navigationBar").isHidden) {
            NSButton *const above = part<NSButton>("breadcrumbParentButton");
            if (above.isHidden != part("breadcrumbSeparator").isHidden) out.trail += "!! ";
            if (!above.isHidden) out.trail += "[" + str(above.title) + "] (" + str(above.toolTip) + ") " + str(part<NSTextField>("breadcrumbSeparator").stringValue) + " ";
            out.trail += "\"" + str(part<NSTextField>("breadcrumbLabel").stringValue) + "\", back (" + str(part("backButton").toolTip) + ")";
        }
        out.status = str(part<NSTextField>("statusLabel").stringValue);
        out.isBusy = !part("loadingSpinner").isHidden;
        out.canSync = part<NSButton>("syncPullButton").isEnabled;
        if (out.canSync != static_cast<bool>(part<NSButton>("syncPushButton").isEnabled)) out.controls += " !! Pull and Push differ";
        std::vector<std::string> selected;
        for (const std::int64_t row : indexes(table().selectedRowIndexes)) selected.push_back(std::to_string(row));
        out.selection = selected.size() > 6 ? std::to_string(selected.size()) + " rows" : jl::text::join(selected, ",");
        NSClipView *const clip = part<NSScrollView>("scrollView").contentView;
        out.topRow = std::max(0, static_cast<int>(std::floor((clip.bounds.origin.y + clip.contentInsets.top) / 46)));
        return out;
    }
    static std::vector<std::int64_t> indexes(NSIndexSet *set) {
        std::vector<std::int64_t> out;
        for (NSUInteger i = set.firstIndex; i != NSNotFound; i = [set indexGreaterThanIndex:i]) out.push_back(static_cast<std::int64_t>(i));
        return out;
    }
    std::vector<std::string> styledRows() override { return rows(true); }
    std::vector<std::string> texts() override {
        std::vector<std::string> out{"\"" + str(part<NSSearchField>("searchField").placeholderString) + "\""};
        for (const char *name : {"panelModeControl", "searchTypeControl", "librarySectionControl"}) out.push_back(segments(name));
        for (const char *name : {"syncPullButton", "syncPushButton"}) out.push_back(str(part<NSButton>(name).title) + " (" + str(part(name).toolTip) + ")");
        return out;
    }

    void setSession(std::optional<Session> session) override { browsing::api().setSession(std::move(session)); }
    void setSaved(std::optional<int> type, std::optional<std::string> query) override {
        g_defaults.values = [NSMutableDictionary dictionary];
        if (type) g_defaults.values[@"JLTidalSearchType"] = @(*type);
        if (query) g_defaults.values[@"JLTidalLastSearch"] = ns(*query);
    }
    std::string saved() override {
        std::string out = "saved:";
        for (NSString *key in [g_defaults.values.allKeys sortedArrayUsingSelector:@selector(compare:)]) out += " " + str(key) + "=" + str([g_defaults.values[key] description]);
        return out;
    }
    std::optional<std::string> takeClipboard() override {
        if (NSString *const text = [g_pasteboard stringForType:NSPasteboardTypeString]) {
            [g_pasteboard clearContents];
            return str(text);
        }
        return std::exchange(clipboard(), std::nullopt);
    }
};

#pragma mark - Where its parts are

/// From the panel's lower left corner. A width that comes from a text is left out.
static std::string layout(MacRig &rig) {
    std::string out;
    const auto say = [&](const std::string &s) { out += "  " + s + "\n"; };
    const auto number = [](double v) { return jl::num::fixed(v, 1); };
    rig.setSession(usualSession());
    rig.setSaved(std::nullopt, std::nullopt);
    rig.open();
    for (const NSSize size : {NSMakeSize(400, 300), NSMakeSize(250, 500)}) {
        [rig.window setContentSize:size];
        [rig.window layoutIfNeeded];
        say(number(size.width) + " x " + number(size.height));
        const std::pair<const char *, bool> parts[] = {{"panelModeControl", false}, {"loadingSpinner", true},  {"searchField", true},       {"searchTypeControl", false},
                                                       {"librarySectionControl", false}, {"syncPushButton", false}, {"navigationBar", true}, {"backButton", true},
                                                       {"scrollView", true},        {"statusLabel", true}};
        for (const auto &[name, hasWidth] : parts) {
            NSView *const part = rig.part(name);
            const NSRect at = [part convertRect:part.bounds toView:rig.controller.view];
            const bool isAtRight = std::string_view(name) == "syncPushButton";
            say(std::string("  ") + name + (isAtRight ? " to " + number(NSMaxX(at)) : " x " + number(at.origin.x)) + " y " + number(at.origin.y) + " h " + number(at.size.height) +
                (hasWidth ? " w " + number(at.size.width) : ""));
        }
        NSView *const pull = rig.part("syncPullButton"), *const push = rig.part("syncPushButton"), *const trail = rig.part("breadcrumbStack"), *const back = rig.part("backButton");
        say("  between Pull and Push " + number(NSMinX(push.frame) - NSMaxX(pull.frame)) + ", back and trail " + number(NSMinX(trail.frame) - NSMaxX(back.frame)));
    }
    NSTableView *const table = rig.table();
    say("rows " + number(table.rowHeight) + ", between " + number(table.intercellSpacing.width) + " x " + number(table.intercellSpacing.height));
    say("trail spacing " + number(rig.part<NSStackView>("breadcrumbStack").spacing));
    catalogue().lists["search TRACKS lamp"] = {songJson({1, "Ember"})};
    rig.type("lamp");
    rig.endTyping(true);
    for (rig.run(); !catalogue().waiting.empty(); rig.run()) BrowserServer::answerOne();
    for (NSInteger i : {0, 1}) {
        NSTableCellView *const cell = rig.cell(table.tableColumns[static_cast<NSUInteger>(i)], 0);
        cell.frame = NSMakeRect(0, 0, 100, 44);
        [cell layoutSubtreeIfNeeded];
        NSView *const inner = i == 0 ? cell.imageView : cell.textField;
        const NSRect at = [inner alignmentRectForFrame:inner.frame];
        say(std::string(i == 0 ? "picture" : "text") + " x " + number(at.origin.x) + " w " + number(at.size.width) + " middle " + number(NSMidY(at)) +
            (i == 0 ? " h " + number(at.size.height) + " round " + number(inner.layer.cornerRadius) : ""));
    }
    rig.close();
    catalogue() = {};
    world().written.clear();
    return out;
}

#pragma mark -

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        beginBrowsing(new service_impl_t<syncing::SyncImports>());
        foobar2000_get_interface(&player::program(), nullptr)->services_init(true);
        replaceSystem();
        beginLog();
        // Never destroyed: what a scenario left running may point to it.
        MacRig &rig = *new MacRig;
        const std::vector<Scenario> all = scenarios();
        if (argc > 2) {
            std::ofstream out(argv[1], std::ios::binary);
            out << "# What the browser panel asks, does and shows, scenario by scenario. See\n# ../../fb2k/tests/BrowserScenarios.h. Recorded, never edited.\n";
            for (const Scenario &scenario : all) {
                @autoreleasepool { out << "== " << scenario.name << "\n" << outcome(rig, scenario); }
            }
            std::ofstream(argv[2], std::ios::binary) << "# Where the parts of the Mac's browser panel are. See Tests/BrowserTests.mm of the Mac\n# component. Recorded, never edited.\n== layout\n"
                                                     << layout(rig);
        } else {
            const auto recorded = player::readRecorded(JL_FIXTURES "/browser_scenarios.txt");
            for (const Scenario &scenario : all) {
                @autoreleasepool {
                    const std::string different = differenceFrom(recorded, rig, scenario);
                    CHECK(different.empty(), "%s", different.c_str());
                }
            }
            CHECK_EQ(recorded.size(), all.size(), "every scenario recorded");
            const std::string different = player::firstDifference("layout", layout(rig), player::readRecorded(JL_FIXTURES "/browser_layout.txt").at("layout"));
            CHECK(different.empty(), "%s", different.c_str());
        }
        setLogBackend(nullptr);
        fflush(stdout);
    }
    return testHarnessFinish("Browser");
}
