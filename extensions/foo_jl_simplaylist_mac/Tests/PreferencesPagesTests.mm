//
//  PreferencesPagesTests.mm
//  foo_simplaylist_mac
//
//  SimPlaylist's page and the Behavior page with their controllers, over a config and playlists of the test's own: what
//  each control shows for a stored value, what it stores and whom it tells, the group presets' fields with their
//  delays, warnings and previews, and that opening a page writes nothing. In no window or one that is never ordered in.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost -include @PROJECT@/Tests/FakePreferencesHost.h
// TEST_DEPS: src/UI/SimPlaylistPreferences.mm src/UI/SimPlaylistBehaviorPreferences.mm
// TEST_DEPS: src/UI/SimPlaylistPrefsPage.mm src/UI/SimPlaylistPrefsCards.mm src/UI/SimPlaylistShellPreview.mm
// TEST_DEPS: src/Core/GroupPreset.mm src/Core/GroupPresetStore.mm src/Core/ShellTrialFiles.mm src/Core/SimPlaylistNotifications.mm
// TEST_DEPS: src/Integration/HostServices.mm src/Integration/SimPlaylistSettingsLoader.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/ConfigStore.cpp ../../core/simplaylist/fb2k/PrefsTracks.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_FRAMEWORKS: AppKit

#import "../src/Core/AlbumArtCache.h"
#include "../src/Core/ConfigHelper.h"
#import "../src/Core/GroupPresetStore.h"
#import "../src/Core/SimPlaylistNotifications.h"
#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/PlaylistPolicies.h"
#include "../src/Integration/PlayRouterService.h"
#include "../src/Integration/SdkPlaylistHost.h"
#include "../src/Integration/HostServices.h"
#import "../src/Integration/ShellDependency.h"
#include "../src/Integration/ShellTrialService.h"
#import "../src/Integration/WelcomeCoordinator.h"
#import "../src/UI/SimPlaylistBehaviorPreferences.h"
#import "../src/UI/SimPlaylistPreferences.h"
#import "../src/UI/SimPlaylistPrefsPage.h"
#include "simplaylist/BrowsingPrefs.h"
#include "simplaylist/PanelHostParams.h"
#include "simplaylist/PrefsControls.h"
#include "simplaylist/PrefsText.h"
#include "HostFakes.h"

#import <objc/runtime.h>

using namespace simplaylist;
using namespace host_fakes;

// --- What the pages reach beyond themselves ---

namespace {
using Log = std::vector<std::string>;
Log g_log;
uint64_t g_coverBytes = 0;
dispatch_block_t g_welcomeDone = nil;
NSPasteboard *g_pasteboard = nil;
NSEventType g_eventType = (NSEventType)0;
}  // namespace

@interface PrefsTestEvent : NSObject
@end
@implementation PrefsTestEvent
- (NSEventType)type { return g_eventType; }
@end
@interface PrefsTestApplication : NSApplication
@end
@implementation PrefsTestApplication
- (NSEvent *)currentEvent { return g_eventType == 0 ? nil : (NSEvent *)[[PrefsTestEvent alloc] init]; }
@end
@interface NSPasteboard (PrefsTest)
@end
@implementation NSPasteboard (PrefsTest)
+ (NSPasteboard *)prefsTestPasteboard { return g_pasteboard; }
@end

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation AlbumArtCache
+ (instancetype)sharedCache {
    static AlbumArtCache *cache = [[AlbumArtCache alloc] init];
    return cache;
}
- (void)artStoreBytesWithCompletion:(void (^)(uint64_t))completion { completion(g_coverBytes); }
- (void)clearArtStoreWithCompletion:(dispatch_block_t)completion {
    g_log.push_back("covers cleared");
    g_coverBytes = 0;
    completion();
}
@end

NSNotificationName const JLDependencyStateDidChange = @"PrefsTestDependency";
@implementation JLDependencyGate
- (instancetype)initWithFrame:(NSRect)frame manager:(JLDependencyManager *)manager { return [super initWithFrame:frame]; }
- (CGFloat)preferredHeight { return 60; }
@end
#pragma clang diagnostic pop
JLDependencyManager *simplaylistShellDependency(void) { return (JLDependencyManager *_Nonnull)nil; }
extern "C" void JLSuiteAddButton(NSView *, NSButton *) {}
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

namespace simplaylist {
void showWelcomeFromPreferences(NSWindow *, dispatch_block_t done) {
    g_log.push_back("welcome");
    g_welcomeDone = done;
}
std::string shellTrialProfileDirectory() { return ""; }
ShellTrialFiles shellTrialFiles() { return ShellTrialFiles(""); }
bool shellElementResolves() { return false; }
ShellElements resolvedShellElements() { return {}; }
std::optional<std::string> loadedShellVersion() { return std::nullopt; }
bool restartForShellTrial() { return false; }
std::string shellProfileForDisplay() { return ""; }
ShellSwitchResult performShellSwitchAndRestart() { return {}; }
bool storeBrowsingMode(int64_t mode) {
    g_log.push_back("browsing " + std::to_string(mode));
    return true;
}
void sortLibrarySelection() { g_log.push_back("sort"); }

static const SdkPlaylists::Services &noServices() {
    static const auto *made = new SdkPlaylists::Services{hostQuitGate(), *new SortJobs(hostExecutor(), hostQuitGate(), nullptr), [] { return false; }, nullptr, nullptr};
    return *made;
}
SdkPlaylistHost::SdkPlaylistHost() : SdkPlaylists(noServices()) {}
bool SdkPlaylistHost::browsingOn() { return false; }
PlaylistRole SdkPlaylistHost::roleAt(t_size) { return PlaylistRole::None; }
bool SdkPlaylistHost::playFromBrowserAt(t_size, size_t) { return false; }
void SdkPlaylistHost::queueTracksAt(t_size, const std::vector<size_t> &) {}
bool SdkPlaylistHost::showAt(t_size, const std::vector<size_t> &) { return false; }
}  // namespace simplaylist

