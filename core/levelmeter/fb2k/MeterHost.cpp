//
//  MeterHost.cpp
//  core/levelmeter
//

#include "levelmeter/fb2k/MeterHost.h"
#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(levelmeter)

SettingsStore &settings() {
    static const std::shared_ptr<SettingsStore> store = fb2kx::makeSettingsStore();
    return *store;
}

SettingsChanged &settingsChanged() {
    static SettingsChanged changed;
    return changed;
}

JL_COMPONENT_END
