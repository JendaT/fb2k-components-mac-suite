//
//  WaveformPreferencesTests.mm
//  foo_wave_seekbar_mac
//
//  The preferences page, line by line against what was recorded in
//  Tests/fixtures/reference/preferences.txt: each control in two and in three
//  columns with its place, texts and choices, what it shows for several
//  stored settings, and what a change of it stores, shows elsewhere and tells
//  the seekbars; the cache's texts and buttons; BPM Analyzer missing. The same
//  with a GPU design in preferences-designs.txt. The size of text is a fixed
//  rule, so that no font of the system decides it.
//
//  WAVESEEK_RECORD=1 build/tests/WaveformPreferencesTests records anew.
//
// TEST_SDK: yes
// TEST_DEPS: ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacPrompts.mm
// TEST_LIBS: -framework Cocoa
//

#include "FakeHost.h"
#include "FakeServices.h"
#include "ReferenceLines.h"
#include "wave_seekbar/fb2k/MissingFiles.cpp"
#include "FakeDesigns.h"
#include "../src/Core/SdkNames.h"
#include "../src/Core/WaveformConfig.h"
#include "../src/UI/WaveformPreferences.mm"

#import <objc/runtime.h>

#include <atomic>
#include <cstdarg>

namespace config = waveform_config;

namespace {

std::string g_log;
int g_told = 0;                     // seekbars, of a change
int g_toldParams = 0;               // only the design

__attribute__((format(printf, 1, 2))) std::string text(const char *format, ...) {
    char line[900];
    va_list args;
    va_start(args, format);
    std::vsnprintf(line, sizeof line, format, args);
    va_end(args);
    return line;
}
void note(const std::string &line) { g_log += line + "\n"; }
std::string plain(NSString *s) { return s ? s.UTF8String : ""; }

// How the page tells the seekbars
void listenForSettings() {
    static jl::SettingsChanged::Token token = jl::wave_seekbar::settingsChanged().add([](const jl::SettingsChange &) { ++g_told; });
    static jl::SettingsChanged::Token params = jl::wave_seekbar::designParamsChanged().add([](const jl::SettingsChange &) { ++g_toldParams; });
    (void)token;
    (void)params;
}

}  // namespace

// MARK: - Sizes of text

@interface NSCell (WaveformPreferencesTests)
@end
@implementation NSCell (WaveformPreferencesTests)
- (NSSize)jlt_cellSizeForBounds:(NSRect)r {
    return NSMakeSize(r.size.width, 14 * std::ceil((double)self.stringValue.length * 5.5 / r.size.width));
}
@end
@interface NSControl (WaveformPreferencesTests)
@end
@implementation NSControl (WaveformPreferencesTests)
- (void)jlt_sizeToFit {
    const BOOL button = [self isKindOfClass:NSButton.class];
    [self setFrameSize:NSMakeSize(7.0 * (double)(button ? ((NSButton *)self).title : self.stringValue).length + (button ? 20 : 0), button ? 32 : 14)];
}
@end

// MARK: - What is beside the page

static NSModalResponse g_answer = NSAlertFirstButtonReturn;
@interface NSAlert (WaveformPreferencesTests)
@end
@implementation NSAlert (WaveformPreferencesTests)
- (NSModalResponse)jlt_runModal {
    std::string buttons;
    for (NSButton *b in self.buttons) buttons += " [" + plain(b.title) + "]";
    note("  alert: " + plain(self.messageText) + " | " + plain(self.informativeText) + buttons);
    return g_answer;
}
@end

extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView *, NSButton *) {}
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

static BOOL g_gate = NO;            // BPM Analyzer is missing, or was just installed
@implementation JLDependencyManager
+ (instancetype)managerForDescriptor:(JLDependencyDescriptor *)descriptor { return class_createInstance(self, 0); }
- (BOOL)needsGate { return g_gate; }
- (void)refresh {}
- (void)startInstallFromWindow:(NSWindow *)window {}
- (void)cancel {}
- (void)restartFoobar {}
- (void)openReleasesPage {}
- (void)resumeAfterLaunch {}
@end
@implementation JLDependencyGate
- (instancetype)initWithFrame:(NSRect)frame manager:(JLDependencyManager *)manager { return [super initWithFrame:frame]; }
- (CGFloat)preferredHeight { return 55; }
@end
JLDependencyManager *waveseekBpmDependency(void) {
    static JLDependencyManager *manager = [JLDependencyManager managerForDescriptor:(JLDependencyDescriptor *_Nonnull)(id)nil];
    return manager;
}

