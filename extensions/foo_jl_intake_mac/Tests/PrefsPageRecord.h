//
//  PrefsPageRecord.h
//  foo_jl_intake_mac
//
//  The Tools > Intake page as its views show it, against a recorded file
//  (core/intake/tests/fixtures/prefs-page.txt): the real controller in a
//  world of invented settings, files, links and answers, driven through its
//  controls and their delegates.
//
//  A block is a scenario. The first has every view of the page, one line
//  each: its place (card, then the index in each view around it), its kind
//  and what it shows; in a card's stack also the gap below. The others have
//  the lines that the scenario changed, then what the page did, in order:
//  the settings written, the notifications, the calls.
//
//  Positions are left out, since text heights differ between systems.
//  INTAKE_PREFS_FRAMES=<file> writes them, for a comparison on one system.
//

#pragma once

#import <AppKit/AppKit.h>
#import <objc/runtime.h>

#include <functional>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "common/Settings.h"
#include "intake/IntakeCliChoice.h"
#include "intake/IntakeDoctor.h"
#include "intake/IntakeLoadPolicy.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeMountAliases.h"
#include "intake/IntakeSettings.h"
#include "intake/IntakeTint.h"
#include "intake/IntakeSetupController.h"
#include "intake/IntakeWatchSet.h"

namespace prefs_record {
using namespace jl::intake;

inline const std::string kHome = "/Users/x";

struct DoctorAnswer {
    std::vector<DoctorFinding> findings;
    std::string error, notRun;
};

// What the page finds around it, and what it did there.
struct World {
    std::vector<std::string> events;
    std::shared_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    LoaderStatus status;
    BundledCli bundled{"/bundle/intake", "0.6.0"};
    std::vector<std::string> environment = {"HOME=" + kHome};
    std::map<std::string, PathCheck> files = {{"/bundle/intake", PathCheck::Ok}};  // the others are Missing
    std::set<std::string> entries;
    std::vector<MountEntry> mounts;
    std::map<std::string, std::string> links;
    bool busy = false;
    std::string busyText;
    std::string setupRefusal;  // "": the sheet opens
    std::vector<std::function<void(bool ok, const std::string &line)>> tests;
    std::vector<std::function<void(const LoaderStatus &)>> reloads;
    std::vector<std::function<void(const DoctorAnswer &)>> doctors;

    // Everything that is under way, but not what waits for a time.
    std::function<void()> settle;
    std::function<void(double seconds)> wait;

    World() {
        mounts.push_back({"/", "/dev/disk1", "apfs", true});
        mounts.push_back({"/Volumes/tunes", "//x@nas/tunes", "smbfs", false});
    }
    void did(const std::string &what) { events.push_back(what); }
    PathCheck check(const std::string &path) const {
        if (path.empty()) return PathCheck::Empty;
        if (path[0] != '/') return PathCheck::NotAbsolute;
        const auto i = files.find(path);
        return i == files.end() ? PathCheck::Missing : i->second;
    }
    bool ok(const std::string &path) const { return check(path) == PathCheck::Ok; }
    LinkCheck readLink(const std::string &path, std::string &target) const {
        const auto i = links.find(path);
        if (i != links.end()) {
            target = i->second;
            return LinkCheck::Link;
        }
        return entries.count(path) || path == "/Users" || path == kHome ? LinkCheck::NotLink : LinkCheck::Missing;
    }
    bool openSetup(SetupMode mode, const SetupDefaults &defaults, std::string *why) {
        did(std::string("setup ") + (mode == SetupMode::Full ? "full" : "maps") + " \"" + defaults.rulesDir + "\"");
        if (setupRefusal.empty()) return true;
        if (why) *why = setupRefusal;
        return false;
    }

    void setInt(const char *key, std::int64_t value) { store->setInt(config::storedKey(key), value); }
    void setString(const char *key, const std::string &value) { store->setString(config::storedKey(key), value); }
};
inline World *g_world = nullptr;

// The world's settings as the page gets them: each write is an event.
class WatchedSettings final : public jl::SettingsStore {
public:
    std::int64_t getInt(const std::string &key, std::int64_t fallback) override { return in().getInt(key, fallback); }
    double getFloat(const std::string &key, double fallback) override { return in().getFloat(key, fallback); }
    bool getBool(const std::string &key, bool fallback) override { return in().getBool(key, fallback); }
    std::string getString(const std::string &key, const std::string &fallback) override {
        return in().getString(key, fallback);
    }
    jl::Bytes getBlob(const std::string &key) override { return in().getBlob(key); }
    void setInt(const std::string &key, std::int64_t v) override {
        g_world->did("write " + key + " = " + std::to_string(v));
        in().setInt(key, v);
    }
    void setFloat(const std::string &key, double v) override {
        g_world->did("write " + key + " as a float");
        in().setFloat(key, v);
    }
    void setBool(const std::string &key, bool v) override { setInt(key, v ? 1 : 0); }
    void setString(const std::string &key, const std::string &v) override {
        g_world->did("write " + key + " = \"" + v + "\"");
        in().setString(key, v);
    }
    void setBlob(const std::string &key, jl::ByteView v) override {
        g_world->did("write " + key + " as bytes");
        in().setBlob(key, v);
    }
    void erase(const std::string &key) override {
        g_world->did("erase " + key);
        in().erase(key);
    }
    std::vector<std::string> keys(const std::string &prefix) override { return in().keys(prefix); }
    void transaction(const std::function<void()> &body) override { body(); }
    void flush() override {}
    Presence presence(const std::string &key) override { return in().presence(key); }

private:
    static jl::SettingsStore &in() { return *g_world->store; }
};
inline WatchedSettings &watchedSettings() {
    static auto *settings = new WatchedSettings;
    return *settings;
}

inline std::string utf8(NSString *s) {
    const char *c = s.UTF8String;
    return c ? c : "";
}
inline std::string inQuotes(NSString *s) {
    std::string out = "\"";
    for (const char c : utf8(s)) out += c == '\n' ? std::string("\\n") : std::string(1, c);
    return out + "\"";
}
}  // namespace prefs_record

