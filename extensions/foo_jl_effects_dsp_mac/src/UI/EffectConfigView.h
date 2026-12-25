#pragma once
#include <SDK/foobar2000.h>
#include "effects_dsp/EffectSchema.h"

JL_COMPONENT_BEGIN(effects_dsp)

// The settings popup of an effect, for its g_show_config_popup. Each change goes to the host at once.
service_ptr showEffectSettings(const EffectSchema& schema, dsp_preset_edit_callback_v2::ptr callback);

JL_COMPONENT_END