namespace {
template <class T> T &unused() { alignas(T) static char room[sizeof(T)]; return *reinterpret_cast<T *>(room); }
WaveformService::CacheStats g_stats{};
WaveformStore::MissingFilesResult g_missing{};
std::atomic<int> g_removals{ 0 };
std::atomic<bool> g_removalOnMain{ false };
}  // namespace
jl::wave_seekbar::WaveformScanner::WaveformScanner() = default;
jl::wave_seekbar::WaveformScanner::~WaveformScanner() {}
WaveformService::WaveformService() : m_scanner(unused<jl::wave_seekbar::WaveformScanner>()), m_cache(unused<WaveformStore>()) {}
WaveformService::~WaveformService() {}
WaveformService &jl::wave_seekbar::getWaveformService() {
    static WaveformService service;
    return service;
}
WaveformService::CacheStats WaveformService::getCacheStats() const { return g_stats; }
void WaveformService::clearCache() {
    note("  service: cache cleared");
    g_stats = {};
}
WaveformStore::MissingFilesResult WaveformService::removeMissingFiles() {
    ++g_removals;
    g_removalOnMain = NSThread.isMainThread;
    return g_missing;
}

class AnyGrids : public jl_beatgrid {
public:
    status_t get_status(const metadb_handle_ptr &) override { return not_analysed; }
    bool get(const metadb_handle_ptr &, jl_beatgrid_summary &, pfc::array_t<jl_beat_region> &, pfc::array_t<jl_bar_stat> &) override { return false; }
    bool get_sections(const metadb_handle_ptr &, pfc::array_t<jl_grid_section> &, pfc::array_t<jl_bar_stat> &) override { return false; }
    void request(const metadb_handle_ptr &, bool) override {}
    void add_notify(jl_beatgrid_notify::ptr) override {}
    void remove_notify(jl_beatgrid_notify::ptr) override {}
};
static service_impl_single_t<AnyGrids> g_grids;