namespace {

// --- The config and a page ---

using Numbers = std::map<std::string, int64_t>;
Numbers &numbers() { return fake_host::state().numbers; }
std::map<std::string, std::string> &strings() { return fake_host::state().config; }
std::string full(const char *key) { return simplaylist_config::getFullKey(key); }

std::string str(NSString *s) { return s.UTF8String ?: ""; }
#define CHECK_TEXT(got, want, what)                                                   \
    do {                                                                              \
        const std::string is = (got), should = (want);                                \
        CHECK(is == should, what);                                                    \
        if (is != should) printf("  '%s', not '%s'\n", is.c_str(), should.c_str());   \
    } while (0)

void begin() {
    [PrefsTestApplication sharedApplication];
    g_pasteboard = [NSPasteboard pasteboardWithUniqueName];
    method_exchangeImplementations(class_getClassMethod([NSPasteboard class], @selector(generalPasteboard)),
                                   class_getClassMethod([NSPasteboard class], @selector(prefsTestPasteboard)));
    for (NSString *name in @[SimPlaylistSettingsChangedNotification, SimPlaylistRedrawNeededNotification,
                             SimPlaylistColumnsChangedNotification, SimPlaylistBrowsingChangedNotification]) {
        [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
            g_log.push_back([n.name isEqual:SimPlaylistSettingsChangedNotification] ? "settings"
                            : [n.name isEqual:SimPlaylistRedrawNeededNotification]  ? "redraw"
                                                                                    : str(n.name));
        }];
    }
}

struct Page {
    NSViewController *controller;
    SimPlaylistPrefsControls *c;

