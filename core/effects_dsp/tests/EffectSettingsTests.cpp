// The settings popups against what the views of the component showed and sent for the same steps (fixtures/settings.txt),
// see SettingsCases.h.
#include "effects_dsp/EffectSettings.h"
#include <fstream>
#include <map>
#include <sstream>
#include <stdexcept>
#include "SettingsCases.h"
#include "common/tests/Check.h"

using namespace jl::effects_dsp;

namespace {

constexpr const char* kMark = "\xEF\xBB\xBF";

const std::map<std::string, const EffectSchema*> schemas = {
    {"echo", &effectSchema<EchoParams>()}, {"tremolo", &effectSchema<TremoloParams>()},
    {"iir_filter", &effectSchema<IIRFilterParams>()}, {"phaser", &effectSchema<PhaserParams>()},
    {"wahwah", &effectSchema<WahWahParams>()}, {"reverb", &effectSchema<ReverbParams>()},
    {"chorus", &effectSchema<ChorusParams>()}, {"vibrato", &effectSchema<VibratoParams>()},
    {"pitch_shift", &effectSchema<PitchShiftParams>()}, {"tempo_shift", &effectSchema<TempoShiftParams>()},
    {"rate_shift", &effectSchema<RateShiftParams>()},
};

struct CorePopup : settings_cases::Popup {
    CorePopup(const std::string& effect, const jl::Bytes& preset)
        : settings(*schemas.at(effect), preset, [this](const jl::Bytes& data) { sent.push_back(data); }) {}
    std::vector<Row> rows() override {
        std::vector<Row> out;
        for (const EffectRow& r : settings.schema().rows) {
            out.push_back({r.label, !r.choices.empty(), r.low, r.high, {r.choices.begin(), r.choices.end()}});
        }
        return out;
    }
    std::string text(std::size_t row) override { return settings.text(row); }
    bool dimmed(std::size_t row) override { return !settings.relevant(row); }
    void drag(std::size_t row, float value) override { settings.drag(row, value); }
    void type(std::size_t row, const std::string& text) override {
        // The recorder made an NSString of the bytes, which leaves out the byte order mark before the field gets it.
        settings.type(row, text.starts_with(kMark) ? text.substr(3) : text);
    }
    void choose(std::size_t row, int index) override { settings.choose(row, index); }
    EffectSettings settings;
};

} // namespace

TEST(showsAndSendsWhatTheViewsDid) {
    std::ifstream file(JL_FIXTURES "/settings.txt", std::ios::binary);
    std::istringstream now(settings_cases::record([](const std::string& effect, const jl::Bytes& preset) {
        return std::make_unique<CorePopup>(effect, preset);
    }));
    std::string expected, line, effect;
    while (std::getline(file, expected)) {
        CHECK(std::getline(now, line));
        if (expected.starts_with("effect ")) effect = expected + ": ";
        CHECK_EQ(effect + line, effect + expected);
    }
    CHECK(!std::getline(now, line));
}

TEST(rowsMatchTheFields) {
    for (const auto& [name, schema] : schemas) {
        CHECK_EQ(schema->read({}).size(), schema->rows.size());
        CHECK_EQ(schema->write(schema->read({})).size(), schema->rows.size() * 4);
    }
}

// The preset keeps a filter type that the popup doesn't know only until any other row is changed: then it becomes -1.
TEST(unknownChoiceIsLost) {
    for (const std::int32_t type : {-7, 12, 2000000000}) {
        CorePopup popup("iir_filter", settings_cases::presetOf("ifff", 1.0f, 1.0f, type));
        CHECK_EQ(popup.settings.choice(0), -1);
        popup.drag(3, 6.0f);
        CHECK_EQ(jl::hexLower(popup.sent.at(0)), "ffffffff00000040000040400000c040");
    }
}

// Shown with halves to even, sent with halves away from zero.
TEST(stagesAreWholeInThePresetOnly) {
    CorePopup popup("phaser", {});
    popup.drag(3, 2.5f);
    CHECK_EQ(popup.text(3), "2");
    CHECK_EQ(popup.settings.value(3), 2.5f);
    CHECK_EQ(jl::hexLower(popup.sent.at(0)).substr(24, 8), "03000000");
}

// The host may draw the popup, or throw, while it takes the preset.
TEST(showsAChangeBeforeSendingIt) {
    std::string order;
    EffectSettings* open = nullptr;
    const auto state = [&] { return open->text(0) + (open->relevant(3) ? " gain" : " dimmed") + " " + open->text(3) + "; "; };
    EffectSettings settings(effectSchema<IIRFilterParams>(), {},
        [&](const jl::Bytes&) { order += "send " + state(); throw std::runtime_error("host"); },
        [&](std::size_t row) { order += "changed " + std::to_string(row) + " " + state(); });
    open = &settings;
    const auto refused = [&](auto step) {
        order.clear();
        bool thrown = false;
        try { step(); } catch (const std::runtime_error&) { thrown = true; }
        CHECK(thrown);
    };
    refused([&] { settings.choose(0, 6); });
    const std::string type = settings.schema().rows[0].choices[6];
    CHECK_EQ(order, "changed 0 " + type + " gain 0.0; send " + type + " gain 0.0; ");
    refused([&] { settings.drag(3, 6.0f); });
    CHECK_EQ(order, "changed 3 " + type + " gain 6.0; send " + type + " gain 6.0; ");
    refused([&] { settings.type(3, "99"); });
    CHECK_EQ(order, "changed 3 " + type + " gain 30.0; send " + type + " gain 30.0; ");
    CHECK_EQ(settings.value(3), 30.0f);
}

// A float can't hold the largest number of stages: it would be 1 too large for the preset.
TEST(extremeStagesStayInRange) {
    const std::pair<std::int32_t, const char*> known[] = {{2147483647, "ffffff7f"}, {2147483600, "ffffff7f"}, {-2147483647 - 1, "00000080"}};
    for (const auto& [stages, sent] : known) {
        CorePopup popup("phaser", settings_cases::presetOf("fffif", 0.5f, 0.0f, stages));
        popup.drag(0, 1.0f);
        CHECK_EQ(jl::hexLower(popup.sent.at(0)).substr(24, 8), sent);
    }
}

// As the text field of the Mac reads them.
TEST(typedNumbers) {
    CorePopup popup("rate_shift", {});
    const std::pair<const char*, float> known[] = {{"\r\n 4", 4.0f}, {"\xE2\x80\xA8 \xE2\x80\xA9-7", -7.0f}, {"\xC2\x85" "9 9", 9.0f},
        {"\xEF\xBB\xBF\x34", 0.0f}, {"-99", -50.0f}, {"\xEF\xBC\x95", 5.0f}};
    for (const auto& [text, value] : known) {
        popup.settings.type(0, text);
        CHECK_EQ(popup.settings.value(0), value);
    }
}
