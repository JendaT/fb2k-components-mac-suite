#pragma once
#include "effects_dsp/EffectSchema.h"

JL_COMPONENT_BEGIN(effects_dsp)

// The values in an open settings popup. Every change by the user sends the whole preset; opening the popup sends nothing.
// A stored value outside its row's range is shown and sent back as it is until the user changes that row.
class EffectSettings {
public:
    using Send = std::function<void(const Bytes& preset)>;
    using Changed = std::function<void(std::size_t row)>;
    // changed comes before send: whatever the host does with a preset, the popup already shows it.
    EffectSettings(const EffectSchema& schema, ByteView preset, Send send, Changed changed = {});

    const EffectSchema& schema() const { return schema_; }
    float value(std::size_t row) const { return values_[row]; }              // not rounded as text() is
    int choice(std::size_t row) const { return static_cast<int>(values_[row]); }   // -1: none, the preset has an unknown one
    std::string text(std::size_t row) const;                                 // of a choice its title, "" for none
    bool relevant(std::size_t row) const;

    void drag(std::size_t row, float value);
    void type(std::size_t row, std::string_view text);   // the number at its start, 0 without one, moved into the range
    void choose(std::size_t row, int index);
private:
    void change(std::size_t row, float value);
    const EffectSchema& schema_;
    std::vector<float> values_;
    Send send_;
    Changed changed_;
};

JL_COMPONENT_END
