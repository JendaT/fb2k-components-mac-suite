//
//  PreferencesReferenceTests.mm
//  foo_jl_vectorscope_mac
//
//  Compares the preferences page with what it was when fixtures/ was recorded:
//  its controls in order, with places, texts and ranges; what they show for
//  each stored value; and what each of them stores, changes on the page and
//  announces when it is used. The real page runs here on a fake SDK, in a
//  window that is never shown. How to record: Reference.h.
//
//  With JL_PICTURES=<folder> it also saves pictures of the page, to look at.
//  They depend on the user's system settings, so none are kept.
//
// TEST_DEPS: src/UI/VectorscopePreferences.mm
// TEST_DEPS: ../../core/vectorscope/fb2k/ScopeHost.cpp ../../core/fb2k/SdkServices.cpp
//

#import <Cocoa/Cocoa.h>
#include "Reference.h"
#include "vectorscope/fb2k/ScopeHost.h"
#import "../src/UI/VectorscopePreferences.h"
#import "../../../shared/ThemeColor.h"
#include <vector>

// The suite's download button isn't part of the page's own code.
extern "C" void JLSuiteAddButton(NSView *, NSButton *) {}
extern "C" NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

namespace {

int g_announced = 0;

class Page {
public:
    Page() {
        _controller = [[VectorscopePreferences alloc] init];
        _window = [[NSWindow alloc] initWithContentRect:_controller.view.frame styleMask:NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered defer:YES];
        _window.releasedWhenClosed = NO;
        [_window.contentView addSubview:_controller.view];
    }
    ~Page() { [_controller.view removeFromSuperview]; }

    NSArray<NSView *> *views() { return _controller.view.subviews; }
    NSView *root() { return _controller.view; }
    NSString *title() { return _controller.preferencesTitle; }

