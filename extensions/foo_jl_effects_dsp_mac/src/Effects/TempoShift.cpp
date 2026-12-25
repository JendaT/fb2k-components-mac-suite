#include "UI/EffectConfigView.h"
#include "effects_dsp/fb2k/StretchDsp.h"

JL_COMPONENT_BEGIN(effects_dsp)

class dsp_temposhift : public StretchDsp<TempoShiftParams> {
public:
    using StretchDsp::StretchDsp;
    static service_ptr g_show_config_popup(fb2k::hwnd_t, dsp_preset_edit_callback_v2::ptr callback) {
        return showEffectSettings(effectSchema<TempoShiftParams>(), callback);
    }
};

static dsp_factory_t<dsp_temposhift> g_dsp_temposhift_factory;

JL_COMPONENT_END