    explicit Page(PrefsControl::Page which) {
        Class type = which == PrefsControl::Page::Main ? [SimPlaylistPreferencesController class]
                                                       : [SimPlaylistBehaviorPreferencesController class];
        controller = [[type alloc] init];
        (void)controller.view;
        c = [controller valueForKey:@"controls"];
    }
    id find(const char *identifier) const {
        NSView *view = [c viewWithIdentifier:@(identifier)];
        CHECK(view != nil, identifier);
        return view;
    }
    void send(NSControl *control) const { [NSApp sendAction:control.action to:control.target from:control]; }
    void click(const char *identifier) const { send(find(identifier)); }
    void tick(const char *identifier, bool on) const {
        NSButton *box = find(identifier);
        box.state = on ? NSControlStateValueOn : NSControlStateValueOff;
        send(box);
    }
    void pick(const char *identifier, NSInteger item) const {
        NSPopUpButton *popup = find(identifier);
        [popup selectItemAtIndex:item];
        send(popup);
    }
    void type(NSTextField *field, const char *text) const {
        field.stringValue = @(text);
        [(id)controller controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
    }
    void leave(NSTextField *field) const {
        [(id)controller controlTextDidEndEditing:[NSNotification notificationWithName:NSControlTextDidEndEditingNotification object:field]];
    }
    // What a control of PrefsControls.h shows: the item, 0 or 1, or the slider's value.
    int64_t shown(const PrefsControl &row) const {
        id view = find(row.id);
        if (row.kind == PrefsControl::Kind::Popup) return [(NSPopUpButton *)view indexOfSelectedItem];
        if (row.kind == PrefsControl::Kind::Checkbox) return ((NSButton *)view).state == NSControlStateValueOn;
        return ((NSSlider *)view).integerValue;
    }
};

void expect(const Log &want, const char *what) {
    CHECK(g_log == want, what);
    if (g_log != want) for (const std::string &line : g_log) printf("  %s\n", line.c_str());
    g_log.clear();
}

bool isKindStyle(const PrefsControl &row) {
    const std::string id = row.id;
    return id == "linked_display_style" || id == "search_display_style" || id == "radio_display_style";
}

// The item of a stored value: two kinds of pop-ups don't have item 0 for 0.
int64_t itemOf(const PrefsControl &row, int64_t value) {
    if (isKindStyle(row)) return value + 1;
    return std::string(row.id) == "rows_group_headers" ? (value == 0 ? 1 : 0) : value;
}
int64_t valueOf(const PrefsControl &row, int64_t item) {
    if (isKindStyle(row)) return item - 1;
    return std::string(row.id) == "rows_group_headers" ? (item == 0 ? 1 : 0) : item;
}

template <class F>
void eachRow(PrefsControl::Page page, F f) {
    for (const PrefsControl &row : kPrefsControls) {
        if (row.page != page) continue;
        g_context = row.id;
        f(row);
    }
}

const char *const kPresets =
    R"({"active_index":1,"presets":[)"
    R"({"name":"First","header":{"display":"text","pattern":"[%artist%]"},"subgroups":[{"display":"text","pattern":"Disc"}]},)"
    R"({"name":"Second","header":{"display":"text","pattern":"[%album%]"},"grouping_pattern":"%date%","grouping_pattern_enabled":true},)"
    R"({"name":"Third","header":{"display":"text","pattern":""}}]})";

GroupPreset *storedPreset(NSUInteger i) { return [GroupPreset defaultPresets][i]; }

void addTracks() {
    auto &s = fake_host::state();
    fake_host::Playlist list;
    list.name = "Listening";
    list.guid = {1, 2, 3, {4, 5, 6, 7, 8, 9, 10, 11}};
    for (const char *path : {"/a", "/b"}) {
        fake_host::Track track;
        track.path = path;
        track.texts["[%album%]"] = std::string("Album ") + path;
        track.texts["%blank%"] = " \t";
        std::string longText;
        for (int i = 0; i < 199; i++) longText += "x";
        track.texts["%long%"] = longText + "\xF0\x9F\x8E\xB5 and more";
        track.texts["%bad%"] = "\xFF\xFE";
        list.items.push_back(metadb_handle_ptr(std::make_shared<metadb_handle>(track)));
        list.selected.push_back(false);
    }
    s.playlists.push_back(list);
    s.active = 0;
}

// --- Both pages ---

void opening(PrefsControl::Page which) {
    begin();
    {
        const Page page(which);
        CHECK(numbers().empty() && strings().empty(), "opening with an empty config writes nothing");
        eachRow(which, [&](const PrefsControl &row) {
            CHECK_EQ(page.shown(row), itemOf(row, row.defaultValue), "shows the default");
        });
        settle(0.7);
        CHECK(numbers().empty() && strings().empty(), "nor later");
    }
    for (const int64_t value : {-7, 0, 1, 2, 3, 9999}) {
        eachRow(which, [&](const PrefsControl &row) { numbers()[full(row.key)] = value; });
        const Numbers before = numbers();
        const Page page(which);
        CHECK(numbers() == before, "opening writes nothing over any value");
        eachRow(which, [&](const PrefsControl &row) {
            const std::string id = row.id;
            int64_t want = value;
            if (row.kind == PrefsControl::Kind::Checkbox) want = value != 0;
            if (row.kind == PrefsControl::Kind::Slider) want = value < 40 ? 40 : value > 300 ? 300 : value;
            if (row.kind == PrefsControl::Kind::Popup) {
                const int64_t last = [(NSPopUpButton *)page.find(row.id) numberOfItems] - 1;
                want = value < 0 ? 0 : value > last ? last : value;
                // These read a value they don't know as the default.
                if (id == "display_style" || id == "link_click" || id == "search_mode") want = value < 0 || value > last ? 0 : value;
                if (id == "search_engine") want = value == 1;
                if (id == "rows_group_headers") want = value <= 0;
                if (isKindStyle(row)) want = itemOf(row, value >= 0 && value <= 2 ? value : row.defaultValue);
            }
            CHECK_EQ(page.shown(row), want, ("shown for " + std::to_string(value)).c_str());
        });
    }
    CHECK(g_log.empty(), "and tells nobody");
}

void storing(PrefsControl::Page which) {
    begin();
    const Page page(which);
    eachRow(which, [&](const PrefsControl &row) {
        const Log told = row.notify == PrefsControl::Notify::Settings   ? Log{"settings"}
                         : row.notify == PrefsControl::Notify::Redraw   ? Log{"redraw"}
                         : row.notify == PrefsControl::Notify::Immediate ? Log{"sort"}
                                                                         : Log{};
        if (row.kind == PrefsControl::Kind::Slider) return;
        const int64_t items = row.kind == PrefsControl::Kind::Popup ? [(NSPopUpButton *)page.find(row.id) numberOfItems] : 2;
        // The one it shows last, so that each is a change.
        for (int64_t i = items - 1; i >= 0; i--) {
            const Numbers before = numbers();
            const bool same = page.shown(row) == i;
            if (row.kind == PrefsControl::Kind::Popup) page.pick(row.id, i);
            else page.tick(row.id, i == 1);
            Numbers after = numbers();
            const int64_t want = valueOf(row, i);
            // The search's two store only another value than the stored one.
            const bool quiet = same && (std::string(row.id) == "search_mode" || std::string(row.id) == "search_split_local");
            if (!quiet) CHECK(after.contains(full(row.key)) && after[full(row.key)] == want, "stores the value");
            after.erase(full(row.key));
            Numbers rest = before;
            rest.erase(full(row.key));
            CHECK(after == rest, "nothing but its key");
            expect(quiet ? Log{} : told, "tells whom it should");
            CHECK_EQ(page.shown(row), i, "and shows it still");
        }
    });
    CHECK(strings().empty(), "no texts");
}

void mainOpening() { opening(PrefsControl::Page::Main); }
void behaviorOpening() { opening(PrefsControl::Page::Behavior); }
void mainStoring() { storing(PrefsControl::Page::Main); }
void behaviorStoring() { storing(PrefsControl::Page::Behavior); }

// --- SimPlaylist's page ---

void enabling() {
    begin();
    const Page page(PrefsControl::Page::Main);
    const auto states = [&] {
        std::string out;
        for (const char *id : {"rows_group_headers", "grid_tile_size", "header_display_style", "group_header_spacing", "inline_album_spacing"})
            out += ((NSControl *)page.find(id)).enabled ? '1' : '0';
        return out;
    };
    CHECK(states() == "10111", "List, linked playlists and radios in Rows");
    page.pick("header_display_style", 2);
    CHECK(states() == "10101", "no height of its own for Inline's header");
    page.pick("header_display_style", 1);
    page.pick("display_style", 1);
    CHECK(states() == "10000", "all in Rows");
    page.pick("search_display_style", 3);
    CHECK(states() == "11000", "the search view in Grid");
    page.pick("linked_display_style", 1);
    CHECK(states() == "11111", "linked playlists in List");
    CHECK([page.c.groupHeaderSpacingHeading.textColor isEqual:NSColor.labelColor], "its heading as well");
    page.pick("linked_display_style", 0);
    page.pick("radio_display_style", 0);
    page.pick("display_style", 2);
    CHECK(states() == "01000", "all in Grid");
    CHECK([page.c.groupHeaderSpacingHeading.textColor isEqual:NSColor.disabledControlTextColor], "its heading dimmed");
    // Settings from elsewhere don't reach the open page.
    g_log.clear();
    numbers()[full("display_style")] = 0;
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    CHECK_EQ([(NSPopUpButton *)page.find("display_style") indexOfSelectedItem], 2, "as it was");
}

void albumArt() {
    begin();
    g_coverBytes = (7ull << 20) + 5000;
    numbers()[full("album_art_size")] = 20;
    {
        const Page page(PrefsControl::Page::Main);
        CHECK_TEXT(str(page.c.albumArtSizeLabel.stringValue), "20 px", "the stored size, whatever the slider shows");
        CHECK_EQ(page.c.albumArtSizeSlider.integerValue, 40, "which starts at 40");
        CHECK_TEXT(str(page.c.artCacheSizeLabel.stringValue), "Cover cache: 7 MB", "the cover cache");
        page.click("clear_art_cache");
        CHECK_TEXT(str(page.c.artCacheSizeLabel.stringValue), "Cover cache: 0 MB", "cleared");
        expect({"covers cleared"}, "once");
    }
    numbers().clear();
    const Page page(PrefsControl::Page::Main);
    const auto slide = [&](double size, NSEventType event) {
        g_eventType = event;
        page.c.albumArtSizeSlider.doubleValue = size;
        page.send(page.c.albumArtSizeSlider);
    };
    const auto width = [] { return numbers().contains(full("group_column_width")) ? numbers()[full("group_column_width")] : -1; };
    slide(100, NSEventTypeLeftMouseDown);
    CHECK_EQ(numbers()[full("album_art_size")], (int64_t)100, "each step is stored");
    const int64_t at100 = width();
    CHECK(at100 > 100, "with a column it fits");
    slide(280.6, NSEventTypeLeftMouseDragged);
    CHECK_EQ(numbers()[full("album_art_size")], (int64_t)280, "whole pixels");
    CHECK_TEXT(str(page.c.albumArtSizeLabel.stringValue), "280 px", "shown");
    CHECK(width() > at100, "wider");
    slide(100, NSEventTypeLeftMouseDragged);
    CHECK_EQ(width(), at100, "back with the art during one drag");
    slide(60, NSEventTypeLeftMouseUp);
    CHECK_EQ(width(), (int64_t)80, "to where the drag began");
    slide(280, NSEventTypeKeyDown);
    slide(60, NSEventTypeKeyDown);
    CHECK(width() > 280, "a key is no drag: the column stays");
    expect({"settings", "settings", "settings", "settings", "settings", "settings"}, "each step tells");
}

void presetFields() {
    begin();
    strings()[full("group_presets")] = kPresets;
    const Page page(PrefsControl::Page::Main);
    SimPlaylistPrefsControls *c = page.c;
    CHECK_EQ(c.presetPopup.numberOfItems, 3, "three presets");
    CHECK_EQ(c.presetPopup.indexOfSelectedItem, 1, "the stored one");
    CHECK_TEXT(str(c.headerPatternField.stringValue), "[%album%]", "its header");
    CHECK_TEXT(str(c.groupPatternField.stringValue), "%date%", "its group pattern");
    CHECK(c.groupPatternCheckbox.state == NSControlStateValueOn && c.groupPatternField.enabled, "on");
    CHECK_TEXT(str(c.subgroupPatternField.stringValue), std::string(), "no subgroup");
    CHECK(strings()[full("group_presets")] == kPresets, "nothing written");

    // Leaving a field that holds what's stored.
    page.leave(c.headerPatternField);
    page.leave(c.groupPatternField);
    page.pick("preset", 1);
    CHECK(strings()[full("group_presets")] == kPresets && g_log.empty(), "nothing written for no change");

    // Typing saves after half a second, once.
    page.type(c.headerPatternField, "[%artist%] a");
    settle(0.2);
    page.type(c.headerPatternField, "[%artist%] ab");
    settle(0.35);
    CHECK(strings()[full("group_presets")] == kPresets && g_log.empty(), "not yet");
    CHECK(waitFor([] { return !g_log.empty(); }), "in the end");
    expect({"settings"}, "once");
    CHECK_TEXT(str(storedPreset(1).headerPattern), "[%artist%] ab", "the last text");
    page.leave(c.headerPatternField);
    expect({}, "leaving adds nothing");

    // Leaving saves at once, and the delayed save is off.
    page.type(c.subgroupPatternField, "Side");
    page.leave(c.subgroupPatternField);
    expect({"settings"}, "at once");
    CHECK_TEXT(str(storedPreset(1).subgroupPattern), "Side", "the subgroup");
    settle(0.7);
    expect({}, "not again");

    // A switch keeps what was typed, for the preset it was typed in.
    page.type(c.headerPatternField, "typed");
    page.pick("preset", 0);
    expect({"settings"}, "a switch tells");
    CHECK_TEXT(str(storedPreset(1).headerPattern), "typed", "the outgoing preset has it");
    CHECK_TEXT(str(storedPreset(0).headerPattern), "[%artist%]", "the incoming one is as it was");
    CHECK_EQ([GroupPreset defaultActivePresetIndex], 0, "the active one stored");
    CHECK_TEXT(str(c.headerPatternField.stringValue), "[%artist%]", "its header shown");
    CHECK_TEXT(str(c.subgroupPatternField.stringValue), "Disc", "its subgroup shown");
    CHECK(c.groupPatternCheckbox.state == NSControlStateValueOff && c.groupPatternCheckbox.enabled, "its box off");
    CHECK(!c.groupPatternField.enabled, "and the field");
    settle(0.7);
    expect({}, "no late save");

    // An empty header takes the group pattern's box away.
    page.pick("preset", 2);
    CHECK(!c.groupPatternCheckbox.enabled && !c.groupPatternField.enabled, "no header, no group pattern");
    page.type(c.headerPatternField, "x");
    CHECK(c.groupPatternCheckbox.enabled && !c.groupPatternField.enabled, "as soon as there is one");
}

void groupPattern() {
    begin();
    strings()[full("group_presets")] = kPresets;
    const Page page(PrefsControl::Page::Main);
    SimPlaylistPrefsControls *c = page.c;
    page.tick("grouping_pattern_enabled", false);
    expect({"settings"}, "tells");
    CHECK_TEXT(str(storedPreset(1).groupingPattern), "%date%", "unticked, the pattern stays");
    CHECK(!storedPreset(1).groupingPatternEnabled && !c.groupPatternField.enabled, "off");
    page.tick("grouping_pattern_enabled", true);
    CHECK(storedPreset(1).groupingPatternEnabled && c.groupPatternField.enabled, "on again");
    g_log.clear();
    // Cleared: off, but not while typing.
    page.type(c.groupPatternField, "");
    CHECK(waitFor([] { return !g_log.empty(); }), "saved");
    CHECK(!storedPreset(1).groupingPatternEnabled, "off in the config");
    CHECK(c.groupPatternCheckbox.state == NSControlStateValueOn && c.groupPatternField.enabled, "the box waits");
    page.leave(c.groupPatternField);
    CHECK(c.groupPatternCheckbox.state == NSControlStateValueOff && !c.groupPatternField.enabled, "for the end of editing");
    g_log.clear();
    // Ticked with none: the default one, and what was typed elsewhere goes along.
    page.type(c.headerPatternField, "[%title%]");
    page.tick("grouping_pattern_enabled", true);
    expect({"settings"}, "one save");
    CHECK_TEXT(str(c.groupPatternField.stringValue), str(GroupPresetDefaultGroupingPattern), "filled in");
    CHECK_TEXT(str(storedPreset(1).groupingPattern), str(GroupPresetDefaultGroupingPattern), "and stored");
    CHECK_TEXT(str(storedPreset(1).headerPattern), "[%title%]", "with the header");
    settle(0.7);
    expect({}, "no late save");
    // An untick under the field's editor.
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 700) styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    window.contentView = page.controller.view;
    [window makeFirstResponder:c.groupPatternField];
    CHECK(c.groupPatternField.currentEditor != nil, "editing");
    c.groupPatternField.currentEditor.string = @"%genre%";
    page.tick("grouping_pattern_enabled", false);
    CHECK(c.groupPatternField.currentEditor == nil && !c.groupPatternField.enabled, "ended");
    CHECK_TEXT(str(storedPreset(1).groupingPattern), "%genre%", "with its text");
    window.contentView = [[NSView alloc] init];
}

