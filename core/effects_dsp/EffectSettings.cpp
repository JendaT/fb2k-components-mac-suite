#include "effects_dsp/EffectSettings.h"
#include <algorithm>
#include "common/Numbers.h"
#include "common/Text.h"

JL_COMPONENT_BEGIN(effects_dsp)

EffectSettings::EffectSettings(const EffectSchema& schema, ByteView preset, Send send, Changed changed)
    : schema_(schema), values_(schema.read(preset)), send_(std::move(send)), changed_(std::move(changed)) {}

std::string EffectSettings::text(std::size_t row) const {
    const EffectRow& r = schema_.rows[row];
    if (r.choices.empty()) return num::fixed(static_cast<double>(values_[row]), r.decimals);
    return choice(row) < 0 ? "" : r.choices[static_cast<std::size_t>(choice(row))];
}

bool EffectSettings::relevant(std::size_t row) const {
    const auto rule = schema_.rows[row].relevant;
    return !rule || rule(values_);
}

void EffectSettings::drag(std::size_t row, float value) { change(row, value); }

void EffectSettings::type(std::size_t row, std::string_view typed) {
    const EffectRow& r = schema_.rows[row];
    // A text field skips line breaks before the number too, leadingDouble doesn't.
    change(row, std::max(r.low, std::min(r.high, static_cast<float>(num::leadingDouble(text::trim(typed))))));
}

void EffectSettings::choose(std::size_t row, int index) { change(row, static_cast<float>(index)); }

void EffectSettings::change(std::size_t row, float value) {
    values_[row] = value;
    if (changed_) changed_(row);
    send_(schema_.write(values_));
}

JL_COMPONENT_END
