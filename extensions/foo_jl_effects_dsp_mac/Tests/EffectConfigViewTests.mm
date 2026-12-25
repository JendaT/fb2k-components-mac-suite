// The settings popups themselves, opened with a preset of the SDK and used through their controls: against what the
// first version of them showed and sent (core/effects_dsp/tests/fixtures/settings.txt), and what only a view has.
// TEST_SDK: src/UI/EffectConfigView.mm ../../core/effects_dsp/fb2k/EffectSettingsPreset.cpp ../../core/effects_dsp/fb2k/EffectPresets.cpp ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacBridge.mm
#include <SDK/foobar2000.h>
#include <SDK/commonObjects-Apple.h>
#import <Cocoa/Cocoa.h>
#include <fstream>
#include <map>
#include <sstream>
#include <stdexcept>
#include "UI/EffectConfigView.h"
#include "common/tests/Check.h"
#include "effects_dsp/fb2k/EffectPresets.h"
#include "effects_dsp/tests/SettingsCases.h"

using namespace jl::effects_dsp;

namespace {

struct Effect { const EffectSchema* schema; GUID owner; };
template <class Params> Effect effect() { return {&effectSchema<Params>(), effectGuid<Params>()}; }

const std::map<std::string, Effect>& effects() {
    static const std::map<std::string, Effect> all = {
        {"echo", effect<EchoParams>()}, {"tremolo", effect<TremoloParams>()}, {"iir_filter", effect<IIRFilterParams>()},
        {"phaser", effect<PhaserParams>()}, {"wahwah", effect<WahWahParams>()}, {"reverb", effect<ReverbParams>()},
        {"chorus", effect<ChorusParams>()}, {"vibrato", effect<VibratoParams>()}, {"pitch_shift", effect<PitchShiftParams>()},
        {"tempo_shift", effect<TempoShiftParams>()}, {"rate_shift", effect<RateShiftParams>()},
    };
    return all;
}

struct Host : dsp_preset_edit_callback_v2 {
    dsp_preset_impl preset;
    std::function<void(const dsp_preset&)> onSet;
    void get_preset(dsp_preset& out) override { out.copy(preset); }
    void set_preset(const dsp_preset& in) override { if (onSet) onSet(in); }
    void dsp_dialog_done(bool) override { CHECK(false); }
};

struct ViewPopup : settings_cases::Popup {
    struct Controls { NSView* view; NSTextField* label = nil; NSSlider* slider = nil; NSTextField* field = nil; NSPopUpButton* popup = nil; };

    ViewPopup(const std::string& name, const jl::Bytes& data) : host(fb2k::service_new<Host>()) {
        const Effect& e = effects().at(name);
        setPreset(host->preset, e.owner, data);
        host->onSet = [this, owner = e.owner](const dsp_preset& in) {
            CHECK(in.get_owner() == owner);
            const auto* bytes = static_cast<const std::uint8_t*>(in.get_data());
            sent.emplace_back(bytes, bytes + in.get_data_size());
        };
        controller = fb2k::unwrapNSObject(showEffectSettings(*e.schema, host));
        for (NSView* row in ((NSStackView*)controller.view.subviews.firstObject).arrangedSubviews) {
            Controls c{row};
            for (NSView* v in row.subviews) {
                if ([v isKindOfClass:NSPopUpButton.class]) c.popup = (NSPopUpButton*)v;
                else if ([v isKindOfClass:NSSlider.class]) c.slider = (NSSlider*)v;
                else if (((NSTextField*)v).editable) c.field = (NSTextField*)v;
                else c.label = (NSTextField*)v;
            }
            controls.push_back(c);
        }
    }
    ~ViewPopup() override { host->onSet = nullptr; }

    std::vector<Row> rows() override {
        std::vector<Row> out;
        for (const Controls& c : controls) {
            Row row{c.label.stringValue.UTF8String, c.popup != nil, 0, 0, {}};
            if (c.slider) { row.low = static_cast<float>(c.slider.minValue); row.high = static_cast<float>(c.slider.maxValue); }
            for (NSString* title in c.popup.itemTitles) row.choices.push_back(title.UTF8String);
            out.push_back(row);
        }
        return out;
    }
    std::string text(std::size_t row) override {
        const Controls& c = controls[row];
        return c.popup ? (c.popup.titleOfSelectedItem ?: @"").UTF8String : c.field.stringValue.UTF8String;
    }
    bool dimmed(std::size_t row) override { return controls[row].view.alphaValue != 1.0; }
    void drag(std::size_t row, float value) override { controls[row].slider.floatValue = value; act(controls[row].slider); }
    void type(std::size_t row, const std::string& text) override { controls[row].field.stringValue = @(text.c_str()); act(controls[row].field); }
    void choose(std::size_t row, int index) override { [controls[row].popup selectItemAtIndex:index]; act(controls[row].popup); }
    static void act(NSControl* c) { [c sendAction:c.action to:c.target]; }

