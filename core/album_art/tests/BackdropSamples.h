#pragma once
#include "common/ArtPalette.h"
#include <fstream>
#include <iterator>
#include <string>

// Covers already drawn into 64 x 64 opaque pixels, for the tests of HeroBackdrop.h. fixtures/backdrops.rgba holds the
// backdrop of each, dark then light, as the component made them with Core Graphics before the code moved to core.
JL_COMPONENT_BEGIN(album_art)
namespace samples {
constexpr int kSide = 64, kCount = 5;
constexpr std::size_t kBytes = 64 * 64 * 4;

inline Bytes cover(int index) {
    Bytes out;
    std::uint32_t noise = 2463534242u;
    for (int y = 0; y < kSide; ++y) {
        for (int x = 0; x < kSide; ++x) {
            int r = 0, g = 0, b = 0;
            switch (index) {
                case 0: r = x * 4; g = y * 4; b = 160; break;                              // a gradient
                case 1:                                                                    // four colours and a white stripe
                    if (y >= 28 && y < 36) r = g = b = 255;
                    else if (y < 28) { r = x < 32 ? 255 : 0; g = x < 32 ? 0 : 255; b = x < 32 ? 0 : 51; }
                    else { r = x < 32 ? 26 : 255; g = x < 32 ? 51 : 230; b = x < 32 ? 255 : 0; }
                    break;
                case 2: r = 8; g = 6; b = 12; break;                                       // nearly black
                case 3: r = g = b = x >= 30 && x < 34 && y >= 30 && y < 34 ? 255 : 0; break;   // a white dot on black
                default:
                    noise ^= noise << 13; noise ^= noise >> 17; noise ^= noise << 5;
                    r = noise & 255; g = noise >> 8 & 255; b = noise >> 16 & 255;
            }
            for (int v : {r, g, b, 255}) out.push_back(static_cast<std::uint8_t>(v));
        }
    }
    return out;
}

inline Bytes recorded(int index, bool dark) {
    std::ifstream file(std::string(JL_FIXTURES) + "/backdrops.rgba", std::ios::binary);
    file.seekg(static_cast<std::streamoff>(kBytes) * (2 * index + (dark ? 0 : 1)));
    Bytes out(kBytes);
    file.read(reinterpret_cast<char*>(out.data()), static_cast<std::streamsize>(kBytes));
    if (file.gcount() != static_cast<std::streamsize>(kBytes)) out.clear();
    return out;
}
}
JL_COMPONENT_END