void oddPresets() {
    begin();
    std::string json = kPresets;
    json.replace(json.find(":1,"), 3, ":9,");
    strings()[full("group_presets")] = json;
    {
        const Page page(PrefsControl::Page::Main);
        CHECK_EQ(page.c.presetPopup.indexOfSelectedItem, 0, "an index out of range is the first");
        CHECK(strings()[full("group_presets")] == json, "and stays");
        page.type(page.c.headerPatternField, "kept");
        page.leave(page.c.headerPatternField);
        CHECK_TEXT(str(storedPreset(0).headerPattern), "kept", "an edit goes there");
        CHECK_EQ([GroupPreset defaultActivePresetIndex], 0, "with the index");
        page.type(page.c.headerPatternField, "late");
    }
    settle(0.7);
    CHECK_TEXT(str(storedPreset(0).headerPattern), "late", "a page that is let go of still saves what was typed");
    // Two presets of one name share the pop-up's item.
    json = kPresets;
    json.replace(json.find("Second"), 6, "First");
    strings()[full("group_presets")] = json;
    const Page page(PrefsControl::Page::Main);
    CHECK_EQ(page.c.presetPopup.numberOfItems, 2, "one item for both");
    CHECK_EQ(page.c.presetPopup.indexOfSelectedItem, 1, "and the index selects another's");
    CHECK_TEXT(str(page.c.presetPopup.titleOfSelectedItem), "Third", "as it is today");
    CHECK_TEXT(str(page.c.headerPatternField.stringValue), "[%album%]", "over the active one's fields");
}

