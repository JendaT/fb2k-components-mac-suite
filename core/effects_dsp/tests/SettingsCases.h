#pragma once
#include <bit>
#include <functional>
#include <limits>
#include <memory>
#include <string>
#include <vector>
#include "common/Codec.h"
#include "common/Numbers.h"

// What a user can do in the settings popup of an effect, and what the popup shows and sends to the host. The recorder
// (tools/record_settings.mm) runs it on the views of the component, EffectSettingsTests on EffectSettings.

JL_COMPONENT_BEGIN(effects_dsp)
namespace settings_cases {

struct Popup {
    struct Row { std::string label; bool choice; float low, high; std::vector<std::string> choices; };
    virtual ~Popup() = default;
    virtual std::vector<Row> rows() = 0;
    virtual std::string text(std::size_t row) = 0;   // of a choice its title, "" if none is chosen
    virtual bool dimmed(std::size_t row) = 0;
    virtual void drag(std::size_t row, float value) = 0;
    virtual void type(std::size_t row, const std::string& text) = 0;
    virtual void choose(std::size_t row, int index) = 0;
    std::vector<Bytes> sent;                         // the presets the host got
};
using Open = std::function<std::unique_ptr<Popup>(const std::string& effect, const Bytes& preset)>;

// f is a float, i an integer of 4 bytes.
struct Fields { const char* effect; const char* kinds; };
inline constexpr Fields kEffects[] = {
    {"echo", "fff"}, {"tremolo", "ff"}, {"iir_filter", "ifff"}, {"phaser", "fffif"}, {"wahwah", "fffff"}, {"reverb", "fffff"},
    {"chorus", "fffff"}, {"vibrato", "ff"}, {"pitch_shift", "f"}, {"tempo_shift", "f"}, {"rate_shift", "f"},
};

inline Bytes presetOf(const char* kinds, float number, float step, std::int32_t integer) {
    Bytes out;
    for (; *kinds; ++kinds, number += step) {
        const auto bits = *kinds == 'i' ? std::bit_cast<std::uint32_t>(integer) : std::bit_cast<std::uint32_t>(number);
        for (int shift = 0; shift < 32; shift += 8) out.push_back(static_cast<std::uint8_t>(bits >> shift));
    }
    return out;
}

inline std::string number(float v) { return num::significant(static_cast<double>(v), 9); }

inline std::string state(Popup& popup) {
    std::string out;
    for (Bytes& preset : popup.sent) out += " sent " + hexLower(preset);
    popup.sent.clear();
    const std::size_t count = popup.rows().size();
    for (std::size_t i = 0; i < count; ++i) out += (i ? " | " : " shows ") + popup.text(i) + (popup.dimmed(i) ? " (dimmed)" : "");
    return out + "\n";
}

inline std::string record(const Open& open) {
    constexpr float nan = std::numeric_limits<float>::quiet_NaN(), infinity = std::numeric_limits<float>::infinity();
    const char* const texts[] = {"", " ", "abc", "12 ms", " 7", "7 ", "+5", "-3", "--3", "0.125", "0.375", "2.5", "3.5", ".5", "5.",
        "1,5", "1.5.2", "1e1", "1e", "1e999", "-1e999", "1e-999", "0x10", "inf", "nan", "- 1", "1 000", "\xD9\xA3", "0.29999999", "-0",
        "\n4", "\t4", "\xEF\xBB\xBF\x34", "99999999999999999999"};
    std::string out;
    for (const Fields& f : kEffects) {
        const std::string effect = f.effect;
        const auto rows = open(effect, {})->rows();
        out += "effect " + effect + "\n";
        for (const auto& row : rows) {
            out += "row " + row.label;
            if (!row.choice) out += ": " + number(row.low) + " to " + number(row.high);
            for (const std::string& choice : row.choices) out += "; " + choice;
            out += "\n";
        }

        const std::pair<const char*, Bytes> starts[] = {
            {"default", {}}, {"short", {0, 0, 0x80, 0x3f, 7}}, {"odd", presetOf(f.kinds, 0.1234567f, 0.3f, 3)},
            {"ties", presetOf(f.kinds, 0.125f, 0.25f, 9)}, {"above", presetOf(f.kinds, 1e6f, 0.5f, 2000000001)},
            {"below", presetOf(f.kinds, -1e6f, 0.5f, -5)}, {"nan", presetOf(f.kinds, nan, 0, 12)},
            {"infinite", presetOf(f.kinds, infinity, 0, -1)}, {"minus-zero", presetOf(f.kinds, -0.0f, 0, 0)},
        };
        for (const auto& [name, preset] : starts) {
            out += std::string("open ") + name + state(*open(effect, preset));
            for (std::size_t i = 0; i < rows.size(); ++i) {   // the others are sent back as they came
                const auto popup = open(effect, preset);
                if (rows[i].choice) popup->choose(i, 4); else popup->drag(i, rows[i].low);
                out += "touch " + std::to_string(i) + state(*popup);
            }
        }

        const auto popup = open(effect, {});
        bool allTexts = effect == "echo" || effect == "reverb" || effect == "pitch_shift";   // from 1, from 0, from below 0
        for (std::size_t i = 0; i < rows.size(); ++i) {
            const auto& row = rows[i];
            if (row.choice) {
                for (std::size_t c = 0; c < row.choices.size(); ++c) {
                    popup->choose(i, static_cast<int>(c));
                    out += "choose " + std::to_string(c) + state(*popup);
                }
                continue;
            }
            for (const float part : {0.0f, 0.05f, 0.25f, 0.3137f, 1.0f}) {
                // In double the product is exact, so it makes no difference whether the processor fuses it with the sum.
                const float value = static_cast<float>(static_cast<double>(row.high - row.low) * static_cast<double>(part)
                    + static_cast<double>(row.low));
                popup->drag(i, value);
                out += "drag " + std::to_string(i) + " " + number(value) + state(*popup);
                popup->type(i, popup->text(i));   // Return in a field that wasn't edited
                out += "return " + std::to_string(i) + state(*popup);
            }
            for (const char* text : texts) {
                if (!allTexts && std::string_view(text) != "2.5" && std::string_view(text) != "abc") continue;
                popup->type(i, text);
                out += "type " + std::to_string(i) + " " + hexLower(ByteView(reinterpret_cast<const std::uint8_t*>(text),
                    std::string_view(text).size())) + state(*popup);
            }
            allTexts = false;
        }
    }
    return out;
}

} // namespace settings_cases
JL_COMPONENT_END