namespace {

// MARK: - What is noted

std::map<std::string, int64_t> &stored() { return fakehost::store.values; }
NSView *pageOf(NSViewController *c) { return ((NSScrollView *)c.view).documentView; }
template <class T> std::vector<T *> all(NSViewController *c) {
    std::vector<T *> out;
    for (NSView *v in pageOf(c).subviews) if ([v isKindOfClass:[T class]]) out.push_back((T *)v);
    return out;
}
std::vector<NSTextField *> fields(NSViewController *c) {
    std::vector<NSTextField *> out;
    for (NSTextField *f : all<NSTextField>(c)) if (f.editable) out.push_back(f);
    return out;
}

// What a control or a label shows now
std::string shown(NSView *v) {
    std::string out;
    if ([v isKindOfClass:NSPopUpButton.class]) out = "\"" + plain(((NSPopUpButton *)v).titleOfSelectedItem) + "\"";
    else if ([v isKindOfClass:NSColorWell.class]) out = text("%08X", JLARGBFromColor(((NSColorWell *)v).color));
    else if ([v isKindOfClass:NSSlider.class]) out = text("%g", ((NSSlider *)v).doubleValue);
    else if ([v isKindOfClass:NSButton.class]) out = ((NSButton *)v).state == NSControlStateValueOn ? "on" : "off";
    else if ([v isKindOfClass:NSTextField.class]) out = "\"" + plain(((NSTextField *)v).stringValue) + "\"";
    if ([v isKindOfClass:NSControl.class] && !((NSControl *)v).enabled) out += " grey";
    return out;
}
std::vector<std::string> shownAll(NSViewController *c) {
    std::vector<std::string> out;
    for (NSView *v in pageOf(c).subviews) out.push_back(shown(v));
    return out;
}

void notePage(NSViewController *c) {
    note(text("page %g x %g", pageOf(c).frame.size.width, pageOf(c).frame.size.height));
    for (NSView *v in pageOf(c).subviews) {
        const NSRect f = v.frame;
        std::string line = [v isKindOfClass:NSTextField.class] ? "text" : plain(v.className);
        if (![v isKindOfClass:NSButton.class] || ((NSButton *)v).title.length > 0) {
            line += text(" %g %g %g %g ", f.origin.x, f.origin.y, f.size.width, f.size.height);
        }
        line += shown(v);
        if ([v isKindOfClass:NSPopUpButton.class]) {
            for (NSMenuItem *i in ((NSPopUpButton *)v).itemArray) line += i.separatorItem ? " |" : " [" + plain(i.title) + "]";
            line += text(" size %g", ((NSControl *)v).font.pointSize);
        } else if ([v isKindOfClass:NSButton.class]) {
            line += " " + plain(((NSButton *)v).title) + text(" size %g", ((NSControl *)v).font.pointSize);
        }
        if ([v isKindOfClass:NSSlider.class]) {
            NSSlider *s = (NSSlider *)v;
            line += text(" of %g to %g%s%s", s.minValue, s.maxValue, s.continuous ? "" : " at the end", s.controlSize == NSControlSizeSmall ? " small" : "");
        }
        if ([v isKindOfClass:NSTextField.class]) {
            NSTextField *t = (NSTextField *)v;
            line += text(" size %g", t.font.pointSize);
            if ([t.textColor isEqual:NSColor.secondaryLabelColor]) line += " second";
            if (t.alignment == NSTextAlignmentRight) line += " right";
            if (NSNumberFormatter *n = t.formatter) line += text(" number %d to %d%s", n.minimum.intValue, n.maximum.intValue, n.allowsFloats ? " with parts" : "");
        }
        if (v.toolTip) line += " tip \"" + plain(v.toolTip) + "\"";
        note("  " + line);
    }
}
// Every control and every text that changes
void noteShown(const std::string &title, NSViewController *c) {
    std::string line = title + ":";
    for (const std::string &s : shownAll(c)) if (!s.empty() && s.size() < 140) line += " " + s;
    note(line);
}

WaveformPreferences *pageWith(std::vector<std::pair<const char *, int64_t>> settings) {
    stored().clear();
    for (const auto &[key, value] : settings) stored()[std::string("foo_wave_seekbar.") + key] = value;
    WaveformPreferences *c = [WaveformPreferences new];
    (void)c.view;
    return c;
}

// Works a control as the user would, and notes what is stored and shown because of it
void change(NSViewController *c, NSControl *control, const std::string &what) {
    const auto before = stored();
    const std::vector<std::string> old = shownAll(c);
    const int told = g_told, params = g_toldParams;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [control.target performSelector:control.action withObject:control];
#pragma clang diagnostic pop
    std::string line = "  " + what + ":";
    for (const auto &[key, value] : stored()) {
        const auto was = before.find(key);
        if (was == before.end() || was->second != value) line += " " + key.substr(key.find('.') + 1) + text("=%lld", (long long)value);
    }
    line += " shown";
    const std::vector<std::string> now = shownAll(c);
    for (size_t i = 0; i < now.size(); ++i) if (now[i] != old[i]) line += text(" #%zu ", i) + now[i];
    if (g_toldParams != params) line += text(" told the design %d", g_toldParams - params);
    note(line + text(" told %d", g_told - told));
}

void changes() {
    WaveformPreferences *c = pageWith({});
    note("== changes");
    int n = 0;
    for (NSPopUpButton *p : all<NSPopUpButton>(c)) {
        for (NSInteger i = p.numberOfItems - 1; i >= 0; --i) {
            [p selectItemAtIndex:i];
            change(c, p, text("menu %d item %ld", n, (long)i));
        }
        ++n;
    }
    n = 0;
    for (NSSlider *s : all<NSSlider>(c)) {
        for (double v : { s.minValue, s.maxValue, s.minValue + 7.4, s.minValue + 8.6, s.maxValue - 0.5, s.minValue + 10.5 }) {
            s.doubleValue = v;
            change(c, s, text("slider %d at %g", n, v));
        }
        ++n;
    }
    // What a switch greys out depends on a menu too
    NSPopUpButton *effects = nil;
    for (NSPopUpButton *p : all<NSPopUpButton>(c)) if ([p itemWithTitle:@"Scanline"]) effects = p;
    for (NSString *effect in @[ @"None", @"Particles (experimental)", @"Glow" ]) {
        [effects selectItemWithTitle:effect];
        change(c, effects, "effect " + plain(effect));
    }
    n = 0;
    for (NSButton *b : all<NSButton>(c)) {
        if ([b isKindOfClass:NSPopUpButton.class] || b.title.length == 0 || [b.title hasPrefix:@"Clear"]) continue;
        for (int i = 0; i < 2; ++i) {
            b.state = b.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
            change(c, b, text("box %d", n));
        }
        ++n;
    }
    n = 0;
    NSPopUpButton *themes = nil;
    for (NSPopUpButton *p : all<NSPopUpButton>(c)) if ([p itemWithTitle:@"Nord"]) themes = p;
    for (NSColorWell *w : all<NSColorWell>(c)) {
        [themes selectItemWithTitle:@"Nord"];
        change(c, themes, "a preset");
        NSColor *before = w.color;
        w.color = JLColorFromARGB(0xC0102030u + (uint32_t)n);
        change(c, w, text("colour %d", n));
        w.color = before;
        change(c, w, text("colour %d as it was", n));
        ++n;
    }
    n = 0;
    for (NSTextField *f : fields(c)) {
        for (NSString *typed in @[ @"1", @"77", @"" ]) {
            f.stringValue = typed;
            change(c, f, text("field %d \"%s\"", n, typed.UTF8String));
        }
        ++n;
    }
}

void waitForRemoval(int removals) {
    __block bool done = false;
    while (g_removals < removals) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    // The page hears of it on the main queue; twice, for a task that posts another
    for (int i = 0; i < 2; ++i) {
        done = false;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ dispatch_async(dispatch_get_main_queue(), ^{ done = true; }); });
        while (!done) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    }
}

