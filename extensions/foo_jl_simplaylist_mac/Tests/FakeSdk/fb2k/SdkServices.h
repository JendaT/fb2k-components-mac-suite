//
//  SdkServices.h
//  foo_simplaylist_mac
//
//  What Integration/HostServices.mm uses of core/fb2k/SdkServices.h, for Tests/HostServicesTests.mm, which defines both. The
//  real one needs the whole SDK.
//

#pragma once

#include "common/Settings.h"

#include <memory>
#include <string>

JL_BEGIN
namespace fb2kx {
std::shared_ptr<SettingsStore> makeSettingsStore();
using ForeignCatch = bool (*)(void (*body)(void *), void *context, std::string &what);
void setForeignCatch(ForeignCatch hook);
}  // namespace fb2kx
JL_END
