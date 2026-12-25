//
//  TrackFeatureCodec.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/TrackFeatureCodec.h"
#include "wave_seekbar/TrackFeatureAnalyzer.h"
#include <zlib.h>
#include <algorithm>
#include <cmath>
#include <cstring>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

// Raise it when the analysis or this format changes: older blobs are then
// ignored and the track is analysed again
constexpr uint32_t kFeatureVersion = 1;

constexpr size_t kTrackLanes = kTrackRows * 4, kFineLanes = 4;

struct Header {
    uint32_t version;
    uint32_t fineCount;
    uint32_t segmentCount;
    uint32_t reserved;
    double duration, bpm, beatOffset, fineRate;
};
static_assert(sizeof(Header) == 48);

size_t rawSizeFor(size_t fineCount) {
    return sizeof(Header) + kMaxSegments * 4 * sizeof(float)
         + kTrackLanes * (sizeof(float) + kTrackColumns * 2)
         + kFineLanes * (sizeof(float) + fineCount * 2)
         + (kSpecBands + kChromaBands) * kTrackColumns + kFineBands * fineCount;
}

// Every curve is stored as the differences between neighbours, which zlib
// packs much better. One lane of a table: `count` values `stride` apart.
class Writer {
public:
    explicit Writer(size_t size) { bytes.reserve(size); }
    std::vector<uint8_t> bytes;

    void raw(const void* data, size_t size) {
        const auto* from = static_cast<const uint8_t*>(data);
        bytes.insert(bytes.end(), from, from + size);
    }
    // 16 bits of the lane's own peak, low bytes then high bytes
    void lane16(const float* values, size_t count, size_t stride) {
        float peak = 0.0f;
        for (size_t i = 0; i < count; ++i) {
            const float v = std::fabs(values[i * stride]);
            if (std::isfinite(v)) peak = std::max(peak, v);
        }
        raw(&peak, sizeof(peak));
        const size_t at = bytes.size();
        bytes.resize(at + count * 2);
        uint16_t previous = 0;
        for (size_t i = 0; i < count; ++i) {
            const float v = values[i * stride];
            const double level = peak > 0.0f && std::isfinite(v) ? (double)v / peak * 32767.0 : 0.0;
            const uint16_t q = (uint16_t)(int16_t)std::lround(level);
            const uint16_t delta = (uint16_t)(q - previous);
            bytes[at + i] = (uint8_t)delta;
            bytes[at + count + i] = (uint8_t)(delta >> 8);
            previous = q;
        }
    }
    void lane8(const uint8_t* values, size_t count, size_t stride) {
        uint8_t previous = 0;
        for (size_t i = 0; i < count; ++i) {
            bytes.push_back((uint8_t)(values[i * stride] - previous));
            previous = values[i * stride];
        }
    }
    void unit8(const std::vector<float>& table, size_t rows) {
        std::vector<uint8_t> row(kTrackColumns);
        for (size_t r = 0; r < rows; ++r) {
            for (size_t c = 0; c < kTrackColumns; ++c) {
                const float v = table[r * kTrackColumns + c];
                row[c] = v > 0.0f ? (uint8_t)std::lround(std::min(v, 1.0f) * 255.0f) : 0;
            }
            lane8(row.data(), kTrackColumns, 1);
        }
    }
};

// The size is checked once against the header, so reads don't fail
class Reader {
public:
    explicit Reader(const uint8_t* data) : _at(data) {}

    void raw(void* data, size_t size) {
        std::memcpy(data, _at, size);
        _at += size;
    }
    bool lane16(float* values, size_t count, size_t stride) {
        float peak = 0.0f;
        raw(&peak, sizeof(peak));
        if (!std::isfinite(peak) || peak < 0.0f) return false;
        uint16_t q = 0;
        for (size_t i = 0; i < count; ++i) {
            q = (uint16_t)(q + (uint16_t)(_at[i] | (_at[count + i] << 8)));
            values[i * stride] = (float)((int16_t)q / 32767.0 * peak);
        }
        _at += count * 2;
        return true;
    }
    void lane8(uint8_t* values, size_t count, size_t stride) {
        uint8_t q = 0;
        for (size_t i = 0; i < count; ++i) {
            q = (uint8_t)(q + *_at++);
            values[i * stride] = q;
        }
    }
    void unit8(std::vector<float>& table, size_t rows) {
        table.resize(rows * kTrackColumns);
        std::vector<uint8_t> row(kTrackColumns);
        for (size_t r = 0; r < rows; ++r) {
            lane8(row.data(), kTrackColumns, 1);
            for (size_t c = 0; c < kTrackColumns; ++c) table[r * kTrackColumns + c] = (float)row[c] / 255.0f;
        }
    }

private:
    const uint8_t* _at;
};

}  // namespace

