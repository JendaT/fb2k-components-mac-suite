#pragma once
#include "common/Codec.h"
#include "effects_dsp/EffectInfo.h"

JL_COMPONENT_BEGIN(effects_dsp)

// One line of an effect's settings popup: a choice, or a slider with a field for its value.
struct EffectRow {
    const char* label;
    float low = 0, high = 0;
    int decimals = 0;
    std::span<const char* const> choices = {};   // not empty: a choice, and the preset holds the index
    bool (*relevant)(std::span<const float> values) = nullptr;   // false: the row is dimmed, but still works. None: always
};

// An effect's popup as data. There is one row for each field of the preset, in the same order.
struct EffectSchema {
    Uuid id;
    const char* name;
    std::span<const EffectRow> rows;
    std::vector<float> (*read)(ByteView preset);              // of a choice the index, -1 if there is no such one
    Bytes (*write)(std::span<const float> values);
};

template <class Params> const EffectSchema& effectSchema();   // for each Params in EffectParams.h

// In points. A row: the label, right-aligned, then the choice or the slider with its field at the right edge.
struct EffectPopupLayout {
    static constexpr double width = 400, padding = 16, rowGap = 10, gap = 8;
    static constexpr double sliderRow = 24, choiceRow = 26, labelWidth = 100, fieldWidth = 70;
    static constexpr double labelFont = 12, choiceFont = 12, fieldFont = 11;   // the field has digits of one width
    static constexpr double dimmed = 0.4;                                      // opacity of a row that isn't relevant
};

JL_COMPONENT_END
