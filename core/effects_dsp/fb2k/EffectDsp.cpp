#include "effects_dsp/fb2k/EffectDsp.h"
#include "effects_dsp/EchoProcessor.h"
#include "effects_dsp/IIRFilterProcessor.h"
#include "effects_dsp/TremoloProcessor.h"

JL_COMPONENT_BEGIN(effects_dsp)

template class EffectDsp<EchoProcessor>;
template class EffectDsp<TremoloProcessor>;
template class EffectDsp<IIRFilterProcessor>;

JL_COMPONENT_END
