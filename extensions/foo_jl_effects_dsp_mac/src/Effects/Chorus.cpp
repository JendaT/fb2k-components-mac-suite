#include "UI/EffectConfigView.h"
#include "effects_dsp/ChorusProcessor.h"
#include "effects_dsp/fb2k/EffectDsp.h"

JL_COMPONENT_BEGIN(effects_dsp)

class dsp_chorus : public EffectDsp<ChorusProcessor> {
public:
    using EffectDsp::EffectDsp;
    static service_ptr g_show_config_popup(fb2k::hwnd_t, dsp_preset_edit_callback_v2::ptr callback) {
        return showEffectSettings(effectSchema<ChorusParams>(), callback);
    }
};

static dsp_factory_t<dsp_chorus> g_dsp_chorus_factory;

JL_COMPONENT_END
