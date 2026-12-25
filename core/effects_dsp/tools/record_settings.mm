// Writes tests/fixtures/settings.txt: what the settings popups of the component show and send for the steps in
// tests/SettingsCases.h, and a picture of each popup with the frames of its controls. It opens the popups through the
// foobar2000 SDK's own interface and knows them only by their controls, so it can be built from any version of the
// component:
//
//   cd extensions/foo_jl_effects_dsp_mac
//   S=../../SDK-2026-10-01
//   clang++ -std=gnu++20 -Os -w -fobjc-arc -include src/Prefix.pch -I $S -I $S/foobar2000 -I $S/pfc -I src -I ../../core
//     -I ../../shared/mac -I ../../core/effects_dsp/third_party ../../core/effects_dsp/tools/record_settings.mm
//     <all .cpp and .mm in src/Effects, src/UI, core/common, core/fb2k and core/effects_dsp but tests> ../../shared/mac/MacBridge.mm
//     $S/foobar2000/SDK/build/Release/libfoobar2000_SDK.a
//     $S/foobar2000/foobar2000_component_client/build/Release/libfoobar2000_component_client.a
//     $S/foobar2000/shared/build/Release/libshared.a $S/pfc/build/Release/libpfc.a
//     -framework Cocoa -framework Security -framework Accelerate -o <program>
//   <program> <file for the text> <folder for the pictures>

#include <SDK/foobar2000.h>
#include <SDK/commonObjects-Apple.h>
#import <Cocoa/Cocoa.h>
#include <fstream>
#include "effects_dsp/tests/SettingsCases.h"

namespace cases = jl::effects_dsp::settings_cases;

namespace {

const std::pair<const char*, const char*> names[] = {
    {"echo", "Echo"}, {"tremolo", "Tremolo"}, {"iir_filter", "IIR Filter"}, {"phaser", "Phaser"}, {"wahwah", "WahWah"},
    {"reverb", "Reverb"}, {"chorus", "Chorus"}, {"vibrato", "Vibrato"}, {"pitch_shift", "Pitch Shift"},
    {"tempo_shift", "Tempo Shift"}, {"rate_shift", "Rate Shift"},
};

dsp_entry::ptr entryOf(const std::string& effect) {
    std::string wanted;
    for (const auto& [key, name] : names) if (effect == key) wanted = name;
    for (auto* f = service_factory_base::__internal__list; f; f = f->__internal__next) {
        if (f->get_class_guid() != dsp_entry::class_guid) continue;
        service_ptr instance;
        f->instance_create(instance);
        dsp_entry::ptr entry;
        entry.attach(static_cast<dsp_entry*>(instance.detach()));
        pfc::string8 name;
        entry->get_name(name);
        if (wanted == name.c_str()) return entry;
    }
    std::fprintf(stderr, "no effect named %s\n", effect.c_str());
    std::exit(1);
}

class Host : public dsp_preset_edit_callback_v2 {
public:
    dsp_preset_impl preset;
    std::vector<jl::Bytes>* sent = nullptr;
    void get_preset(dsp_preset& out) override { out.copy(preset); }
    void set_preset(const dsp_preset& in) override {
        if (in.get_owner() != preset.get_owner()) std::abort();
        const auto* data = static_cast<const std::uint8_t*>(in.get_data());
        sent->emplace_back(data, data + in.get_data_size());
    }
    void dsp_dialog_done(bool) override { std::abort(); }
};

class HostPopup : public cases::Popup {
public:
    HostPopup(const std::string& effect, const jl::Bytes& data) {
        const auto entry = entryOf(effect);
        const auto host = fb2k::service_new<Host>();
        host->preset.set_owner(entry->get_guid());
        host->preset.set_data(data.data(), data.size());
        host->sent = &sent;
        controller_ = fb2k::unwrapNSObject(entry->show_config_popup(nullptr, host));
        window_ = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 100) styleMask:NSWindowStyleMaskTitled
                                                backing:NSBackingStoreBuffered defer:YES];
        window_.releasedWhenClosed = NO;
        window_.contentViewController = controller_;
        [window_ layoutIfNeeded];
        NSStackView* stack = controller_.view.subviews.firstObject;
        for (NSView* row in stack.arrangedSubviews) {
            Controls c{row};
            for (NSView* v in row.subviews) {
                if ([v isKindOfClass:NSPopUpButton.class]) c.popup = (NSPopUpButton*)v;
                else if ([v isKindOfClass:NSSlider.class]) c.slider = (NSSlider*)v;
                else if (((NSTextField*)v).editable) c.field = (NSTextField*)v;
                else c.label = (NSTextField*)v;
            }
            controls_.push_back(c);
        }
    }
    std::vector<Row> rows() override {
        std::vector<Row> out;
        for (const Controls& c : controls_) {
            Row row{c.label.stringValue.UTF8String, c.popup != nil, 0, 0, {}};
            if (c.slider) { row.low = static_cast<float>(c.slider.minValue); row.high = static_cast<float>(c.slider.maxValue); }
            for (NSString* title in c.popup.itemTitles) row.choices.push_back(title.UTF8String);
            out.push_back(row);
        }
        return out;
    }
    std::string text(std::size_t row) override {
        const Controls& c = controls_[row];
        return c.popup ? (c.popup.titleOfSelectedItem ?: @"").UTF8String : c.field.stringValue.UTF8String;
    }
    bool dimmed(std::size_t row) override { return controls_[row].view.alphaValue != 1.0; }
    void drag(std::size_t row, float value) override {
        NSSlider* s = controls_[row].slider;
        s.floatValue = value;
        [s sendAction:s.action to:s.target];
    }
    void type(std::size_t row, const std::string& text) override {
        NSTextField* f = controls_[row].field;
        f.stringValue = @(text.c_str());
        [f sendAction:f.action to:f.target];
    }
    void choose(std::size_t row, int index) override {
        NSPopUpButton* p = controls_[row].popup;
        [p selectItemAtIndex:index];
        [p sendAction:p.action to:p.target];
    }
    void picture(NSString* path) {
        std::string frames;
        describe(controller_.view, 0, frames);
        std::ofstream(std::string(path.UTF8String) + ".txt", std::ios::binary) << frames;
        for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
            window_.appearance = [NSAppearance appearanceNamed:name];
            NSView* v = controller_.view;
            NSBitmapImageRep* image = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
            [v cacheDisplayInRect:v.bounds toBitmapImageRep:image];
            [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:[path stringByAppendingFormat:@"-%@.png", name] atomically:YES];
        }
    }