// --- what would show on the screen -------------------------------------------

// Stands in for the open panel, and answers at once.
@interface PrefsRecordPanel : NSObject
@property (nonatomic) BOOL canChooseFiles, canChooseDirectories, canCreateDirectories, allowsMultipleSelection, showsHiddenFiles;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSURL *directoryURL;
@property (nonatomic, readonly) NSURL *URL;
@end
static NSURL *g_chosen = nil;  // nil: Cancel
@implementation PrefsRecordPanel
- (instancetype)init {
    self = [super init];
    _canCreateDirectories = YES;
    return self;
}
- (NSURL *)URL {
    return g_chosen;
}
- (NSArray<NSURL *> *)URLs {
    return g_chosen ? @[ g_chosen ] : @[];
}
- (NSModalResponse)answer:(const char *)how {
    std::string line = std::string("panel, ") + how + (_canChooseFiles ? ", files" : "") +
                       (_canChooseDirectories ? ", folders" : "") + (_canCreateDirectories ? ", may create" : "") +
                       (_allowsMultipleSelection ? ", several" : "") + (_showsHiddenFiles ? ", hidden ones" : "") + ": ";
    line += prefs_record::inQuotes(_message) + " at " + prefs_record::inQuotes(_directoryURL.path);
    prefs_record::g_world->did(line);
    return g_chosen ? NSModalResponseOK : NSModalResponseCancel;
}
- (NSModalResponse)runModal {
    return [self answer:"by itself"];
}
- (void)beginSheetModalForWindow:(NSWindow *)window completionHandler:(void (^)(NSModalResponse))handler {
    handler([self answer:"on the window"]);
}
@end

