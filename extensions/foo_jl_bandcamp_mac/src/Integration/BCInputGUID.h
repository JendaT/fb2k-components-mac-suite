//
//  BCInputGUID.h
//  Shared by the input and the album art extractor: foobar2000 pairs the two by this GUID, and never
//  asks an extractor whose GUID belongs to no input.
//

#pragma once

namespace bandcamp {

// {7A1B6C3E-4D52-4F8A-9E17-B3C0D2A58F61}
static const GUID g_inputGUID = { 0x7a1b6c3e, 0x4d52, 0x4f8a, { 0x9e, 0x17, 0xb3, 0xc0, 0xd2, 0xa5, 0x8f, 0x61 } };

}  // namespace bandcamp
