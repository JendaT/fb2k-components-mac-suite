#pragma once
#include <SDK/foobar2000.h>
#include "effects_dsp/EffectSettings.h"

JL_COMPONENT_BEGIN(effects_dsp)

// The popup's values, from a preset of the host, sent back as one.
EffectSettings openSettings(const EffectSchema& schema, const dsp_preset& preset, std::function<void(const dsp_preset&)> send,
    EffectSettings::Changed changed = {});

JL_COMPONENT_END
