#include "effects_dsp/fb2k/EffectDsp.h"
#include "effects_dsp/ChorusProcessor.h"
#include "effects_dsp/EchoProcessor.h"
#include "effects_dsp/IIRFilterProcessor.h"
#include "effects_dsp/PhaserProcessor.h"
#include "effects_dsp/ReverbProcessor.h"
#include "effects_dsp/TremoloProcessor.h"
#include "effects_dsp/VibratoProcessor.h"
#include "effects_dsp/WahWahProcessor.h"

JL_COMPONENT_BEGIN(effects_dsp)

template class EffectDsp<EchoProcessor>;
template class EffectDsp<TremoloProcessor>;
template class EffectDsp<IIRFilterProcessor>;
template class EffectDsp<WahWahProcessor>;
template class EffectDsp<PhaserProcessor>;
template class EffectDsp<ChorusProcessor>;
template class EffectDsp<VibratoProcessor>;
template class EffectDsp<ReverbProcessor>;

JL_COMPONENT_END
