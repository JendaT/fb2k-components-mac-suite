//
//  TidalSourceGuid.h
//  foo_jl_tidal_mac
//
//  TIDAL as a source, forever: jl_source_provider::get_guid(), and the source
//  of any entity TIDAL puts on the pasteboard. Never change it.
//

#pragma once

#include "../fb2k_sdk.h"

namespace tidal {

// {2C702F34-34C1-4E83-8391-435BC7E8F823}
inline constexpr GUID kTidalSourceGuid =
    {0x2c702f34, 0x34c1, 0x4e83, {0x83, 0x91, 0x43, 0x5b, 0xc7, 0xe8, 0xf8, 0x23}};

} // namespace tidal
