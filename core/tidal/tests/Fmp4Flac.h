#pragma once
// FLAC in fragmented MP4 as TIDAL's DASH segments have it, with any text in place of the frames.
#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

inline std::string boxSize(std::size_t n) {
    std::string out;
    for (int shift = 24; shift >= 0; shift -= 8) out += static_cast<char>(n >> shift & 0xFF);
    return out;
}
inline std::string box(const std::string &type, const std::string &content) { return boxSize(8 + content.size()) + type + content; }

/// STREAMINFO as the last metadata block: 24-bit stereo at 96 kHz, of so many samples.
inline std::string flacHeader(char samples) {
    std::string info(34, '\0');
    info[0] = info[2] = 0x10;
    info[10] = 0x17;
    info[11] = 0x70;
    info[12] = 0x02;
    info[13] = 0x70;
    info[17] = samples;
    return std::string("\x80\0\0\x22", 4) + info;
}
/// The segment before the first that has sound.
inline std::string flacFirstSegment() {
    const std::string entry = std::string(28, '\0') + box("dfLa", std::string(4, '\0') + flacHeader(0));
    const std::string description = std::string("\0\0\0\0\0\0\0\1", 8) + box("fLaC", entry);
    return box("ftyp", "iso6") + box("moov", box("trak", box("mdia", box("minf", box("stbl", box("stsd", description))))));
}
inline std::string flacSegment(const std::string &frames) { return box("moof", "0123456789") + box("mdat", frames); }

JL_COMPONENT_END
