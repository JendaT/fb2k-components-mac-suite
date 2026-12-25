#include "effects_dsp/fb2k/EffectSettingsPreset.h"
#include "effects_dsp/fb2k/EffectPresets.h"
#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(effects_dsp)

EffectSettings openSettings(const EffectSchema& schema, const dsp_preset& preset, std::function<void(const dsp_preset&)> send,
    EffectSettings::Changed changed) {
    return {schema, dataOf(preset), [owner = fb2kx::toGuid(schema.id), send = std::move(send)](const Bytes& data) {
        dsp_preset_impl out;
        setPreset(out, owner, data);
        send(out);
    }, std::move(changed)};
}

JL_COMPONENT_END