NSButton *buttonNamed(NSViewController *c, NSString *title) {
    for (NSButton *b : all<NSButton>(c)) if ([b.title isEqualToString:title]) return b;
    return nil;
}
std::string status(NSViewController *c) {
    for (NSTextField *f : all<NSTextField>(c)) if ([f.stringValue hasPrefix:@"Cache: "]) return plain(f.stringValue);
    return "no status";
}

void cache() {
    note("== the cache");
    for (const size_t bytes : { (size_t)0, (size_t)512, (size_t)1023, (size_t)1536, (size_t)2560, (size_t)1048575, (size_t)1048576, (size_t)1310720,
                                (size_t)3407872, (size_t)5746982912 }) {
        g_stats = {};
        g_stats.totalSizeBytes = bytes;
        g_stats.entryCount = bytes / 1000;
        g_stats.detailCount = bytes % 5;
        note(text("%zu bytes: ", bytes) + status(pageWith({})));
    }
    WaveformPreferences *c = pageWith({});
    g_answer = NSAlertSecondButtonReturn;
    change(c, buttonNamed(c, @"Clear Cache"), "clear, then not");
    g_answer = NSAlertFirstButtonReturn;
    change(c, buttonNamed(c, @"Clear Cache"), "clear");

    int removals = 0;
    using Missing = WaveformStore::MissingFilesResult;
    for (const auto &[entries, bytes] : { std::pair<size_t, size_t>{ 0, 0 }, { 1, 2048 }, { 12, 3000000 } }) {
        Missing m{};
        m.entriesRemoved = entries;
        m.bytesRemoved = bytes;
        g_missing = m;
        NSButton *button = buttonNamed(c, @"Clear Missing Files");
        change(c, button, "clear missing files");
        change(c, button, "again at once");
        g_stats.entryCount = 100 - entries;
        waitForRemoval(++removals);
        note(text("  removed %d times, on the main thread: %d, the button %s, ", g_removals.load(), g_removalOnMain.load(), button.enabled ? "on" : "grey") + status(c));
    }

    // The page is built again meanwhile, and another one opened
    change(c, buttonNamed(c, @"Clear Missing Files"), "clear missing files");
    c.view.frame = NSMakeRect(0, 0, 1000, 600);
    [c viewDidLayout];
    note(text("  in three columns the button is %s", buttonNamed(c, @"Clear Missing Files").enabled ? "on" : "grey"));
    WaveformPreferences *next = pageWith({});
    note(text("  and on the next page %s", buttonNamed(next, @"Clear Missing Files").enabled ? "on" : "grey"));
    waitForRemoval(++removals);
    note(text("  then %s here, %s there", buttonNamed(next, @"Clear Missing Files").enabled ? "on" : "grey",
              buttonNamed(c, @"Clear Missing Files").enabled ? "on" : "grey"));
    // No page left to tell
    @autoreleasepool {
        WaveformPreferences *last = pageWith({});
        change(last, buttonNamed(last, @"Clear Missing Files"), "clear missing files");
    }
    waitForRemoval(++removals);
    note(text("  a page afterwards: %s", buttonNamed(pageWith({}), @"Clear Missing Files").enabled ? "on" : "grey"));
}