namespace prefs_record {

inline void takeOverTheScreen() {
    method_setImplementation(class_getClassMethod([NSOpenPanel class], @selector(openPanel)),
                             imp_implementationWithBlock(^(id) { return [[PrefsRecordPanel alloc] init]; }));
    method_setImplementation(
        class_getInstanceMethod([NSWorkspace class], @selector(activateFileViewerSelectingURLs:)),
        imp_implementationWithBlock(^(id, NSArray<NSURL *> *urls) {
            for (NSURL *url in urls) g_world->did("reveal " + inQuotes(url.path));
        }));
}

// --- the lines of a page -------------------------------------------------------

inline std::string number(double v) {
    char text[32];
    snprintf(text, sizeof text, "%g", v);
    return text;
}

inline std::string colourName(NSColor *c) {
    if (c == nil) return "none";
    const std::pair<const char *, NSColor *> known[] = {
        {"label", NSColor.labelColor},       {"secondary", NSColor.secondaryLabelColor},
        {"green", NSColor.systemGreenColor}, {"orange", NSColor.systemOrangeColor},
        {"red", NSColor.systemRedColor},     {"text", NSColor.textColor},
        {"control", NSColor.controlTextColor},
    };
    for (const auto &[name, colour] : known)
        if ([c isEqual:colour]) return name;
    NSColor *rgb = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (rgb == nil) return "other";
    for (const auto &[name, colour] : known) {
        NSColor *k = [colour colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        const CGFloat gap = fabs(k.redComponent - rgb.redComponent) + fabs(k.greenComponent - rgb.greenComponent) +
                            fabs(k.blueComponent - rgb.blueComponent);
        if (gap < 0.004) return std::string(name) + " at " + number(round(rgb.alphaComponent * 1000) / 1000);
    }
    return rgbaHex(packRgba(rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent));
}

inline std::string fontName(NSFont *f) {
    NSDictionary *traits = [f.fontDescriptor objectForKey:NSFontTraitsAttribute];
    const double weight = [traits[NSFontWeightTrait] doubleValue];
    return number(f.pointSize) + (weight > 0.25 ? " semibold" : weight > 0.1 ? " medium" : "");
}

inline std::string runs(NSAttributedString *s) {
    __block std::string out;
    __block int count = 0;
    [s enumerateAttributesInRange:NSMakeRange(0, s.length)
                          options:0
                       usingBlock:^(NSDictionary *a, NSRange range, BOOL *) {
                           count++;
                           out += " [" + colourName(a[NSForegroundColorAttributeName]) + " " +
                                  fontName(a[NSFontAttributeName]) + " " +
                                  inQuotes([s.string substringWithRange:range]) + "]";
                       }];
    // One run is the label's own font and colour, but for a title's.
    return count > 1 || (s.length > 0 && [s attribute:NSKernAttributeName atIndex:0 effectiveRange:nullptr]) ? " runs" + out : "";
}

inline std::string marks(NSTextView *t) {
    std::string out;
    const NSUInteger length = t.string.length;
    for (NSUInteger at = 0; at < length;) {
        NSRange range = NSMakeRange(at, 1);
        NSColor *c = [t.layoutManager temporaryAttribute:NSBackgroundColorAttributeName
                                        atCharacterIndex:at
                                   longestEffectiveRange:&range
                                                 inRange:NSMakeRange(0, length)];
        if (c != nil) out += " mark " + colourName(c) + " " + inQuotes([t.string substringWithRange:range]);
        at = NSMaxRange(range);
    }
    return out;
}

inline std::string describe(NSView *view) {
    std::string s;
    const auto state = [](NSButton *b) { return b.state == NSControlStateValueOn ? " on" : " off"; };
    if ([view isKindOfClass:[NSPopUpButton class]]) {
        NSPopUpButton *p = (NSPopUpButton *)view;
        s = "popup " + std::to_string(p.indexOfSelectedItem) + " of";
        for (NSString *title in p.itemTitles) s += " " + inQuotes(title);
    } else if ([view isKindOfClass:[NSButton class]]) {
        NSButton *b = (NSButton *)view;
        s = "button " + inQuotes(b.title) + state(b) + " " + fontName(b.font) + (b.bordered ? "" : " plain");
    } else if ([view isKindOfClass:[NSColorWell class]]) {
        s = "well " + colourName(((NSColorWell *)view).color);
    } else if ([view isKindOfClass:[NSTextField class]]) {
        NSTextField *f = (NSTextField *)view;
        s = std::string(f.editable ? "field " : "label ") + inQuotes(f.stringValue) + " " + fontName(f.font) + " " +
            colourName(f.textColor) + (f.selectable ? " select" : "") + " break " + std::to_string(f.lineBreakMode);
        if (f.placeholderString.length) s += " empty " + inQuotes(f.placeholderString);
        s += runs(f.attributedStringValue);
    } else if ([view isKindOfClass:[NSTextView class]]) {
        NSTextView *t = (NSTextView *)view;
        s = "text " + inQuotes(t.string) + " " + fontName(t.font) + " " + colourName(t.textColor) + marks(t);
    } else if ([view isKindOfClass:[NSTableView class]]) {
        NSTableView *t = (NSTableView *)view;
        s = "table row " + number(t.rowHeight);
        for (NSTableColumn *c in t.tableColumns)
            s += " " + inQuotes(c.identifier) + " " + inQuotes(c.title) + " " + number(c.minWidth);
    } else if ([view isKindOfClass:[NSProgressIndicator class]]) {
        s = "spinner";
    } else if ([view isKindOfClass:[NSStackView class]]) {
        NSStackView *stack = (NSStackView *)view;
        s = stack.orientation == NSUserInterfaceLayoutOrientationVertical
                ? "stack"
                : "row by " + std::to_string(stack.alignment) + " " + number(stack.spacing);
    } else if ([view isKindOfClass:[NSScrollView class]]) {
        s = "scroll";
    } else if ([view isKindOfClass:[NSBox class]]) {
        s = "card";
    } else {
        s = "view";
    }
    if ([view isKindOfClass:[NSControl class]]) {
        NSControl *c = (NSControl *)view;
        if (!c.enabled) s += " disabled";
    }
    if (view.hidden) s += " hidden";
    if (view.toolTip.length) s += " tip " + inQuotes(view.toolTip);
    NSString *label = view.accessibilityLabel, *help = view.accessibilityHelp;
    if (label.length) s += " name " + inQuotes(label);
    if (help.length && ![help isEqualToString:view.toolTip]) s += " help " + inQuotes(help);
    return s;
}

using Lines = std::vector<std::pair<std::string, std::string>>;  // the place, what is there

inline void addLines(NSView *view, const std::string &place, Lines &out, bool frames, NSView *page) {
    if ([view isKindOfClass:[NSScroller class]]) return;
    std::string line = describe(view);
    if ([view.superview isKindOfClass:[NSStackView class]]) {
        const CGFloat gap = [(NSStackView *)view.superview customSpacingAfterView:view];
        if (gap != NSStackViewSpacingUseDefault) line += " gap " + number(gap);
    }
    if (frames) {
        if ([view isKindOfClass:[NSButton class]]) line += " bezel " + std::to_string(((NSButton *)view).bezelStyle);
        const NSRect f = [page convertRect:view.bounds fromView:view];
        line += " at " + number(f.origin.x) + " " + number(f.origin.y) + " " + number(f.size.width) + " " + number(f.size.height);
    }
    out.push_back({place, line});
    if ([view isKindOfClass:[NSTableView class]]) {
        NSTableView *table = (NSTableView *)view;
        for (NSInteger row = 0; row < table.numberOfRows; row++) {
            for (NSTableColumn *column in table.tableColumns) {
                NSView *cell = [table.delegate tableView:table viewForTableColumn:column row:row];
                out.push_back({place + ".row" + std::to_string(row) + "." + utf8(column.identifier), describe(cell)});
            }
        }
        return;
    }
    if ([view isKindOfClass:[NSControl class]] || [view isKindOfClass:[NSTextView class]] ||
        [view isKindOfClass:[NSProgressIndicator class]])
        return;
    NSArray<NSView *> *inside = view.subviews;
    if ([view isKindOfClass:[NSStackView class]]) {
        NSStackView *stack = (NSStackView *)view;
        if (stack.orientation == NSUserInterfaceLayoutOrientationVertical) inside = stack.arrangedSubviews;
        // The order of a row's subviews isn't the one shown.
        else inside = [[stack viewsInGravity:NSStackViewGravityLeading]
                          arrayByAddingObjectsFromArray:[stack viewsInGravity:NSStackViewGravityTrailing]];
    } else if ([view isKindOfClass:[NSScrollView class]]) {
        NSView *document = ((NSScrollView *)view).documentView;
        inside = document ? @[ document ] : @[];
    }
    int i = 0;
    for (NSView *sub in inside) addLines(sub, place + "." + std::to_string(i++), out, frames, page);
}

struct Page {
    World &world;
    NSViewController *controller;
    NSWindow *window = nil;

    NSView *view() const { return ((NSScrollView *)controller.view).documentView; }
    Lines lines(bool frames = false) const {
        Lines out;
        int i = 0;
        for (NSView *sub in view().subviews) addLines(sub, std::to_string(i++), out, frames, view());
        return out;
    }
    NSView *find(NSView *in, NSString *name) const {
        const BOOL control = [in isKindOfClass:[NSControl class]] || [in isKindOfClass:[NSTextView class]];
        if (control && [in.accessibilityLabel isEqualToString:name]) return in;
        for (NSView *sub in in.subviews)
            if (NSView *found = find(sub, name)) return found;
        return nil;
    }
    template <class V> V *get(NSString *name) const {
        NSView *found = find(view(), name);
        if (![found isKindOfClass:[V class]]) {
            world.did("NOT FOUND " + utf8(name));
            return nil;
        }
        return (V *)found;
    }

    void click(NSString *name) const {
        NSControl *c = get<NSControl>(name);
        [NSApp sendAction:c.action to:c.target from:c];
        world.settle();
    }
    void tick(NSString *name, bool on) const {
        get<NSButton>(name).state = on ? NSControlStateValueOn : NSControlStateValueOff;
        click(name);
    }
    // Typed into a field, and Return.
    void enter(NSString *name, NSString *typed) const {
        type(name, typed);
        leave(name);
    }
    void type(NSString *name, NSString *typed) const { get<NSTextField>(name).stringValue = typed; }
    void leave(NSString *name) const {
        NSTextField *f = get<NSTextField>(name);
        [f.delegate controlTextDidEndEditing:[NSNotification notificationWithName:NSControlTextDidEndEditingNotification
                                                                           object:f]];
        world.settle();
    }
    void write(NSString *name, NSString *typed) const {
        NSTextView *t = get<NSTextView>(name);
        t.string = typed;
        [t.delegate textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:t]];
        world.settle();
    }
    void leaveText(NSString *name) const {
        NSTextView *t = get<NSTextView>(name);
        [t.delegate textDidEndEditing:[NSNotification notificationWithName:NSTextDidEndEditingNotification object:t]];
        world.settle();
    }
    void colour(NSString *name, NSColor *c) const {
        NSColorWell *w = get<NSColorWell>([name stringByAppendingString:@" row colour"]);
        w.color = c;
        [NSApp sendAction:w.action to:w.target from:w];
    }
    void appear() const {
        [controller viewWillAppear];
        [controller viewDidAppear];
        world.settle();
    }
    void disappear() const {
        [controller viewWillDisappear];
        [controller viewDidDisappear];
        world.settle();
    }
    void post(NSNotificationName name, id object) const {
        [[NSNotificationCenter defaultCenter] postNotificationName:name object:object];
        world.settle();
    }
    // Between two parts of what a scenario does.
    void mark(const char *what) const { world.did(std::string("-- ") + what); }
};

// --- the scenarios ---------------------------------------------------------------

inline CliVersionInfo cli(const char *version = "0.6.0") {
    CliVersionInfo info;
    info.cli = version;
    info.hasCommands = true;
    info.commands = {"scan", "status", "income", "version", "init", "bootstrap", "doctor"};
    info.hasFeatures = true;
    info.features = {kFeatureBootstrapSafe};
    return info;
}
inline LoaderStatus ready() {
    LoaderStatus s;
    s.state = LoaderState::Ready;
    s.cliVersion = "0.6.0";
    s.cliSource = CliSource::Bundled;
    s.roots = 3;
    s.cliInfo = cli();
    s.incomeOffered = true;
    s.incomeFolders = {{"incoming", kHome + "/Music/incoming", true}, {"shared", "/Volumes/tunes/shared", false}};
    return s;
}
inline LoaderStatus withRulesError(const char *path, bool exists, std::vector<std::string> found) {
    LoaderStatus s = ready();
    s.state = LoaderState::Inert;
    s.error = "no income folders configured";
    CliError e;
    e.code = "E_NO_RULES";
    e.msg = "no income folders configured";
    e.hasPath = true;
    e.path = path;
    e.noRules = NoRulesMembers{exists, std::move(found)};
    s.rulesError = e;
    return s;
}
inline void configure(World &w) {
    w.status = ready();
    w.setInt(config::kUseBundledCli, 1);
    w.setString(config::kRulesDir, "/Volumes/tunes/rules");
    w.files["/Volumes/tunes/rules"] = PathCheck::Ok;
    w.entries = {"/Volumes/tunes/rules/income.yaml", "/Volumes/tunes/rules/genre-map.yaml", "/Volumes/tunes/rules/label-map.yaml"};
}

struct Names {
    NSNotificationName settings, status;
    id flow;  // what the setup sheet posts `settings` with
};
struct Scenario {
    std::string name;
    std::function<void(World &)> before;
    std::function<void(Page &)> act;  // none: the block is what `before` changed on the page
    bool inWindow = false;
};

inline std::vector<Scenario> scenarios(const Names &n) {
    std::vector<Scenario> all;
    const auto add = [&](std::string name, std::function<void(World &)> before, std::function<void(Page &)> act = {},
                         bool inWindow = false) {
        all.push_back({std::move(name), std::move(before), std::move(act), inWindow});
    };
    const auto nothing = [](World &) {};
    NSString *const cliField = @"Intake CLI path", *const bunField = @"bun path", *const rulesField = @"Rules folder";
    NSString *const watched = @"Watched folders, one absolute path per line";
    NSString *const linkList = @"Share links, one absolute symlink path per line";

    // Settings as they are read.
    add("configured", configure);
    add("everything set", [](World &w) {
        configure(w);
        w.setString(config::kCliPath, " /opt/intake/cli.ts\n");
        w.setString(config::kBunPath, "\t/opt/bun ");
        w.setString(config::kWatchFolders, "/a\n/b\n");
        w.setString(config::kShareLinks, "/Users/x/link");
        w.setInt(config::kLogLevel, 2);
        w.setInt(config::kConfirmReject, 0);
        w.setInt(config::kConfirmGc, 0);
        w.setInt(config::kAutoScan, 0);
        w.setInt("tint_new", 0);
        w.setInt("tint_placed", 0x11223344);
        w.setInt("tint_rejected", -5);
        w.files["/opt/intake/cli.ts"] = w.files["/opt/bun"] = PathCheck::Ok;
        w.links["/Users/x/link"] = "/Volumes/tunes/music";
        w.status.cliSource = CliSource::Override;
    });
    add("odd numbers", [](World &w) {
        w.setInt(config::kLogLevel, 7);
        w.setInt(config::kConfirmReject, 5);
        w.setInt(config::kConfirmGc, -1);
        w.setInt(config::kAutoScan, 9);
        w.setInt(config::kUseBundledCli, 3);
    });
    add("a log level below the lowest", [](World &w) { w.setInt(config::kLogLevel, -3); });
    add("text that is not UTF-8", [](World &w) {
        w.setString(config::kCliPath, "/a\xff");
        w.setString(config::kWatchFolders, "/a\n/b\xff");
    });
    const auto marked = [](World &w) { w.setString(config::kRulesDir, "\xEF\xBB\xBF/rules"); };
    add("a byte order mark", marked);
    add("a byte order mark, left alone", marked, [=](Page &p) { p.leave(rulesField); });

    // The lines under the fields.
    add("bundled CLI missing", [](World &w) { w.files.clear(); });
    add("bundled CLI missing but used", [](World &w) {
        w.files.clear();
        w.setInt(config::kUseBundledCli, 1);
    });
    add("bundled CLI missing, a CLI path", [](World &w) {
        w.files = {{"/opt/intake", PathCheck::Ok}};
        w.setInt(config::kUseBundledCli, 1);
        w.setString(config::kCliPath, "/opt/intake");
    });
    add("bundled CLI without a version", [](World &w) {
        w.bundled.version.clear();
        w.setInt(config::kUseBundledCli, 1);
    });
    add("a CLI path that is a program", [](World &w) {
        w.files["/opt/intake"] = PathCheck::Ok;
        w.setString(config::kCliPath, "/opt/intake");
    });
    for (const PathCheck c : {PathCheck::NotAbsolute, PathCheck::Missing, PathCheck::NotFile, PathCheck::NotExecutable,
                              PathCheck::NotReadable}) {
        add(std::string("a CLI path: ") + pathCheckText(c), [c](World &w) {
            w.files["/opt/intake"] = c;
            w.setString(config::kCliPath, "/opt/intake");
        });
    }
    add("a script, no bun", [](World &w) {
        w.files["/opt/cli.ts"] = PathCheck::Ok;
        w.setString(config::kCliPath, "/opt/cli.ts");
    });
    add("a script, bun found", [](World &w) {
        w.files["/opt/cli.ts"] = w.files["/opt/homebrew/bin/bun"] = PathCheck::Ok;
        w.setString(config::kCliPath, "/opt/cli.ts");
    });
    add("a script, a bun that can't run", [](World &w) {
        w.files["/opt/cli.ts"] = w.files["/Users/x/.bun/bin/bun"] = PathCheck::Ok;
        w.setString(config::kCliPath, "/opt/cli.ts");
        w.setString(config::kBunPath, "/opt/bun");
    });
    add("a bun that can't run, no script", [](World &w) { w.setString(config::kBunPath, "bun"); });
    add("a rules folder that isn't one", [](World &w) {
        w.files["/rules"] = PathCheck::NotDirectory;
        w.setString(config::kRulesDir, "/rules");
    });
    add("a rules folder", [](World &w) {
        w.files["/rules"] = PathCheck::Ok;
        w.setString(config::kRulesDir, "/rules");
    });

    // The lists.
    add("watched folders", nothing, [=](Page &p) {
        p.write(watched, @"/a\r\n~/b\r/\n\n  /a/  \n/čaj/🎵\nx");
        p.leaveText(watched);
    });
    add("many bad folders", nothing, [=](Page &p) { p.write(watched, @"a\nb\nc\nd\ne\nf\ng\nh"); });
    add("one more than are listed", nothing, [=](Page &p) { p.write(watched, @"a\nb\nc\nd\ne\nf\ng"); });
    add("folders corrected", [](World &w) { w.setString(config::kWatchFolders, "a\nb"); },
        [=](Page &p) { p.write(watched, @"/a\n/b"); });
    const auto linkWorld = [](World &w) {
        w.links = {{"/Users/x/link", "/Volumes/tunes/music"}, {"/Users/x/local", "/Users/x/Music"}, {"/Users/x/loop", "/Users/x/loop"}};
        w.entries = {"/Users/x/folder", "/Users/x/Music"};
    };
    add("share links", linkWorld, [=](Page &p) {
        p.write(linkList, @"/Users/x/link\n/Users/x/local\n/Users/x/folder\n\n/Users/x/link/\n/\nlink");
        p.leaveText(linkList);
    });
    add("many share links", linkWorld, [=](Page &p) {
        p.write(linkList, @"/Users/x/none\n/Users/x/loop\n/Volumes/tunes/a\n/Users/x/link\n/Users/x/č🎵\n/1\n/2\n/3");
    });
    add("a list left without a change", linkWorld, [=](Page &p) { p.leaveText(linkList); });

    // Edits.
    add("a CLI path typed", [](World &w) { w.files["/opt/intake"] = PathCheck::Ok; }, [=](Page &p) {
        p.enter(cliField, @"  /opt/intake\n");
        p.mark("again");
        p.enter(cliField, @"/opt/intake");
        p.mark("cleared");
        p.enter(cliField, @" ");
    });
    add("all fields at once", nothing, [=](Page &p) {
        p.type(cliField, @" /opt/intake ");
        p.type(bunField, @"/opt/bun");
        p.type(rulesField, @"/rules/");
        p.write(watched, @" /w ");
        p.write(linkList, @"/l\n");
        p.mark("saved");
        p.leave(bunField);
    });
    add("an edit when the page goes away", nothing, [=](Page &p) {
        p.appear();
        p.type(rulesField, @" /rules");
        p.colour(@"Placed", [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:0.5]);
        p.mark("away");
        p.disappear();
        p.world.wait(1);
    });
    add("the switches", nothing, [=](Page &p) {
        p.tick(@"Use the bundled CLI", true);
        p.tick(@"Use the bundled CLI", false);
        p.tick(@"Ask before Delete local copy", false);
        p.tick(@"Ask before Reject", false);
        p.tick(@"Ask before Reject", true);
        p.tick(@"Scan income folders automatically", false);
        for (NSInteger i : {2, 0, 1}) {
            [p.get<NSPopUpButton>(@"Log level") selectItemAtIndex:i];
            p.click(@"Log level");
        }
    });
    add("the bundled CLI turned on", nothing, [=](Page &p) { p.tick(@"Use the bundled CLI", true); });
    add("the user's own CLI shown", nothing, [=](Page &p) { p.click(@"Use another CLI (advanced)"); });
    add("an edit under way in a window", configure, [=](Page &p) {
        p.click(@"Use another CLI (advanced)");
        for (NSString *button in @[ @"Test CLI: run intake version", @"Reload now" ]) {
            [p.window makeFirstResponder:p.get<NSTextField>(cliField)];
            [(NSTextView *)p.window.firstResponder insertText:@" /opt" replacementRange:NSMakeRange(NSNotFound, 0)];
            p.click(button);
            p.world.did([p.window.firstResponder isKindOfClass:[NSText class]] ? "still editing" : "editing ended");
        }
    }, true);

    // Row colours.
    const auto grey = [](double v, double a) { return [NSColor colorWithSRGBRed:v green:v blue:v alpha:a]; };
    add("a colour dragged", nothing, [=](Page &p) {
        p.colour(@"New", grey(0.1, 1));
        p.world.wait(0.1);
        p.colour(@"New", grey(0.2, 1));
        p.colour(@"Placed", grey(0.5, 0.5));
        p.world.wait(0.2);
        p.mark("still waiting");
        p.world.wait(0.3);
    });
    add("the same colour again", nothing, [=](Page &p) {
        p.colour(@"Placed", [NSColor colorWithSRGBRed:0x3F / 255.0 green:0xB9 / 255.0 blue:0x50 / 255.0 alpha:0x38 / 255.0]);
        p.world.wait(1);
    });
    add("a colour without numbers", [](World &w) { w.setInt("tint_new", 0x10203040); }, [=](Page &p) {
        NSColor *pattern = [NSColor colorWithPatternImage:[[NSImage alloc] initWithSize:NSMakeSize(4, 4)]];
        p.colour(@"New", pattern);
        p.colour(@"Placed", grey(0.4, 1));
        p.colour(@"Placed", pattern);
        p.world.wait(1);
    });
    add("a colour that is nothing", nothing, [=](Page &p) {
        p.colour(@"Needs review", grey(0, 0));
        p.world.wait(1);
    });
    add("no tint", nothing, [=](Page &p) {
        p.colour(@"New", grey(0.3, 1));
        p.colour(@"Proposed", grey(0.6, 1));
        p.tick(@"No tint for New rows", true);
        p.world.wait(1);
    });
    add("no tint, and back", nothing, [=](Page &p) {
        p.tick(@"No tint for Rejected rows", true);
        p.tick(@"No tint for Rejected rows", false);
    });
    add("a tint again", [](World &w) { w.setInt("tint_new", 0); }, [=](Page &p) {
        p.tick(@"No tint for New rows", false);
        p.mark("a black one without opacity");
        p.get<NSColorWell>(@"Placed row colour").color = grey(0, 0);
        p.tick(@"No tint for Placed rows", false);
    });
    add("colours reset", [](World &w) {
        w.setInt("tint_new", 0);
        w.setInt("tint_review", 0x01020304);
    }, [=](Page &p) {
        p.colour(@"Placed", grey(0.3, 1));
        p.click(@"Reset the row colours to the defaults");
        p.world.wait(1);
        p.mark("again");
        p.click(@"Reset the row colours to the defaults");
    });

    // The open panels.
    for (const bool window : {false, true}) {
        add(window ? "browsing on a window" : "browsing", nothing, [=](Page &p) {
            g_chosen = nil;
            for (NSString *button in @[ @"Choose the intake CLI", @"Choose bun", @"Choose the rules folder" ]) p.click(button);
            p.mark("chosen");
            g_chosen = [NSURL fileURLWithPath:@"/opt/tools/intake"];
            p.click(@"Choose the intake CLI");
            g_chosen = [NSURL fileURLWithPath:@"/opt/tools/bun"];
            p.click(@"Choose bun");
            g_chosen = [NSURL fileURLWithPath:@"/opt/rules" isDirectory:YES];
            p.click(@"Choose the rules folder");
            p.mark("from there");
            g_chosen = nil;
            for (NSString *button in @[ @"Choose the intake CLI", @"Choose bun", @"Choose the rules folder" ]) p.click(button);
            p.mark("a name alone");
            p.type(cliField, @"intake");
            p.click(@"Choose the intake CLI");
        }, window);
    }

    // Card 2's section.
    add("set up", nothing, [=](Page &p) {
        p.click(@"Intake Set Up");
        p.mark("refused");
        p.world.setupRefusal = "Intake is still starting.";
        p.click(@"Intake Set Up");
        p.mark("with a folder that isn't saved");
        p.type(rulesField, @"/new");
        p.click(@"Intake Set Up");
        p.mark("with a CLI path that isn't saved");
        p.type(cliField, @"/opt/intake");
        p.click(@"Intake Set Up");
    });
    add("build maps", [](World &w) {
        configure(w);
        w.entries = {"/Volumes/tunes/rules/income.yaml"};
    }, [=](Page &p) { p.click(@"Intake Build Maps"); });
    add("show the rules", [](World &w) {
        configure(w);
        w.status = withRulesError("/Volumes/tunes/rules", true, {"income.yaml"});
    }, [=](Page &p) { p.click(@"Intake Show rules in Finder"); });
    add("rules found, no CLI", [](World &w) {
        w.setString(config::kRulesDir, "/rules");
        w.entries = {"/rules/income.yaml"};
    });
    add("no rules in the CLI's folder", [](World &w) {
        configure(w);
        w.setString(config::kRulesDir, "");
        w.status = withRulesError("/Users/x/.config/intake/rules", false, {});
    });
    add("setup busy", configure, [=](Page &p) {
        p.appear();
        p.world.busy = true;
        p.world.busyText = "Building collection maps…";
        p.post(n.status, nil);
    });

    // Requirements.
    add("doctor finds all", configure, [](Page &p) {
        p.world.doctors.back()({{{"bun", DoctorState::Found, "bun", "1.2"}}, "", ""});
    });
    add("doctor finds problems", configure, [](Page &p) {
        p.world.doctors.back()({{{"beets", DoctorState::Missing, "beets", "beets not found."},
                                 {"python", DoctorState::Found, "Python", "3.13"},
                                 {"unar", DoctorState::Problem, "unar", "Too old."}}, "", ""});
    });
    add("doctor fails", configure, [](Page &p) { p.world.doctors.back()({{}, "no answer", ""}); });
    add("doctor not run", configure, [](Page &p) { p.world.doctors.back()({{}, "", kDoctorNotListedText}); });
    add("check again", configure, [](Page &p) {
        p.world.doctors.back()({{}, "no answer", ""});
        p.click(@"Intake Check requirements");
        p.click(@"Intake Check requirements");
        p.mark("an old answer, then the last");
        p.world.doctors[1]({{}, "too late", ""});
        p.world.doctors[2]({{{"bun", DoctorState::Found, "bun", "1.2"}}, "", ""});
    });
    add("when doctor runs", configure, [=](Page &p) {
        p.appear();
        p.mark("a status without news");
        p.post(n.status, nil);
        p.mark("another version");
        p.world.status.cliInfo = cli("0.7.0");
        p.post(n.status, nil);
        p.mark("one that doesn't list it");
        p.world.status.cliInfo.commands.pop_back();
        p.post(n.status, nil);
        p.mark("no answer yet");
        p.world.status.cliInfo = {};
        p.world.status.state = LoaderState::Loading;
        p.post(n.status, nil);
        p.mark("none at all");
        p.world.status.state = LoaderState::Failed;
        p.post(n.status, nil);
        p.mark("shown again");
        p.world.status = ready();
        p.disappear();
        p.appear();
        p.mark("and again");
        p.disappear();
        p.appear();
    });

    // Status.
    add("the first load", [](World &w) {
        w.setInt(config::kUseBundledCli, 1);
        w.status.state = LoaderState::Loading;
    });
    add("a failed load", [](World &w) {
        configure(w);
        w.status.state = LoaderState::Failed;
        w.status.error = "intake status failed";
        w.status.incomeError = "timed out";
    });
    add("an old load", [](World &w) {
        configure(w);
        w.status.state = LoaderState::Stale;
        w.status.error = "intake status failed";
    });
    add("a load with errors", [](World &w) {
        configure(w);
        w.status.error = "1 sidecar could not be read";
        w.status.partialErrors = 1;
    });
    add("a CLI without income", [](World &w) {
        configure(w);
        w.status.incomeOffered = false;
        w.status.incomeFolders.clear();
        w.status.rootFolders = {"/Users/x/Music/a", "/Users/x/Music/b"};
    });
    add("stopped", [](World &w) {
        configure(w);
        w.status = {};
        w.status.state = LoaderState::Stopped;
    });
    add("test the CLI", configure, [](Page &p) {
        p.click(@"Test CLI: run intake version");
        p.world.did(p.get<NSButton>(@"Test CLI: run intake version").enabled ? "may be pressed" : "waits");
        p.world.did(utf8(p.get<NSTextField>(@"Test CLI result").stringValue));
        p.world.tests.back()(true, "CLI 0.6.0, schema 1, 7 commands");
    });
    add("the CLI fails the test", configure, [](Page &p) {
        p.click(@"Test CLI: run intake version");
        p.world.tests.back()(false, "Failed: no answer");
    });
    add("reload", configure, [](Page &p) {
        p.click(@"Reload now");
        p.world.did(utf8(p.get<NSTextField>(@"Test CLI result").stringValue));
        p.click(@"Reload now");
        p.world.reloads[0](ready());
        p.world.did(utf8(p.get<NSTextField>(@"Test CLI result").stringValue));
        p.world.status.roots = 4;
        p.world.reloads[1](p.world.status);
    });
    add("reload after quitting", configure, [](Page &p) {
        p.click(@"Reload now");
        LoaderStatus stopped;
        stopped.state = LoaderState::Stopped;
        p.world.reloads[0](stopped);
    });
    add("a status while hidden", configure, [=](Page &p) {
        p.world.status.roots = 9;
        p.post(n.status, nil);
    });
    add("a status while shown", configure, [=](Page &p) {
        p.appear();
        p.world.status.roots = 9;
        p.world.entries = {"/Volumes/tunes/rules/income.yaml"};
        p.post(n.status, nil);
    });

    // Settings that the setup sheet wrote.
    const auto written = [](Page &p) {
        p.world.setString(config::kRulesDir, "/new/rules");
        p.world.setInt(config::kUseBundledCli, 1);
    };
    add("settings from the setup sheet", nothing, [=](Page &p) {
        p.appear();
        written(p);
        p.click(@"Use another CLI (advanced)");
        p.type(rulesField, @"/half typed");
        p.post(n.settings, n.flow);
    });
    add("settings from the setup sheet while hidden", nothing, [=](Page &p) {
        p.appear();
        p.disappear();
        written(p);
        p.post(n.settings, n.flow);
        p.world.did("shows " + utf8(p.get<NSTextField>(rulesField).stringValue));
        p.appear();
        p.world.did("shows " + utf8(p.get<NSTextField>(rulesField).stringValue));
    });
    add("settings from elsewhere", nothing, [=](Page &p) {
        p.appear();
        written(p);
        p.post(n.settings, nil);
        p.post(n.settings, [[NSObject alloc] init]);
    });

    // The keyboard: the names in the order of the Tab key.
    add("the Tab key", nothing, [](Page &p) {
        NSView *first = p.get<NSButton>(@"Component details");
        NSView *at = first;
        for (int i = 0; at != nil && i < 100; i++) {
            NSString *name = at.accessibilityLabel;
            p.world.did("tab " + inQuotes(name.length ? name : NSStringFromClass(at.class)));
            at = at.nextKeyView;
            if (at == first) break;
        }
    });
    add("Tab in the lists", nothing, [=](Page &p) {
        for (NSString *name in @[ watched, linkList ]) {
            NSTextView *t = p.get<NSTextView>(name);
            for (const SEL key : {@selector(insertTab:), @selector(insertBacktab:), @selector(insertNewline:)}) {
                [p.window makeFirstResponder:t];
                const BOOL taken = [t.delegate textView:t doCommandBySelector:key];
                p.world.did(utf8(NSStringFromSelector(key)) + (taken ? " taken" : " left to the text") +
                            (p.window.firstResponder == t ? "" : ", moved on"));
            }
        }
    }, true);
    return all;
}

// `make` builds the page in `world`, which is g_world, and sets its settle and
// wait. `frames`: also where everything is, at one, two and three columns.
struct Recorder {
    Names names;
    std::function<NSViewController *(World &)> make;

