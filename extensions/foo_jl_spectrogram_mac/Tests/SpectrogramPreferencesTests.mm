//
//  SpectrogramPreferencesTests.mm
//  foo_jl_spectrogram_mac
//
//  The preferences page, against the recorded text (fixtures/preferences.txt):
//  each control with its place, texts and choices, what it shows for several
//  stored settings, and what a change of it stores and shows elsewhere. Only
//  the size of text is a fixed rule, so that no font of the system decides it.
//  Run with JL_RECORD=1 to write the file again.
//

// TEST_DEPS: src/UI/SpectrogramPreferences.mm ../../shared/mac/MacBridge.mm

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include "spectrogram/tests/Recorded.h"
#include "StubServices.h"
#import "../src/UI/SpectrogramPreferences.h"
#import "../../../shared/ThemeColor.h"

__asm__(".linker_option \"-framework\", \"Cocoa\"");

extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView*, NSButton*) {}
extern "C" __attribute__((visibility("hidden"))) NSButton* JLSuiteGuideButton(NSButton*) { return [[NSButton alloc] init]; }

@interface NSCell (SpectrogramPreferencesTests)
@end
@implementation NSCell (SpectrogramPreferencesTests)
- (NSSize)jlt_cellSizeForBounds:(NSRect)r {
    return NSMakeSize(r.size.width, 14 * ceil(self.stringValue.length * 5.5 / r.size.width));
}
@end
@interface NSControl (SpectrogramPreferencesTests)
@end
@implementation NSControl (SpectrogramPreferencesTests)
- (void)jlt_sizeToFit { [self setFrameSize:NSMakeSize(7.0 * self.stringValue.length, 14)]; }
@end

// How the page tells the panels.
static void listenForSettings(void (^changed)()) {
    static jl::SettingsChanged::Token token = spectrogramSettingsChanged().add([changed](const jl::SettingsChange&) { changed(); });
}