void damagedPresets() {
    begin();
    const std::string damaged = R"({"presets":[{"name":"First","header":{"pattern":"a"}},{"header":{}}]})";
    strings()[full("group_presets")] = damaged;
    const Page page(PrefsControl::Page::Main);
    CHECK_TEXT(strings()[full("group_presets.corrupt")], damaged, "opening sets what can't be read in full aside");
    CHECK_TEXT(strings()[full("group_presets")], damaged, "and leaves it");
    CHECK_EQ(page.c.presetPopup.numberOfItems, 1, "the one that can be read shows");
}

void previews() {
    begin();
    strings()[full("group_presets")] = kPresets;
    fake_host::state().active = SIZE_MAX;
    const auto header = [](const Page &page) { return str(page.c.headerPatternLine.stringValue); };
    {
        const Page page(PrefsControl::Page::Main);
        CHECK_TEXT(header(page), "Preview: (no active playlist)", "none active");
        CHECK_TEXT(str(page.c.subgroupPatternLine.stringValue), std::string(), "nothing for no pattern");
    }
    fake_host::state().playlists.push_back({});
    fake_host::state().active = 0;
    CHECK_TEXT(header(Page(PrefsControl::Page::Main)), "Preview: (active playlist is empty)", "an empty one");
    fake_host::state().playlists.clear();
    addTracks();
    CHECK_TEXT(header(Page(PrefsControl::Page::Main)), "Preview: Album /a", "the first track");
    fake_host::state().playlists[0].focus = 1;
    const Page page(PrefsControl::Page::Main);
    CHECK_TEXT(header(page), "Preview: Album /b", "the focused one");
    const auto after = [&](const char *pattern) {
        page.type(page.c.headerPatternField, pattern);
        settle(0.6);
        return header(page);
    };
    CHECK_TEXT(after("$bad("), "Preview: (invalid pattern)", "a pattern that doesn't compile");
    CHECK_TEXT(after("%blank%"), "Preview: (empty \xE2\x80\x94 fields may be missing on this track)", "blank");
    CHECK_TEXT(after("%bad%"), "Preview: (empty \xE2\x80\x94 fields may be missing on this track)", "no text");
    CHECK_TEXT(after("%long%"), "Preview: " + std::string(199, 'x') + "\xF0\x9F\x8E\xB5...", "cut behind a whole character");
    // The preview waits, and the old one stays meanwhile.
    page.type(page.c.headerPatternField, "[%album%]");
    CHECK_TEXT(header(page), "Preview: " + std::string(199, 'x') + "\xF0\x9F\x8E\xB5...", "until the next");
    CHECK(waitFor([&] { return header(page) == "Preview: Album /b"; }), "the next");
    page.type(page.c.headerPatternField, "");
    CHECK(waitFor([&] { return header(page).empty(); }), "none for an emptied field");
}

