//
//  TrackFeatureCodecTests.cpp
//  foo_jl_wave_seekbar_mac
//
//  Features blobs that are cut short, damaged or made up: decoding gives
//  nothing or a sound result, and reads and writes nothing out of bounds
//  (the sanitizers watch). Standalone: no SDK, no Xcode.
//
// TEST_DEPS: src/Core/TrackFeatureAnalyzer.cpp
// TEST_LIBS: -framework Accelerate -lz
//

#include "TestSupport.h"
#include "../src/Core/TrackFeatureCodec.h"

#include <zlib.h>
#include <cmath>
#include <cstring>
#include <limits>
#include <random>
#include <vector>

using namespace waveseek::gpu;

namespace {

constexpr size_t kHeaderSize = 48, kSegmentsSize = kMaxSegments * 4 * sizeof(float);

TrackFeatures features(size_t fineCount) {
    TrackFeatures f;
    f.fineCount = fineCount;
    f.duration = (double)fineCount / kFineRate + 2.0;
    f.bpm = 128.0;
    f.segmentCount = 3;
    f.track.assign(kTrackRows * kTrackColumns * 4, 0.25f);
    f.spec.assign(kSpecBands * kTrackColumns, 0.5f);
    f.chroma.assign(kChromaBands * kTrackColumns, 0.0f);
    f.ssm.assign(kSsmSize * kSsmSize, 0.5f);
    f.fineFeat.assign(fineCount * 4, 0.1f);
    f.fineSpec.assign(fineCount * kFineBands, 9);
    f.segments.assign(kMaxSegments * 4, 0.0f);
    return f;
}

std::vector<uint8_t> unpack(const std::vector<uint8_t>& blob) {
    uint32_t size = 0;
    std::memcpy(&size, blob.data(), 4);
    std::vector<uint8_t> raw(size);
    uLongf length = size;
    uncompress(raw.data(), &length, blob.data() + 4, (uLong)(blob.size() - 4));
    return raw;
}

// `claimed` is the size the blob says it unpacks to
std::vector<uint8_t> pack(const std::vector<uint8_t>& raw, uint32_t claimed) {
    uLongf length = compressBound((uLong)raw.size());
    std::vector<uint8_t> blob(length + 4);
    std::memcpy(blob.data(), &claimed, 4);
    compress2(blob.data() + 4, &length, raw.data(), (uLong)raw.size(), 1);
    blob.resize(length + 4);
    return blob;
}

bool sound(const std::optional<TrackFeatures>& f) {
    if (!f) return true;
    if (!f->isValid() || f->fineCount > kMaxFineFrames) return false;
    for (const auto* table : { &f->track, &f->spec, &f->chroma, &f->ssm, &f->fineFeat, &f->segments }) {
        for (float v : *table) {
            if (!std::isfinite(v)) return false;
        }
    }
    return std::isfinite(f->duration) && std::isfinite(f->bpm) && std::isfinite(f->beatOffset) && std::isfinite(f->fineRate);
}

std::optional<TrackFeatures> decode(const std::vector<uint8_t>& blob) {
    // A copy of the exact size, so a read past the end is caught
    const std::vector<uint8_t> exact(blob.begin(), blob.end());
    return decodeFeatures(exact.data(), exact.size());
}

void testTruncated(const std::vector<uint8_t>& blob) {
    TEST_CASE("cut short");
    for (size_t size = 0; size < blob.size(); size += size < 64 ? 1 : blob.size() / 40 + 1) {
        CHECK(!decode({ blob.begin(), blob.begin() + (ptrdiff_t)size }), "a part of a blob");
    }
}

void testClaimedSize(const std::vector<uint8_t>& raw) {
    TEST_CASE("claimed size");
    const uint32_t size = (uint32_t)raw.size();
    CHECK(decode(pack(raw, size)).has_value(), "the right one");
    for (uint32_t claimed : { 0u, 1u, 47u, 48u, size - 1, size + 1, size * 2, 0x7FFFFFFFu, 0xFFFFFFFFu }) {
        CHECK(!decode(pack(raw, claimed)), "another one");
    }
    // Unpacks to far more than it says
    CHECK(!decode(pack(std::vector<uint8_t>(20000000, 0), size)), "a bomb");
}

void testHeader(const std::vector<uint8_t>& raw) {
    TEST_CASE("made-up header");
    auto with = [&raw](size_t offset, const void* value, size_t length) {
        std::vector<uint8_t> bytes = raw;
        std::memcpy(bytes.data() + offset, value, length);
        return decode(pack(bytes, (uint32_t)bytes.size()));
    };
    for (uint32_t count : { 0u, 1u, 2u, 299u, 301u, 108000u, 108001u, 0x7FFFFFFFu, 0xFFFFFFFFu }) {
        CHECK(!with(4, &count, 4), "a frame count the contents don't have");
    }
    for (uint32_t count : { 65u, 0x40000000u, 0xFFFFFFFFu }) CHECK(!with(8, &count, 4), "too many sections");

    const double nan = std::numeric_limits<double>::quiet_NaN(), infinity = std::numeric_limits<double>::infinity();
    for (size_t offset : { 16, 24, 32, 40 }) {
        for (double v : { nan, infinity, -infinity }) CHECK(!with(offset, &v, 8), "a number that isn't one");
        for (double v : { 0.0, -1.0, 1e300, -1e300, 1e-300 }) CHECK(sound(with(offset, &v, 8)), "an odd number");
    }
    for (double v : { 0.0, -5.0 }) {
        CHECK(!with(16, &v, 8) && !with(24, &v, 8) && !with(40, &v, 8), "no length, tempo or rate");
    }
    // The peak of the first curve
    const float peaks[] = { std::numeric_limits<float>::quiet_NaN(), std::numeric_limits<float>::infinity(), -1.0f };
    for (float peak : peaks) CHECK(!with(kHeaderSize + kSegmentsSize, &peak, 4), "a peak that isn't one");
    const float largest = std::numeric_limits<float>::max();
    CHECK(sound(with(kHeaderSize + kSegmentsSize, &largest, 4)), "the largest peak");
}

void testRandom(const std::vector<uint8_t>& blob, const std::vector<uint8_t>& raw) {
    TEST_CASE("random damage");
    std::mt19937 random(5);
    for (int i = 0; i < 60; ++i) {
        std::vector<uint8_t> bytes = blob;
        for (int k = 0; k < 4; ++k) bytes[random() % bytes.size()] = (uint8_t)random();
        CHECK(sound(decode(bytes)), "in the stream");

        bytes = raw;
        const size_t range = i % 2 ? bytes.size() : kHeaderSize + kSegmentsSize + 8;
        for (int k = 0; k < 4; ++k) bytes[random() % range] = (uint8_t)random();
        CHECK(sound(decode(pack(bytes, (uint32_t)bytes.size()))), "in the contents");
    }
}

}  // namespace

int main() {
    const std::vector<uint8_t> blob = encodeFeatures(features(300));
    const std::vector<uint8_t> raw = unpack(blob);
    TEST_CASE("sound");
    CHECK(decode(blob).has_value() && sound(decode(blob)), "decodes");
    testTruncated(blob);
    testClaimedSize(raw);
    testHeader(raw);
    testRandom(blob, raw);
    return testsupport::summarize("TrackFeatureCodec");
}