namespace {
std::string g_text;
int g_told = 0;           // panels, of a change
std::map<std::string, int64_t>& stored() { return fb2k::configStore::get()->values; }

__attribute__((format(printf, 1, 2))) std::string text(const char* format, ...) {
    char line[600];
    va_list args;
    va_start(args, format);
    vsnprintf(line, sizeof line, format, args);
    va_end(args);
    return line;
}
void swap(Class type, SEL a, SEL b) {
    method_exchangeImplementations(class_getInstanceMethod(type, a), class_getInstanceMethod(type, b));
}
std::string str(NSString* s) { return s ? s.UTF8String : ""; }

NSView* pageOf(NSViewController* c) { return ((NSScrollView*)c.view).documentView; }
template <class T> std::vector<T*> all(NSViewController* c) {
    std::vector<T*> out;
    for (NSView* v in pageOf(c).subviews) if ([v isKindOfClass:[T class]]) out.push_back((T*)v);
    return out;
}
std::vector<NSTextField*> fields(NSViewController* c) {
    std::vector<NSTextField*> out;
    for (NSTextField* f : all<NSTextField>(c)) if (f.editable) out.push_back(f);
    return out;
}

// What a control or a label shows now.
std::string shown(NSView* v) {
    if ([v isKindOfClass:NSPopUpButton.class]) return "\"" + str(((NSPopUpButton*)v).titleOfSelectedItem) + "\"";
    if ([v isKindOfClass:NSColorWell.class]) return text("%08X", JLARGBFromColor(((NSColorWell*)v).color));
    if ([v isKindOfClass:NSSlider.class]) return text("%g", ((NSSlider*)v).doubleValue);
    if ([v isKindOfClass:NSButton.class]) return ((NSButton*)v).state == NSControlStateValueOn ? "on" : "off";
    if ([v isKindOfClass:NSTextField.class]) return "\"" + str(((NSTextField*)v).stringValue) + "\"";
    return "";
}
std::vector<std::string> shownAll(NSViewController* c) {
    std::vector<std::string> out;
    for (NSView* v in pageOf(c).subviews) out.push_back(shown(v));
    return out;
}

void notePage(NSViewController* c) {
    g_text += text("page %g x %g\n", pageOf(c).frame.size.width, pageOf(c).frame.size.height);
    for (NSView* v in pageOf(c).subviews) {
        const NSRect f = v.frame;
        std::string line = [v isKindOfClass:NSTextField.class] ? "text" : str(v.className);
        if (![v isKindOfClass:NSButton.class] || ((NSButton*)v).title.length > 0)
            line += text(" %g %g %g %g ", f.origin.x, f.origin.y, f.size.width, f.size.height);
        line += shown(v);
        if ([v isKindOfClass:NSPopUpButton.class])
            for (NSMenuItem* i in ((NSPopUpButton*)v).itemArray) line += i.separatorItem ? " |" : " [" + str(i.title) + "]";
        else if ([v isKindOfClass:NSButton.class]) line += " " + str(((NSButton*)v).title);
        if ([v isKindOfClass:NSSlider.class])
            line += text(" of %g to %g%s", ((NSSlider*)v).minValue, ((NSSlider*)v).maxValue, ((NSSlider*)v).continuous ? "" : " at the end");
        if ([v isKindOfClass:NSTextField.class]) {
            NSTextField* t = (NSTextField*)v;
            line += text(" size %g", t.font.pointSize);
            if ([t.textColor isEqual:NSColor.secondaryLabelColor]) line += " second";
            if (t.alignment == NSTextAlignmentRight) line += " right";
            if (NSNumberFormatter* n = t.formatter) line += text(" number %d to %d%s", n.minimum.intValue, n.maximum.intValue, n.allowsFloats ? " with parts" : "");
        }
        if (v.toolTip) line += " tip \"" + str(v.toolTip) + "\"";
        g_text += "  " + line + "\n";
    }
}
void noteShown(NSViewController* c) {
    for (NSView* v in pageOf(c).subviews)
        if ([v isKindOfClass:NSControl.class] && (![v isKindOfClass:NSTextField.class] || ((NSTextField*)v).editable
                                                  || ((NSTextField*)v).alignment == NSTextAlignmentRight))
            g_text += " " + shown(v);
    g_text += "\n";
}

SpectrogramPreferences* pageWith(std::vector<std::pair<const char*, int64_t>> settings) {
    stored().clear();
    for (const auto& [key, value] : settings) stored()[std::string("foo_jl_spectrogram.") + key] = value;
    SpectrogramPreferences* c = [SpectrogramPreferences new];
    (void)c.view;
    return c;
}

// Works a control as the user would, and notes what is stored and shown because of it.
void change(NSViewController* c, NSControl* control, const std::string& what) {
    const auto before = stored();
    const std::vector<std::string> old = shownAll(c);
    const int told = g_told;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [control.target performSelector:control.action withObject:control];
#pragma clang diagnostic pop
    std::string line = "  " + what + ":";
    for (const auto& [key, value] : stored()) {
        const auto was = before.find(key);
        if (was == before.end() || was->second != value) line += " " + key.substr(key.find('.') + 1) + text("=%lld", (long long)value);
    }
    line += " shown";
    const std::vector<std::string> now = shownAll(c);
    for (size_t i = 0; i < now.size(); ++i) if (now[i] != old[i]) line += text(" #%zu ", i) + now[i];
    line += text(" told %d\n", g_told - told);
    g_text += line;
}

void noteChanges() {
    SpectrogramPreferences* c = pageWith({});
    g_text += "changes\n";
    int n = 0;
    for (NSPopUpButton* p : all<NSPopUpButton>(c)) {
        for (NSInteger i = p.numberOfItems - 1; i >= 0; --i) {
            if ([p itemAtIndex:i].separatorItem) continue;
            [p selectItemAtIndex:i];
            change(c, p, text("menu %d item %ld", n, (long)i));
        }
        ++n;
    }
    n = 0;
    for (NSSlider* s : all<NSSlider>(c)) {
        for (double v : {s.minValue, s.maxValue, s.minValue + 7.4, s.minValue + 8.6, s.maxValue - 0.5}) {
            s.doubleValue = v;
            change(c, s, text("slider %d %g", n, v));
        }
        ++n;
    }
    n = 0;
    for (NSButton* b : all<NSButton>(c)) {
        if ([b isKindOfClass:NSPopUpButton.class] || b.title.length == 0) continue;
        for (int i = 0; i < 2; ++i) {
            b.state = b.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
            change(c, b, text("box %d", n));
        }
        ++n;
    }
    n = 0;
    NSPopUpButton* maps = all<NSPopUpButton>(c)[5];
    for (NSColorWell* w : all<NSColorWell>(c)) {
        [maps selectItemAtIndex:n < 2 ? 3 : 12];   // an edited ramp is no preset any more
        change(c, maps, "a preset");
        w.color = JLColorFromARGB(0xC0102030u + (uint32_t)n);
        change(c, w, text("colour %d", n));
        if (n == 1) {
            w.color = [NSColor colorWithSRGBRed:1 green:0.5 blue:0 alpha:1];
            change(c, w, text("colour %d, sRGB", n));
        }
        ++n;
    }
    // Both fields count, whichever sent it.
    const std::vector<NSTextField*> f = fields(c);
    for (auto [low, high, sender] : {std::tuple{@"30", @"18000", 0}, {@"40", @"17000", 1}, {@"2000", @"1000", 0}, {@"1000", @"1100", 1},
                                     {@"1000", @"1101", 1}, {@"", @"5000", 0}, {@"50", @"", 1}}) {
        f[0].stringValue = low;
        f[1].stringValue = high;
        change(c, f[(size_t)sender], text("range \"%s\" \"%s\" by %d", low.UTF8String, high.UTF8String, sender));
    }
}
}

