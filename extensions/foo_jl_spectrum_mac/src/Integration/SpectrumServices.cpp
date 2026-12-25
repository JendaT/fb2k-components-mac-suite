//
//  SpectrumServices.cpp
//  foo_jl_spectrum_mac
//

#include "SpectrumServices.h"
#include "Services.h"
#include "fb2k/SdkServices.h"

JL_HIDDEN SpectrumServices& spectrumServices() {
    static SpectrumServices services{jl::fb2kx::makeSettingsStore(), jl::makeClock(), {}};
    return services;
}