void pages() {
    WaveformPreferences *c = pageWith({});
    note("title " + plain(c.preferencesTitle));
    note("== two columns");
    notePage(c);
    CHECK(stored().empty(), "looking stores nothing");
    c.view.frame = NSMakeRect(0, 0, 977, 600);
    [c viewDidLayout];
    note(text("977 points: %g wide", pageOf(c).frame.size.width));
    c.view.frame = NSMakeRect(0, 0, 978, 600);
    [c viewDidLayout];
    note("== three columns");
    notePage(c);
    c.view.frame = NSMakeRect(0, 0, 700, 600);
    [c viewDidLayout];
    note(text("700 points: %g wide", pageOf(c).frame.size.width));

    note("== stored settings");
    const std::vector<std::vector<std::pair<const char *, int64_t>>> states = {
        { { "waveform_style", 3 }, { "gradient_bands", 32 }, { "body_tint", 2 }, { "display_mode", 2 }, { "hover_readout", 0 }, { "readout_position", 2 },
          { "loudness_summary", 0 }, { "clip_markers", 0 }, { "clip_marker_opacity", 35 }, { "overlay_text_size", 10 }, { "time_ruler", 1 },
          { "level_scale", 0 }, { "shade_played", 0 }, { "played_dimming", 80 }, { "cursor_effect", 4 }, { "bpm_sync", 1 }, { "cursor_time", 1 },
          { "glass_background", 1 }, { "color_mode", 2 }, { "zoom_enabled", 0 }, { "zoom_detail", 1 }, { "phrase_markers", 1 }, { "phrase_length", 16 },
          { "phrase_break_colours", 0 }, { "phrase_follow_grid", 0 }, { "controls_mode", 1 }, { "zoom_follow", 2 }, { "mixer_output_buffer_ms", 0 },
          { "cache_size_mb", 512 }, { "cache_retention_days", 30 }, { "wave_color_light", 0xFF5E81AC }, { "bg_color_light", 0xFFECEFF4 },
          { "wave_color_dark", 0xFF88C0D0 }, { "bg_color_dark", 0xFF2E3440 }, { "lock_relative", 0 } },
        // What no control offers
        { { "waveform_style", 7 }, { "gradient_bands", 5 }, { "body_tint", 3 }, { "display_mode", 3 }, { "readout_position", 9 }, { "loudness_summary", -1 },
          { "clip_marker_opacity", 5 }, { "overlay_text_size", 11 }, { "played_dimming", 140 }, { "cursor_effect", 5 }, { "color_mode", 7 },
          { "phrase_length", 64 }, { "controls_mode", 3 }, { "zoom_follow", -4 }, { "mixer_output_buffer_ms", 75 }, { "cache_size_mb", 99999 },
          { "cache_retention_days", 0 }, { "hover_readout", 2 }, { "phrase_markers", -1 }, { "wave_color_light", -1 } },
        { { "waveform_style", -1 }, { "gradient_bands", 4294967304 }, { "body_tint", -1 }, { "display_mode", -1 }, { "readout_position", -1 },
          { "loudness_summary", 5 }, { "clip_marker_opacity", 200 }, { "overlay_text_size", 4294967306 }, { "played_dimming", -3 }, { "cursor_effect", 10 },
          { "color_mode", -1 }, { "controls_mode", -1 }, { "zoom_follow", 8 }, { "mixer_output_buffer_ms", -1 }, { "cache_size_mb", -5 },
          { "wave_color_dark", 4294967296 + 0x12345678 } },
        { { "waveform_style", 0 }, { "gradient_bands", 0 }, { "cursor_effect", -1 }, { "display_mode", 1 } },
        { { "waveform_style", 1 }, { "cursor_effect", 7 } },
        { { "waveform_style", 2 }, { "cursor_effect", 9 }, { "clip_markers", 0 } },
        { { "waveform_style", 5 }, { "cursor_effect", 1 } },
        { { "waveform_style", 6 }, { "cursor_effect", 2 } },
    };
    for (size_t i = 0; i < states.size(); ++i) {
        const auto before = states[i].size();
        noteShown(text("state %zu", i), pageWith(states[i]));
        CHECK(stored().size() == before, "looking stores nothing");
    }
}

// A choice that gives the page other rows, once it is built again
void choose(NSViewController *c, NSString *title) {
    for (NSPopUpButton *p : all<NSPopUpButton>(c)) {
        if (![p itemWithTitle:title]) continue;
        [p selectItemWithTitle:title];
        change(c, p, "choose " + plain(title));
        break;
    }
    __block bool done = false;
    dispatch_async(dispatch_get_main_queue(), ^{ done = true; });
    while (!done) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
}

