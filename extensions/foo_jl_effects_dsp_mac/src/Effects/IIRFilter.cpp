#include "UI/EffectConfigView.h"
#include "effects_dsp/IIRFilterProcessor.h"
#include "effects_dsp/fb2k/EffectDsp.h"

JL_COMPONENT_BEGIN(effects_dsp)

class dsp_iir_filter : public EffectDsp<IIRFilterProcessor> {
public:
    using EffectDsp::EffectDsp;
    static service_ptr g_show_config_popup(fb2k::hwnd_t, dsp_preset_edit_callback_v2::ptr callback) {
        return showEffectSettings(effectSchema<IIRFilterParams>(), callback);
    }
};

static dsp_factory_t<dsp_iir_filter> g_dsp_iir_filter_factory;

JL_COMPONENT_END