TEST(thePageIsTheRecordedOne) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        swap(NSCell.class, @selector(cellSizeForBounds:), @selector(jlt_cellSizeForBounds:));
        class_addMethod(NSTextField.class, @selector(sizeToFit), class_getMethodImplementation(NSControl.class, @selector(jlt_sizeToFit)), "v@:");
        listenForSettings(^{ ++g_told; });
        SpectrogramPreferences* c = pageWith({});
        CHECK_EQ(str(c.preferencesTitle), "Spectrogram");
        notePage(c);
        CHECK(stored().empty());   // looking stores nothing
        const std::vector<std::vector<std::pair<const char*, int64_t>>> states = {
            {},
            {{"analysis_mode", 0}, {"fft_size", 16384}, {"window", 1}, {"channel", 3}, {"freq_scale", 2}, {"min_hz", 55}, {"max_hz", 12345},
             {"colormap", 12}, {"grid_opacity", 73}, {"top_db", -11}, {"range_db", 95}, {"slope_tenths", 45}, {"scroll_speed", 30},
             {"orientation", 0}, {"reverse_scroll", 1}, {"full_screen_orientation", 1}, {"show_freq_axis", 0}, {"show_legend", 0},
             {"freq_font_size", 8}, {"db_font_size", 16}, {"color_mode", 2}, {"custom_color_mid", 0xFF123456}, {"bg_color_light", 0x80FEDCBA},
             {"grid_color_dark", 0xFF00FF00}},
            // What no control offers
            {{"analysis_mode", 7}, {"fft_size", 3000}, {"window", 2}, {"channel", -1}, {"freq_scale", 3}, {"min_hz", 5}, {"max_hz", 200000},
             {"colormap", 23}, {"grid_opacity", 150}, {"top_db", -60}, {"range_db", 20}, {"slope_tenths", 10}, {"scroll_speed", 100},
             {"orientation", 2}, {"reverse_scroll", 5}, {"full_screen_orientation", 9}, {"show_freq_axis", -1}, {"freq_font_size", 7},
             {"db_font_size", 17}, {"color_mode", 3}},
            {{"colormap", -1}, {"top_db", 6}, {"range_db", 200}, {"grid_opacity", -4}, {"analysis_mode", 1}, {"fft_size", 4294969344}},
        };
        for (size_t i = 0; i < states.size(); ++i) {
            SpectrogramPreferences* page = pageWith(states[i]);
            g_text += text("state %zu:", i);
            noteShown(page);
        }
        noteChanges();
        jl::spectrogram::checkRecorded(__FILE__, "/fixtures/preferences.txt", g_text);
    }
}

TEST(thePagesRegistration) {
    CHECK_EQ(stub::services<preferences_page>().size(), 1u);
    preferences_page* page = stub::services<preferences_page>()[0];
    CHECK_EQ(page->get_name(), "Spectrogram");
    CHECK_EQ(page->get_guid().Data1, 0x8C4E1D27u);
    CHECK_EQ(page->get_parent_guid().Data1, preferences_page::guid_display.Data1);
}