    // Return pressed in the field after typing.
    void type(NSTextField *field, NSString *text) {
        [_window makeFirstResponder:field];
        NSTextView *editor = (NSTextView *)field.currentEditor;
        [editor selectAll:nil];
        [editor insertText:text replacementRange:editor.selectedRange];
        [editor doCommandBySelector:@selector(insertNewline:)];
        // A refused text stays; Escape or another field would do this.
        [field abortEditing];
    }

private:
    VectorscopePreferences *_controller;
    NSWindow *_window;
};

std::string number(double v) {
    char text[40];
    snprintf(text, sizeof text, "%.9g", v);
    return text;
}
std::string quoted(NSString *s) { return s ? "\"" + std::string(s.UTF8String) + "\"" : "none"; }
std::string kind(NSView *v) {
    if ([v isKindOfClass:NSPopUpButton.class]) return "popup";
    if ([v isKindOfClass:NSButton.class]) return ((NSButton *)v).bezelStyle == NSBezelStyleHelpButton ? "help" : "checkbox";
    if ([v isKindOfClass:NSSlider.class]) return "slider";
    if ([v isKindOfClass:NSColorWell.class]) return "well";
    if ([v isKindOfClass:NSTextField.class]) return ((NSTextField *)v).editable ? "field" : "label";
    return NSStringFromClass(v.class).UTF8String;
}

// What doesn't change while the page is open. The widths of labels follow the system's font, so they are left out.
std::string made(NSView *v) {
    const std::string k = kind(v);
    std::string s = k;
    if (k != "help") s += " at " + number(v.frame.origin.x) + " " + number(v.frame.origin.y);
    if (k != "help" && k != "label") s += " size " + number(v.frame.size.width) + " " + number(v.frame.size.height);
    if (k == "label") {
        NSTextField *l = (NSTextField *)v;
        s += " font " + number(l.font.pointSize) + ([l.textColor isEqual:NSColor.secondaryLabelColor] ? " secondary" : "");
        s += l.selectable ? " selectable" : "";
    }
    if (k == "popup") {
        for (NSMenuItem *i in ((NSPopUpButton *)v).itemArray) s += " [" + std::string(i.title.UTF8String) + "]";
    }
    if (k == "slider") {
        NSSlider *c = (NSSlider *)v;
        s += " from " + number(c.minValue) + " to " + number(c.maxValue) + (c.continuous ? " continuous" : "");
    }
    if (k == "field") {
        NSNumberFormatter *f = ((NSTextField *)v).formatter;
        s += " from " + number(f.minimum.doubleValue) + " to " + number(f.maximum.doubleValue) + (f.allowsFloats ? " floats" : " whole");
    }
    if (k == "checkbox") s += " " + quoted(((NSButton *)v).title);
    if (v.toolTip.length) s += " tip " + quoted(v.toolTip);
    return s;
}

std::string shown(NSView *v) {
    const std::string k = kind(v);
    std::string s;
    if (k == "label" || k == "field") s = quoted(((NSTextField *)v).stringValue);
    if (k == "popup") s = quoted(((NSPopUpButton *)v).titleOfSelectedItem);
    if (k == "slider") s = number(((NSSlider *)v).doubleValue);
    if (k == "checkbox") s = ((NSButton *)v).state == NSControlStateValueOn ? "on" : "off";
    if (k == "well") {
        char text[16];
        snprintf(text, sizeof text, "%08X", JLARGBFromColor(((NSColorWell *)v).color));
        s = text;
    }
    if (k != "label" && [v isKindOfClass:NSControl.class] && !((NSControl *)v).enabled) s += " disabled";
    return s;
}
std::vector<std::string> shown(Page& page) {
    std::vector<std::string> all;
    for (NSView *v in page.views()) all.push_back(shown(v));
    return all;
}
std::string changes(const std::vector<std::string>& from, const std::vector<std::string>& to) {
    std::string s;
    for (size_t i = 0; i < from.size() && i < to.size(); ++i) {
        if (from[i] != to[i]) s += " | " + std::to_string(i) + " " + to[i];
    }
    return s;
}

void store(const std::map<std::string, int64_t>& settings) {
    fake::store.clear();
    for (const auto& s : settings) fake::store["foo_jl_vectorscope." + s.first] = s.second;
}

void testPage() {
    g_context = "page";
    store({});
    Page page;
    std::string text = "title " + quoted(page.title()) + "\nsize " + number(page.root().frame.size.width) + " " +
                       number(page.root().frame.size.height) + (page.root().flipped ? " flipped" : "") + "\n";
    int i = 0;
    for (NSView *v in page.views()) text += std::to_string(i++) + " " + made(v) + " : " + shown(v) + "\n";
    CHECK(fake::store.empty(), "an opened page stores nothing");
    compareText(text, "page.txt");
}

// One line for each stored value: what the page then shows, against an empty store.
void testStoredValues() {
    g_context = "stored values";
    store({});
    std::string text;
    Page empty;
    const auto defaults = shown(empty);
    for (const StoredValues& row : kStoredValues) {
        // Pages that are still there slow the next ones down: every popup watches the menus.
        for (int64_t value : row.values) @autoreleasepool {
            store({ { row.key, value } });
            Page page;
            text += std::string(row.key) + " " + std::to_string(value) + " :" + changes(defaults, shown(page)) + "\n";
        }
    }
    // Between two of the slider's steps.
    for (const auto& [key, value] : std::map<std::string, int64_t>{ { "dot_size", 23 }, { "correlation_range_hold_ms", 250 } }) {
        store({ { key, value } });
        Page page;
        text += key + " " + std::to_string(value) + " :" + changes(defaults, shown(page)) + "\n";
    }
    compareText(text, "page-stored.txt");
}

class Script {
public:
    explicit Script(const std::map<std::string, int64_t>& settings) {
        store(settings);
        _page = std::make_unique<Page>();
        text = "open";
        for (const auto& s : settings) text += " " + s.first + " " + std::to_string(s.second);
        text += "\n";
    }
    NSView *view(const std::string& ofKind, int index) {
        for (NSView *v in _page->views()) {
            if (kind(v) == ofKind && index-- == 0) return v;
        }
        printf("FAIL no %s %d\n", ofKind.c_str(), index);
        exit(1);
    }
    void send(const std::string& what, NSControl *c) {
        step(what, [&] { [c sendAction:c.action to:c.target]; });
    }
    void choose(int popup, int item) {
        NSPopUpButton *p = (NSPopUpButton *)view("popup", popup);
        [p selectItemAtIndex:item];
        send("choose " + std::to_string(popup) + " " + p.titleOfSelectedItem.UTF8String, p);
    }
    void slide(int slider, double value) {
        NSSlider *s = (NSSlider *)view("slider", slider);
        s.doubleValue = value;
        send("slide " + std::to_string(slider) + " " + number(value), s);
    }
    void click(int checkbox) {
        NSButton *b = (NSButton *)view("checkbox", checkbox);
        step("click " + std::to_string(checkbox), [&] { [b performClick:nil]; });
    }
    void pick(int well, uint32_t argb) {
        NSColorWell *w = (NSColorWell *)view("well", well);
        w.color = JLColorFromARGB(argb);
        send("pick " + std::to_string(well), w);
    }
    void type(int field, const char* what) {
        NSTextField *f = (NSTextField *)view("field", field);
        step("type " + std::to_string(field) + " \"" + what + "\"", [&] { _page->type(f, [NSString stringWithUTF8String:what]); });
    }
    std::string text;

private:
    // What was stored, how often it was announced, what else the page shows.
    void step(const std::string& what, const std::function<void()>& act) {
        const auto before = fake::store;
        const auto page = shown(*_page);
        g_announced = 0;
        act();
        text += "  " + what + " : announced " + std::to_string(g_announced);
        for (const auto& s : fake::store) {
            const auto old = before.find(s.first);
            if (old == before.end() || old->second != s.second) text += " " + s.first.substr(s.first.find('.') + 1) + "=" + std::to_string(s.second);
        }
        text += changes(page, shown(*_page)) + "\n";
    }
    std::unique_ptr<Page> _page;
};

void testActions() {
    g_context = "actions";
    std::string text;
    {
        Script s({});
        const int items[] = { 2, 2, 2, 2, 5, 15, 3 };
        for (int p = 0; p < 7; ++p) {
            for (int i = 0; i < items[p]; ++i) s.choose(p, i);
        }
        text += s.text;
    }
    {
        Script s({ { "draw_mode", 1 }, { "auto_gain", 0 } });
        const double ends[][2] = { { 1, 16 }, { 20, 2000 }, { 0, 100 }, { 0, 36 }, { 4, 24 }, { 100, 3000 }, { 0, 5000 }, { 0, 100 } };
        for (int i = 0; i < 8; ++i) {
            const double low = ends[i][0], high = ends[i][1], middle = std::floor((low + high) / 2);
            for (double v : { low, low + 0.4, low + 0.6, low + 1, middle + 0.5, middle + 0.99, high - 0.01, high }) s.slide(i, v);
        }
        // The slider of the range's hold cuts to tenths of a second.
        for (double v : { 99.9, 100.0, 149.0, 150.0, 250.0, 1234.5, 4999.0 }) s.slide(6, v);
        text += s.text;
    }
    {
        Script s({});
        for (int i = 0; i < 5; ++i) {
            s.click(i);
            s.click(i);
        }
        text += s.text;
    }
    {
        // The bands' controls stay on while either the trace or the meter uses them.
        Script s({ { "trace_color_mode", 0 } });
        s.click(1);
        s.choose(2, 1);
        s.choose(2, 0);
        s.click(1);
        s.choose(3, 0);
        s.choose(3, 1);
        text += s.text;
    }
    {
        Script s({});
        for (int i = 0; i < 12; ++i) s.pick(i, 0x80402010u + (uint32_t)i);
        // A theme's own colours, one by one, end as that theme.
        s.choose(5, 5);
        s.pick(0, 0xFF000000u);
        s.pick(0, 0xFF2E7DD1u);
        s.choose(5, 0);
        text += s.text;
    }
    {
        Script s({});
        for (const char* t : { "300", "40", "39", "1000", "1001", "12.5", "", "-1", "abc", "0300", " 200", "1e2" }) s.type(0, t);
        for (const char* t : { "4000", "1000", "999", "12000", "12001", "12,000", "" }) s.type(1, t);
        text += s.text;
    }
    {
        // Either field stores both, as they are shown.
        Script s({ { "xover_low_hz", 7 }, { "xover_high_hz", 99999 } });
        s.type(0, "200");
        text += s.text;
        Script t({ { "xover_low_hz", 7 } });
        t.type(1, "3000");
        text += t.text;
    }
    {
        // Stored numbers that the page has no item for.
        Script s({ { "draw_mode", 7 }, { "trace_color_mode", 9 }, { "correlation_mode", -3 }, { "dot_size", 23 } });
        s.click(1);
        s.click(1);
        s.slide(1, 100);
        text += s.text;
    }
    compareText(text, "page-actions.txt");
}

// Only an emptied field stores 0.
void testTypedZero() {
    g_context = "typed zero";
    Script s({});
    for (int field : { 0, 1 }) {
        s.type(field, "0");
        CHECK(fake::store.empty(), "a typed 0 is refused");
        CHECK_EQ(g_announced, 0, "and not announced");
    }
}

void testRegistration() {
    g_context = "registration";
    CHECK_EQ(preferences_page::all().size(), 1, "one page");
    CHECK(guidText(preferences_page::all().at(0)->get_guid()) == "{24282F1C-E338-43FA-BCAA-310DCBC5DDA4}", "the page's id");
}

void savePictures(NSString *folder) {
    for (const bool dark : { false, true }) {
        NSApp.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        for (const int set : { 0, 1 }) {
            store(set ? std::map<std::string, int64_t>{ { "draw_mode", 1 }, { "trace_color_mode", 0 }, { "auto_gain", 0 }, { "show_correlation", 0 }, { "dot_size", 30 } }
                      : std::map<std::string, int64_t>{});
            Page page;
            NSView *v = page.root();
            [v layoutSubtreeIfNeeded];
            NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
            [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
            NSString *name = [NSString stringWithFormat:@"page-%s-%d.png", dark ? "dark" : "light", set];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES];
        }
    }
}

} // namespace

int main() {
    @autoreleasepool {
        g_recording = getenv("JL_RECORD") != nullptr;
        g_sameSystem = readText("recorded-on.txt") == systemName();
        [NSApplication sharedApplication];
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        const auto token = jl::vectorscope::ScopeHost::shared().settingsChanged().add([](const jl::SettingsChange&) { ++g_announced; });
        testPage();
        testStoredValues();
        testActions();
        testTypedZero();
        testRegistration();
        if (const char* folder = getenv("JL_PICTURES")) savePictures([NSString stringWithUTF8String:folder]);
    }
    TEST_MAIN_END();
}
