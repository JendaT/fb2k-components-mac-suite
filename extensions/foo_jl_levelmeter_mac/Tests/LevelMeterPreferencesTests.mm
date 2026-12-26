//
//  LevelMeterPreferencesTests.mm
//  foo_jl_levelmeter_mac
//
//  The preferences page as it is on the screen, and what its controls store,
//  against core/levelmeter/tests/fixtures/preferences.txt.
//
// TEST_DEPS: src/UI/LevelMeterPreferences.mm

#import <Cocoa/Cocoa.h>
#include "../src/UI/LevelMeterPreferences.h"
#include "../../../shared/ThemeColor.h"
#include "levelmeter/tests/Fixture.h"
#include "levelmeter/fb2k/MeterHost.h"
#include "levelmeter/tests/PreferencesTable.h"
#include "levelmeter/tests/RecordingStore.h"

using namespace jl::levelmeter;
using namespace jl::levelmeter::preferences_table;

extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView *, NSButton *) {}
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

// In place of foobar2000's.
static RecordingStore store;
jl::SettingsStore &jl::levelmeter::settings() { return store; }
jl::SettingsChanged &jl::levelmeter::settingsChanged() {
    static SettingsChanged changed;
    return changed;
}

namespace {

// What shows, in reading order: columns from left to right, lines from top to bottom.
struct Item { NSView *view; int column; CGFloat middle, x; };

class ShownPage final : public Page {
public:
    ShownPage() {
        store.values.clear();
        _controller = [[LevelMeterPreferences alloc] init];
        _page = ((NSScrollView *)_controller.view).documentView;
    }
    void load(const Values &stored) override {
        store.values = stored;
        [_controller viewWillAppear];
    }
    std::vector<std::string> shown() override {
        std::vector<std::string> out;
        const std::vector<Item> all = items();
        for (size_t i = 0; i < all.size(); ++i) {
            const bool sameLine = i > 0 && all[i].column == all[i - 1].column && all[i].middle - all[i - 1].middle < 4;
            if (sameLine) out.back() += " " + text(all[i].view);
            else out.push_back(text(all[i].view));
            if (i == 0 || all[i].column != all[i - 1].column) out.insert(out.end() - 1, "column " + std::to_string(all[i].column));
        }
        return out;
    }
    std::vector<Control> controls() override {
        std::vector<Control> out;
        for (NSControl *c : views()) {
            Control made;
            if (auto *p = as<NSPopUpButton>(c)) {
                made.kind = Control::Kind::Choice;
                for (NSMenuItem *i in p.itemArray) made.choices.push_back(i.tag);
            } else if (auto *s = as<NSSlider>(c)) {
                made = { Control::Kind::Slider, {}, s.minValue, s.maxValue };
            } else if (as<NSColorWell>(c)) {
                made.kind = Control::Kind::Colour;
            }
            out.push_back(made);
        }
        return out;
    }
    void change(size_t index, double value) override {
        NSControl *c = views().at(index);
        if (auto *p = as<NSPopUpButton>(c)) [p selectItemWithTag:(NSInteger)value];
        else if (auto *s = as<NSSlider>(c)) s.doubleValue = value;
        else if (auto *w = as<NSColorWell>(c)) w.color = JLColorFromARGB((uint32_t)value);
        else ((NSButton *)c).state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff;
        [NSApp sendAction:c.action to:c.target from:c];
    }
    Values stored() override { return store.values; }

    LevelMeterPreferences *controller() const { return _controller; }

private:
    template <class T> static T *as(NSView *v) { return [v isKindOfClass:[T class]] ? (T *)v : nil; }
    static bool isControl(NSView *v) { return ![v isKindOfClass:NSTextField.class]; }