void patternLines() {
    begin();
    strings()[full("group_presets")] = kPresets;
    addTracks();
    const Page page(PrefsControl::Page::Main);
    SimPlaylistPrefsControls *c = page.c;
    struct Field {
        NSTextField *field, *line;
        SimPlaylistPatternNoteRow *row;
    };
    for (const Field &f : {Field{c.headerPatternField, c.headerPatternLine, c.headerPatternNoteRow},
                           Field{c.groupPatternField, c.groupPatternLine, c.groupPatternNoteRow},
                           Field{c.subgroupPatternField, c.subgroupPatternLine, c.subgroupPatternNoteRow}}) {
        g_context = str(f.field.identifier);
        for (const PatternTypo &typo : kPatternTypos) {
            const std::string pattern = std::string("a ") + typo.typo + " b " + typo.typo;
            page.type(f.field, pattern.c_str());
            CHECK_TEXT(str(f.line.stringValue), patternTypoWarning(pattern), "the warning at once");
            CHECK([f.line.textColor isEqual:NSColor.systemOrangeColor], "in orange");
            CHECK(f.row.showsReplaceButton && !f.row.showsNote, "with its button");
            CHECK_TEXT(str(f.row.replaceButton.title), patternTypoFixTitle(typo), "named");
            page.leave(f.field);
            g_log.clear();
            page.send(f.row.replaceButton);
            CHECK_TEXT(str(f.field.stringValue), patternTypoFix(pattern).fixed, "replaced");
            expect({"settings"}, "and saved at once");
        }
        for (const PatternNote &note : kPatternNotes) {
            page.type(f.field, note.field);
            const std::string want = patternFieldNote(note.field, PatternUse::Grouping);
            CHECK_TEXT(f.row.showsNote ? str(f.row.label.stringValue) : std::string(), want, "the note");
            CHECK([f.line.textColor isEqual:NSColor.secondaryLabelColor], "over a plain line");
        }
        page.type(f.field, "plain");
        CHECK(!f.row.showsNote && !f.row.showsReplaceButton, "neither");
        page.leave(f.field);
    }
    g_context = "off";
    page.type(c.groupPatternField, "%albumartis%");
    page.tick("grouping_pattern_enabled", false);
    CHECK_TEXT(str(c.groupPatternLine.stringValue), std::string(), "no line for a field that is off");
    CHECK(!c.groupPatternNoteRow.showsNote && !c.groupPatternNoteRow.showsReplaceButton, "nor a row");
}