    std::string all(std::string *frames = nullptr) const {
        std::string out;
        Lines plain;
        for (const Scenario &s : allScenarios()) {
            @autoreleasepool {
                World world;
                g_world = &world;
                setLogLevel(LogLevel::Debug);
                setLogBackend([](LogLevel, const char *line) { g_world->did(line); });
                if (s.before) s.before(world);
                world.events.clear();
                Page page{world, make(world)};
                (void)page.controller.view;
                [page.controller.view setFrameSize:NSMakeSize(983.5, 700)];
                if (s.inWindow) {
                    page.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 720)
                                                              styleMask:NSWindowStyleMaskTitled
                                                                backing:NSBackingStoreBuffered
                                                                  defer:YES];
                    page.window.releasedWhenClosed = NO;
                    [page.window.contentView addSubview:page.controller.view];
                }
                world.settle();
                [page.view() layoutSubtreeIfNeeded];
                const Lines before = page.lines();
                if (s.act) s.act(page);
                const Lines now = page.lines();
                out += "# " + s.name + "\n";
                out += changes(s.act ? before : plain, now);
                for (const std::string &event : world.events) out += "> " + inQuotes([NSString stringWithUTF8String:event.c_str()]) + "\n";
                if (plain.empty()) plain = now;
                if (frames) {
                    for (const CGFloat width : {622.5, 983.5, 1524.5}) {
                        [page.controller.view setFrameSize:NSMakeSize(width, 700)];
                        [page.view() layoutSubtreeIfNeeded];
                        *frames += "# " + s.name + " at " + number(width) + "\n";
                        for (const auto &[place, line] : page.lines(true)) *frames += place + " " + line + "\n";
                    }
                }
                if (page.window) {
                    [page.controller.view removeFromSuperview];
                    [page.window close];
                }
                // Nothing of this page may reach the next world.
                page.controller = nil;
                world.settle();
                setLogBackend(nullptr);
            }
        }
        g_world = nullptr;
        return out;
    }

private:
    std::vector<Scenario> allScenarios() const {
        std::vector<Scenario> out = {{"the page", [](World &) {}, {}, false}};
        for (Scenario &s : scenarios(names)) out.push_back(std::move(s));
        return out;
    }
    static std::string changes(const Lines &before, const Lines &now) {
        std::map<std::string, std::string> had(before.begin(), before.end());
        std::string out;
        for (const auto &[place, line] : now) {
            const auto i = had.find(place);
            if (i == had.end() || i->second != line) out += place + " " + line + "\n";
            if (i != had.end()) had.erase(i);
        }
        for (const auto &[place, line] : had) out += place + " gone\n";
        return out;
    }
};

}  // namespace prefs_record