    std::vector<Item> items() const {
        std::vector<Item> out;
        for (NSView *v in _page.subviews) {
            // Not the cards' frames, nor the title line.
            if (v.hidden || as<NSBox>(v) || NSMinY(v.frame) < 50) continue;
            if (as<NSTextField>(v) && ((NSTextField *)v).stringValue.length == 0) continue;
            out.push_back({ v, NSMidX(v.frame) < NSWidth(_page.frame) / 2 ? 0 : 1, NSMidY(v.frame), NSMinX(v.frame) });
        }
        std::stable_sort(out.begin(), out.end(), [](const Item &a, const Item &b) {
            return a.column != b.column ? a.column < b.column : a.middle < b.middle;
        });
        // Within a line by x. The parts of a line are not all centred alike.
        for (size_t i = 0; i < out.size();) {
            size_t end = i + 1;
            while (end < out.size() && out[end].column == out[i].column && out[end].middle - out[end - 1].middle < 4) ++end;
            std::stable_sort(out.begin() + (ptrdiff_t)i, out.begin() + (ptrdiff_t)end, [](const Item &a, const Item &b) { return a.x < b.x; });
            for (size_t k = i; k < end; ++k) out[k].middle = out[i].middle;
            i = end;
        }
        return out;
    }
    std::vector<NSControl *> views() const {
        std::vector<NSControl *> out;
        for (const Item &i : items()) if (isControl(i.view)) out.push_back((NSControl *)i.view);
        return out;
    }
    static std::string text(NSView *v) {
        if (auto *t = as<NSTextField>(v)) return t.stringValue.UTF8String;
        const bool enabled = ((NSControl *)v).enabled;
        if (auto *p = as<NSPopUpButton>(v)) {
            std::vector<std::pair<int64_t, std::string>> choices;
            for (NSMenuItem *i in p.itemArray) choices.emplace_back(i.tag, i.title.UTF8String);
            return choiceText(choices, p.titleOfSelectedItem.UTF8String ?: "none", enabled);
        }
        if (auto *s = as<NSSlider>(v)) return sliderText(s.minValue, s.maxValue, s.doubleValue, enabled);
        if (auto *w = as<NSColorWell>(v)) return colourText(JLARGBFromColor(w.color), enabled);
        NSButton *b = (NSButton *)v;
        return toggleText(b.title.UTF8String, b.state == NSControlStateValueOn, enabled);
    }

    LevelMeterPreferences *_controller;
    NSView *_page;
};

} // namespace

TEST(the_page_is_as_recorded) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        ShownPage page;
        checkFixture(table(page), JL_FIXTURES "/../../../../core/levelmeter/tests/fixtures/preferences.txt");
    }
}

// After a change the page shows what it would show if it were opened then.
TEST(a_change_reaches_the_other_rows) {
    @autoreleasepool {
        ShownPage page;
        for (int64_t style : { 0, 1 }) {
            const Values before = { { "foo_jl_levelmeter.style", style } };
            page.load(before);
            const std::vector<Control> controls = page.controls();
            for (size_t i = 0; i < controls.size(); ++i) {
                const Control &c = controls[i];
                page.load(before);
                page.change(i, c.kind == Control::Kind::Choice ? (double)c.choices.back() : c.kind == Control::Kind::Slider ? c.low
                               : c.kind == Control::Kind::Colour ? (double)0xFF010203 : 0);
                const std::vector<std::string> now = page.shown();
                page.load(page.stored());
                CHECK(now == page.shown());
            }
        }
    }
}

TEST(the_page_follows_changes_made_elsewhere_and_not_its_own) {
    @autoreleasepool {
        std::vector<const void *> senders;
        const auto token = settingsChanged().add([&](const jl::SettingsChange &c) { senders.push_back(c.sender); });
        ShownPage page;
        page.load({});
        const std::vector<std::string> before = page.shown();
        store.values["foo_jl_levelmeter.segments"] = 1;
        settingsChanged().notify({ (__bridge const void *)page.controller(), {} });
        CHECK(page.shown() == before);
        settingsChanged().notify({});
        CHECK(page.shown() != before);
        senders.clear();
        page.change(0, 1);
        CHECK_EQ(senders.size(), 1u);
        CHECK(!senders.empty() && senders[0] == (__bridge const void *)page.controller());
    }
}