private:
    struct Controls { NSView* view; NSTextField* label = nil; NSSlider* slider = nil; NSTextField* field = nil; NSPopUpButton* popup = nil; };
    static void describe(NSView* v, int depth, std::string& out) {
        out += std::string(depth * 2, ' ') + NSStringFromRect(v.frame).UTF8String + " " + std::to_string(v.alphaValue);
        if ([v isKindOfClass:NSControl.class]) {
            NSControl* c = (NSControl*)v;
            out += std::string(" ") + NSStringFromClass(v.class).UTF8String + " " + c.stringValue.UTF8String + " "
                + (c.font.fontName ?: @"-").UTF8String + " " + std::to_string(c.font.pointSize) + (c.continuous ? " continuous" : "");
            if ([v isKindOfClass:NSSlider.class]) out += " " + std::to_string(((NSSlider*)v).doubleValue);
        }
        out += "\n";
        if (![v isKindOfClass:NSControl.class]) for (NSView* s in v.subviews) describe(s, depth + 1, out);
    }
    NSViewController* controller_;
    NSWindow* window_;
    std::vector<Controls> controls_;
};

} // namespace

int main(int argc, char** argv) {
    if (argc != 3) { std::fprintf(stderr, "usage: record_settings <file> <folder>\n"); return 2; }
    @autoreleasepool {
        [NSApplication sharedApplication];
        const std::string text = cases::record([](const std::string& effect, const jl::Bytes& preset) {
            return std::make_unique<HostPopup>(effect, preset);
        });
        std::ofstream(argv[1], std::ios::binary) << text;
        for (const auto& f : cases::kEffects) {
            HostPopup(f.effect, {}).picture([NSString stringWithFormat:@"%s/%s", argv[2], f.effect]);
            HostPopup(f.effect, cases::presetOf(f.kinds, 0.4f, 0.1f, 7)).picture([NSString stringWithFormat:@"%s/%s-other", argv[2], f.effect]);
        }
        std::printf("%zu bytes\n", text.size());
    }
}