void designPages() {
    WaveformPreferences *c = pageWith({ { "render_category", 7 }, { "render_param.moon.tilt", -45500000 }, { "render_param.moon.glow", 9000000 }, { "render_quality", 1 } });
    note("== two columns");
    notePage(c);
    CHECK(stored().size() == 4, "looking stores nothing");
    c.view.frame = NSMakeRect(0, 0, 978, 600);
    [c viewDidLayout];
    note("== three columns");
    notePage(c);
    note("== changes");
    int n = 0;
    for (NSSlider *s : all<NSSlider>(c)) {
        const double span = s.maxValue - s.minValue;
        for (const double part : { 0.0, 0.123456, 0.5, 0.98765, 1.0 }) {
            s.doubleValue = s.minValue + part * span;
            change(c, s, text("slider %d at %g", n, part));
        }
        ++n;
    }
    for (NSButton *b : all<NSButton>(c)) if ([b.title isEqualToString:@"Reset to Defaults"]) change(c, b, "reset");
    for (NSPopUpButton *p : all<NSPopUpButton>(c)) {
        if (![p itemWithTitle:@"High"]) continue;
        for (NSString *quality in @[ @"High", @"Normal" ]) {
            [p selectItemWithTitle:quality];
            change(c, p, plain(quality));
        }
    }
    for (NSString *title in @[ @"Dawn", @"Light", @"Signal", @"Classic", @"Cosmos" ]) {
        choose(c, title);
        note("then");
        notePage(c);
    }
    note("== stored settings");
    noteShown("a design of another category", pageWith({ { "render_category", 7 }, { "render_design_Cosmos", 3 } }));
    noteShown("the second", pageWith({ { "render_category", 7 }, { "render_design_Cosmos", 24 }, { "render_quality", 5 } }));
    noteShown("no such category", pageWith({ { "render_category", 8 } }));
    noteShown("nor this", pageWith({ { "render_category", -1 } }));
    // Built again when nobody shows it any more
    @autoreleasepool {
        WaveformPreferences *last = pageWith({});
        for (NSPopUpButton *p : all<NSPopUpButton>(last)) {
            if (![p itemWithTitle:@"Cosmos"]) continue;
            [p selectItemWithTitle:@"Cosmos"];
            change(last, p, "choose and go");
        }
    }
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, false);
}

void swap(Class type, SEL a, SEL b) {
    method_exchangeImplementations(class_getInstanceMethod(type, a), class_getInstanceMethod(type, b));
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        swap(NSCell.class, @selector(cellSizeForBounds:), @selector(jlt_cellSizeForBounds:));
        swap(NSAlert.class, @selector(runModal), @selector(jlt_runModal));
        const IMP size = class_getMethodImplementation(NSControl.class, @selector(jlt_sizeToFit));
        class_replaceMethod(NSTextField.class, @selector(sizeToFit), size, "v@:");
        class_replaceMethod(NSButton.class, @selector(sizeToFit), size, "v@:");
        fakehost::start();
        fakehost::services.emplace_back(jl_beatgrid::class_guid, &g_grids);
        listenForSettings();
        pages();
        changes();
        cache();

        fakehost::services.clear();
        g_gate = YES;
        g_stats = {};
        note("== without BPM Analyzer");
        WaveformPreferences *c = pageWith({ { "phrase_markers", 1 } });
        noteShown("shown", c);
        for (NSView *v in pageOf(c).subviews) {
            if (![v isKindOfClass:JLDependencyGate.class]) continue;
            note(text("the gate at %g %g %g %g of a page %g high", v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height,
                      pageOf(c).frame.size.height));
        }
        for (NSButton *b : all<NSButton>(c)) if ([b.title isEqualToString:@"Phrase markers"]) change(c, b, "the markers' switch");
        referencelines::compare("preferences.txt", g_log);

        g_log.clear();
        g_gate = NO;
        fakehost::services.emplace_back(jl_beatgrid::class_guid, &g_grids);
        designPages();
        referencelines::compare("preferences-designs.txt", g_log);

        TEST_CASE("registration");
        service_impl_single_t<waveform_preferences_page> page;
        CHECK(std::string(page.get_name()) == "Waveform Seekbar", "the page's name");
        CHECK(pfc::print_guid(page.get_guid()).equals("ABCD1234-5678-9ABC-DEF0-123456789ABC"), "its GUID");
        CHECK(page.get_parent_guid() == preferences_page::guid_display, "under Display");
    }
    return testsupport::summarize("WaveformPreferencesTests");
}
