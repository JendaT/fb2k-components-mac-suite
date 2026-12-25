#include "UI/EffectConfigView.h"
#include "effects_dsp/PhaserProcessor.h"
#include "effects_dsp/fb2k/EffectDsp.h"

JL_COMPONENT_BEGIN(effects_dsp)

class dsp_phaser : public EffectDsp<PhaserProcessor> {
public:
    using EffectDsp::EffectDsp;
    static service_ptr g_show_config_popup(fb2k::hwnd_t, dsp_preset_edit_callback_v2::ptr callback) {
        return showEffectSettings(effectSchema<PhaserParams>(), callback);
    }
};

static dsp_factory_t<dsp_phaser> g_dsp_phaser_factory;

JL_COMPONENT_END
