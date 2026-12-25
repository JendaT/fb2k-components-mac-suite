//
//  SpectrogramServices.cpp
//  foo_jl_spectrogram_mac
//

#include "SpectrogramServices.h"
#include "fb2k/SdkServices.h"

JL_HIDDEN jl::SettingsStore& spectrogramSettings() {
    static const std::shared_ptr<jl::SettingsStore> store = jl::fb2kx::makeSettingsStore();
    return *store;
}

JL_HIDDEN jl::SettingsChanged& spectrogramSettingsChanged() {
    static jl::SettingsChanged changed;
    return changed;
}