void layoutLines() {
    begin();
    {
        const Page page(PrefsControl::Page::Main);
        CHECK(!((NSButton *)page.find("copy_layout_line")).enabled, "nothing to copy with no playlist");
        page.click("copy_layout_line");
        CHECK(g_pasteboard.types.count == 0, "nor copied");
    }
    addTracks();
    auto &lists = fake_host::state().playlists;
    lists.push_back(lists[0]);
    lists[1].guid.Data1 = 0xABCDEF01;
    lists.push_back(lists[0]);
    lists[2].guid.Data1 = 7;
    lists[2].name = "";
    fake_host::state().active = 1;
    const Page page(PrefsControl::Page::Main);
    NSPopUpButton *popup = page.find("layout_line_playlist");
    CHECK_EQ(popup.numberOfItems, 3, "every playlist, two of one name too");
    CHECK_TEXT(str([popup itemTitleAtIndex:2]), "(no name)", "one with no name");
    CHECK_EQ(popup.indexOfSelectedItem, 1, "the active one selected");
    page.click("copy_layout_line");
    CHECK_TEXT(str([g_pasteboard stringForType:NSPasteboardTypeString]),
             std::string("simplaylist jl_bind=guid:{ABCDEF01-0002-0003-0405-060708090A0B}"), "its line");
    const auto opened = [&] { [popup.menu.delegate menuNeedsUpdate:popup.menu]; };
    [popup selectItemAtIndex:2];
    lists.erase(lists.begin());
    lists[0].name = "Renamed";
    opened();
    CHECK(popup.numberOfItems == 2 && [[popup itemTitleAtIndex:0] isEqual:@"Renamed"], "read again as it opens");
    CHECK_EQ(popup.indexOfSelectedItem, 1, "the chosen one kept, wherever it is now");
    lists.pop_back();
    fake_host::state().active = 0;
    opened();
    CHECK_EQ(popup.indexOfSelectedItem, 0, "gone: the active one");
}

void welcomeSheet() {
    begin();
    strings()[full("group_presets")] = kPresets;
    const Page page(PrefsControl::Page::Main);
    page.type(page.c.headerPatternField, "typed");
    page.click("welcome_sheet");
    expect({"welcome"}, "shown");
    numbers()[full("display_size")] = 2;
    numbers()[full("display_style")] = 2;
    numbers()[full("grid_tile_size")] = 0;
    numbers()[full("column_header_size")] = 0;
    g_welcomeDone();
    CHECK_EQ([(NSPopUpButton *)page.find("display_size") indexOfSelectedItem], 2, "the row size read again");
    CHECK_EQ([(NSPopUpButton *)page.find("display_style") indexOfSelectedItem], 2, "the style");
    CHECK_EQ([(NSPopUpButton *)page.find("grid_tile_size") indexOfSelectedItem], 0, "the tiles");
    CHECK(((NSControl *)page.find("grid_tile_size")).enabled, "which count now");
    CHECK_EQ([(NSPopUpButton *)page.find("column_header_size") indexOfSelectedItem], 1, "nothing else");
    CHECK_TEXT(str(page.c.headerPatternField.stringValue), "typed", "nor an edit lost");
}

// --- The Behavior page ---

void browsing() {
    begin();
    numbers()["jl.browsing.enabled"] = 2;
    const Page page(PrefsControl::Page::Behavior);
    NSButton *box = page.find("jl.browsing.enabled");
    CHECK(box.state == NSControlStateValueOff, "on at 1 alone");
    page.tick("jl.browsing.enabled", true);
    page.tick("jl.browsing.enabled", false);
    expect({"browsing 1", "browsing 0"}, "through the router");
    CHECK_EQ(numbers()["jl.browsing.enabled"], (int64_t)2, "which stores it");
    numbers()["jl.browsing.enabled"] = 1;
    numbers()[full("search_mode")] = 1;
    numbers()[full("search_split_local")] = 1;
    numbers()[full("search_engine")] = 0;
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistBrowsingChangedNotification object:nil];
    CHECK(box.state == NSControlStateValueOn, "read again when the router applied it");
    NSPopUpButton *mode = page.find("search_mode");
    CHECK_EQ(mode.indexOfSelectedItem, 0, "the mode not");
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    CHECK_EQ(mode.indexOfSelectedItem, 1, "but when settings changed");
    CHECK(((NSButton *)page.find("search_split_local")).state == NSControlStateValueOn, "with the split");
    CHECK_EQ([(NSPopUpButton *)page.find("search_engine") indexOfSelectedItem], 1, "and no other");
    const auto copied = [&](const char *id) {
        page.click(id);
        return str([g_pasteboard stringForType:NSPasteboardTypeString]);
    };
    CHECK_TEXT(copied("copy_search_line"), searchLayoutLine(), "the search's line");
    CHECK_TEXT(copied("copy_browser_line"), roleLayoutLine(PanelRole::Browser), "the Browser's");
    CHECK_TEXT(copied("copy_nowplaying_line"), roleLayoutLine(PanelRole::NowPlaying), "Now Playing's");
    CHECK_TEXT(copied("copy_fileinfo_line"), fileInfoLayoutLine(), "File Info's");
}

