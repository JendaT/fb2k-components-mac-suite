#include "effects_dsp/fb2k/StretchDsp.h"

JL_COMPONENT_BEGIN(effects_dsp)

template class StretchDsp<PitchShiftParams>;
template class StretchDsp<TempoShiftParams>;
template class StretchDsp<RateShiftParams>;

JL_COMPONENT_END