std::vector<uint8_t> encodeFeatures(const TrackFeatures& f) {
    if (!f.isValid() || f.fineCount > kMaxFineFrames) return {};

    Writer w(rawSizeFor(f.fineCount));
    const Header header = { kFeatureVersion, (uint32_t)f.fineCount, (uint32_t)f.segmentCount, 0,
                            f.duration, f.bpm, f.beatOffset, f.fineRate };
    w.raw(&header, sizeof(header));
    w.raw(f.segments.data(), f.segments.size() * sizeof(float));
    for (size_t row = 0; row < kTrackRows; ++row) {
        for (size_t k = 0; k < 4; ++k) w.lane16(&f.track[row * kTrackColumns * 4 + k], kTrackColumns, 4);
    }
    for (size_t k = 0; k < kFineLanes; ++k) w.lane16(&f.fineFeat[k], f.fineCount, kFineLanes);
    w.unit8(f.spec, kSpecBands);
    w.unit8(f.chroma, kChromaBands);
    for (size_t b = 0; b < kFineBands; ++b) w.lane8(&f.fineSpec[b], f.fineCount, kFineBands);

    // Original size, then the zlib stream, as the waveform's blobs
    const uint32_t rawSize = (uint32_t)w.bytes.size();
    uLongf packed = compressBound(rawSize);
    std::vector<uint8_t> out(packed + 4);
    std::memcpy(out.data(), &rawSize, 4);
    if (compress2(out.data() + 4, &packed, w.bytes.data(), rawSize, Z_DEFAULT_COMPRESSION) != Z_OK) return {};
    out.resize(packed + 4);
    return out;
}

std::optional<TrackFeatures> decodeFeatures(const uint8_t* data, size_t size) {
    if (!data || size < 5) return std::nullopt;
    uint32_t rawSize = 0;
    std::memcpy(&rawSize, data, 4);
    if (rawSize < sizeof(Header) || rawSize > rawSizeFor(kMaxFineFrames)) return std::nullopt;
    std::vector<uint8_t> bytes(rawSize);
    uLongf unpacked = rawSize;
    if (uncompress(bytes.data(), &unpacked, data + 4, (uLong)(size - 4)) != Z_OK || unpacked != rawSize) {
        return std::nullopt;
    }

    Reader r(bytes.data());
    Header header;
    r.raw(&header, sizeof(header));
    if (header.version != kFeatureVersion || header.fineCount < 2 || header.fineCount > kMaxFineFrames ||
        header.segmentCount > kMaxSegments || rawSize != rawSizeFor(header.fineCount)) {
        return std::nullopt;
    }
    for (double v : { header.duration, header.bpm, header.beatOffset, header.fineRate }) {
        if (!std::isfinite(v)) return std::nullopt;
    }
    if (header.bpm <= 0.0 || header.fineRate > kFineRate) return std::nullopt;

    TrackFeatures f;
    f.duration = header.duration;
    f.bpm = header.bpm;
    f.beatOffset = header.beatOffset;
    f.fineRate = header.fineRate;
    f.fineCount = header.fineCount;
    f.segmentCount = header.segmentCount;
    f.segments.resize(kMaxSegments * 4);
    r.raw(f.segments.data(), f.segments.size() * sizeof(float));
    for (float v : f.segments) {
        if (!std::isfinite(v)) return std::nullopt;
    }
    f.track.resize(kTrackRows * kTrackColumns * 4);
    for (size_t row = 0; row < kTrackRows; ++row) {
        for (size_t k = 0; k < 4; ++k) {
            if (!r.lane16(&f.track[row * kTrackColumns * 4 + k], kTrackColumns, 4)) return std::nullopt;
        }
    }
    f.fineFeat.resize(f.fineCount * kFineLanes);
    for (size_t k = 0; k < kFineLanes; ++k) {
        if (!r.lane16(&f.fineFeat[k], f.fineCount, kFineLanes)) return std::nullopt;
    }
    r.unit8(f.spec, kSpecBands);
    r.unit8(f.chroma, kChromaBands);
    f.fineSpec.resize(f.fineCount * kFineBands);
    for (size_t b = 0; b < kFineBands; ++b) r.lane8(&f.fineSpec[b], f.fineCount, kFineBands);
    f.ssm = selfSimilarity(f.spec, f.chroma);
    if (!f.isValid()) return std::nullopt;
    return f;
}

JL_COMPONENT_END