    service_ptr_t<Host> host;
    NSViewController* controller;
    std::vector<Controls> controls;
};

} // namespace

TEST(showsAndSendsWhatTheFirstVersionDid) {
    @autoreleasepool {
        std::ifstream file(JL_FIXTURES "/settings.txt", std::ios::binary);
        std::istringstream now(settings_cases::record([](const std::string& name, const jl::Bytes& preset) {
            return std::make_unique<ViewPopup>(name, preset);
        }));
        std::string expected, line, name;
        while (std::getline(file, expected)) {
            CHECK(std::getline(now, line));
            if (expected.starts_with("effect ")) name = expected + ": ";
            CHECK_EQ(name + line, name + expected);
        }
        CHECK(!name.empty());
        CHECK(!std::getline(now, line));
    }
}

// The host may draw the popup, or throw, while it takes the preset.
TEST(showsAChangeBeforeSendingIt) {
    @autoreleasepool {
        std::string seen;
        const auto refused = [&seen](ViewPopup& popup, auto step) {
            seen.clear();
            popup.host->onSet = [&](const dsp_preset&) {
                const std::size_t last = popup.controls.size() - 1;
                seen = popup.text(last) + " at " + settings_cases::number(popup.controls[last].slider.floatValue)
                    + (popup.dimmed(last) ? " dimmed" : "");
                throw std::runtime_error("host");
            };
            bool thrown = false;
            try { step(); } catch (const std::runtime_error&) { thrown = true; }
            CHECK(thrown);
        };
        ViewPopup popup("iir_filter", settings_cases::presetOf("ifff", 1.0f, 1.0f, 0));
        CHECK(popup.dimmed(3));
        refused(popup, [&] { popup.choose(0, 6); });
        CHECK_EQ(seen, "4.0 at 4");
        refused(popup, [&] { popup.drag(3, 6.0f); });
        CHECK_EQ(seen, "6.0 at 6");
        refused(popup, [&] { popup.type(3, "99"); });
        CHECK_EQ(seen, "30.0 at 30");
        refused(popup, [&] { popup.choose(0, 0); });
        CHECK_EQ(seen, "30.0 at 30 dimmed");
    }
}

TEST(closesInsideSetPreset) {
    for (int control = 0; control < 3; ++control) {
        @autoreleasepool {
            std::unique_ptr<ViewPopup> popup;
            @autoreleasepool { popup = std::make_unique<ViewPopup>("iir_filter", jl::Bytes{}); }
            const auto host = popup->host;
            const auto controls = popup->controls;
            __weak NSViewController* controller = popup->controller;
            int calls = 0;
            host->onSet = [&](const dsp_preset&) { ++calls; popup->controller = nil; };
            @autoreleasepool {
                if (control == 0) popup->choose(0, 6);
                else if (control == 1) popup->drag(1, 500.0f);
                else popup->type(1, "500");
            }
            CHECK_EQ(calls, 1);
            CHECK(controller == nil);
            ViewPopup::act(controls[1].slider);   // its view may be on the screen a little longer
            CHECK_EQ(calls, 1);
        }
    }
}

TEST(rowsKeepTheirPlaces) {
    @autoreleasepool {
        ViewPopup popup("iir_filter", {});
        NSView* view = popup.controller.view;
        [view layoutSubtreeIfNeeded];
        CHECK_EQ(view.frame.size.width, 400.0);
        const auto inset = [](NSView* v) { return [v alignmentRectForFrame:v.frame]; };   // what the constraints are about
        for (const auto& c : popup.controls) {
            CHECK_EQ(c.view.frame.origin.x, 16.0);
            CHECK_EQ(c.view.frame.size.width, 368.0);
            CHECK_EQ(c.view.frame.size.height, c.popup ? 26.0 : 24.0);
            CHECK_EQ(inset(c.label).size.width, 100.0);
            CHECK_EQ(NSMinX(inset(c.popup ?: c.slider)), 108.0);
            if (!c.field) continue;
            CHECK_EQ(inset(c.field).size.width, 70.0);
            CHECK_EQ(NSMaxX(inset(c.field)), 368.0);
            CHECK_EQ(NSMinX(inset(c.field)) - NSMaxX(inset(c.slider)), 8.0);
        }
    }
}