void librarySort() {
    begin();
    const std::string key = full("library_selection_sort_pattern"), fallback = simplaylist_config::kDefaultLibrarySelectionSortPattern;
    const Page page(PrefsControl::Page::Behavior);
    NSTextField *field = page.find("library_selection_sort_pattern"), *line = page.c.librarySortNote;
    SimPlaylistPatternNoteRow *row = page.c.librarySortNoteRow;
    CHECK_TEXT(str(field.stringValue), fallback, "the default, as text");
    CHECK(field.enabled, "the checkbox is on");
    CHECK_TEXT(str(line.stringValue), std::string(prefs_text::kLibrarySortNote), "its note");
    page.leave(field);
    expect({}, "leaving it as it was sorts nothing");
    page.type(field, "");
    page.leave(field);
    CHECK(!strings().contains(key), "empty is the default, which is stored by nothing");
    expect({}, "nothing to sort by anew");
    page.type(field, "%date%");
    settle(0.3);
    CHECK(!strings().contains(key), "not yet");
    CHECK(waitFor([&] { return strings().contains(key); }), "saved after a while");
    expect({}, "without a sort");
    page.leave(field);
    expect({"sort"}, "sorted at the end");
    page.leave(field);
    expect({}, "once");
    page.type(field, "%title%");
    page.leave(field);
    CHECK_TEXT(strings()[key], "%title%", "saved at the end");
    expect({"sort"}, "and sorted");
    page.type(field, "");
    page.leave(field);
    CHECK_TEXT(strings()[key], "", "emptied: the store has none");
    expect({"sort"}, "back to the default");
    CHECK_TEXT(str(field.stringValue), std::string(), "the field stays empty");

    const std::string typo = std::string("x ") + kPatternTypos[0].typo;
    page.type(field, typo.c_str());
    CHECK_TEXT(str(line.stringValue), patternTypoWarning(typo), "a warning in the note's place");
    CHECK([line.textColor isEqual:NSColor.systemOrangeColor] && row.showsReplaceButton, "with a button");
    page.tick("sort_library_selection", false);
    CHECK(!field.enabled && !row.showsReplaceButton, "none while the field is off");
    CHECK_TEXT(str(line.stringValue), patternTypoWarning(typo), "but the warning");
    page.tick("sort_library_selection", true);
    expect({"sort", "sort"}, "each click sorts");
    page.send(row.replaceButton);
    CHECK_TEXT(strings()[key], patternTypoFix(typo).fixed, "replaced and saved");
    expect({"sort"}, "sorted");
    for (const PatternNote &note : kPatternNotes) {
        page.type(field, note.field);
        CHECK_TEXT(row.showsNote ? str(row.label.stringValue) : std::string(), patternFieldNote(note.field, PatternUse::Sorting), "a note for sorting");
        CHECK_TEXT(str(line.stringValue), std::string(prefs_text::kLibrarySortNote), "under the page's own");
    }
}

void registration() {
    begin();
    std::vector<preferences_page_v2 *> pages;
    for (const auto &page : fake_host::services<preferences_page_v2>) pages.push_back(page.get());
    CHECK_EQ(pages.size(), (size_t)2, "two pages");
    std::sort(pages.begin(), pages.end(), [](auto *a, auto *b) { return std::string(a->get_name()) > b->get_name(); });
    CHECK_TEXT(std::string(pages[0]->get_name()), "SimPlaylist", "SimPlaylist");
    CHECK_TEXT(std::string(pages[1]->get_name()), "Behavior", "Behavior");
    CHECK_TEXT(std::string(pfc::print_guid(pages[0]->get_guid()).c_str()), str(SimPlaylistPreferencesPageGUIDString()), "its number");
    CHECK(str(SimPlaylistPreferencesPageGUIDString()).find("8A9E2C41-3B7D-4F52-9E1A-5C8B3D6F4E2A") != std::string::npos, "as ever");
    CHECK(pages[0]->get_parent_guid() == preferences_page::guid_display, "under Display");
    CHECK(pages[1]->get_parent_guid() == pages[0]->get_guid(), "under SimPlaylist");
    CHECK(std::string(pfc::print_guid(pages[1]->get_guid()).c_str()).find("9279F7A9-2F15-46E0-A78B-C5F79D1D5B79") != std::string::npos, "as ever");
    CHECK(pages[0]->get_sort_priority() == 0 && pages[1]->get_sort_priority() == 0, "by name");
    SimPlaylistShowPreferencesPage();
    SimPlaylistShowBehaviorPage();
    const Log want{std::string("preferences ") + pfc::print_guid(pages[0]->get_guid()).c_str(),
                   std::string("preferences ") + pfc::print_guid(pages[1]->get_guid()).c_str()};
    CHECK(fake_host::state().log == want, "opened by their numbers");
}

}  // namespace

int main(int argc, char **argv) {
    return runCases(argc, argv,
                    {{"main opening", mainOpening}, {"behavior opening", behaviorOpening}, {"main storing", mainStoring},
                     {"behavior storing", behaviorStoring}, {"enabling", enabling}, {"album art", albumArt},
                     {"preset fields", presetFields}, {"group pattern", groupPattern}, {"odd presets", oddPresets},
                     {"damaged presets", damagedPresets}, {"previews", previews}, {"pattern lines", patternLines},
                     {"layout lines", layoutLines},
                     {"welcome sheet", welcomeSheet}, {"browsing", browsing}, {"library sort", librarySort},
                     {"registration", registration}});
}
