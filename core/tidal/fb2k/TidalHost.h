//
//  TidalHost.h
//
//  The component inside foobar2000
//

#pragma once

#include <SDK/foobar2000.h>
#include "tidal/TidalComponent.h"

JL_COMPONENT_BEGIN(tidal)

/// Defined in the platform's code. Called once, at the first component(), so on
/// any thread: what has to be made on the main thread must be there before.
TidalPlatform tidalPlatform();

/// The one of this run. Any thread, but not while the program loads.
TidalComponent &component();

/// Where a file in foobar2000's profile is, as the system writes paths.
Result<std::string> pathInProfile(const char *fileName);

/// TidalInputEntry's. The cover extractor has to have the same: foobar2000
/// matches extractors to inputs by it. Never change it.
/// {B2C3D4E5-F6A7-8B9C-0D1E-2F3A4B5C6D7E}
inline constexpr GUID kTidalInputGuid =
    {0xb2c3d4e5, 0xf6a7, 0x8b9c, {0x0d, 0x1e, 0x2f, 0x3a, 0x4b, 0x5c, 0x6d, 0x7e}};

JL_COMPONENT_END
