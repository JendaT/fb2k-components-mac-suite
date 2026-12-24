//
//  CacheBlobTests.cpp
//  foo_wave_seekbar_mac
//
//  Cache blobs against zlib used the way released versions use it: each side
//  reads what the other wrote, and both turn down the same damaged ones.
//
// TEST_DEPS: src/Core/WaveformData.cpp src/Core/ColumnAggregator.cpp src/Core/TrackAnalyzer.cpp
// TEST_LIBS: -lz
//

#include "../../../core/wave_seekbar/tests/SyntheticTrack.h"
#include "TestSupport.h"
#include "../src/Core/CoreNames.h"

#include <cstring>
#include <random>
#include <zlib.h>

using namespace waveseek::analysis;
using Blob = std::vector<uint8_t>;

namespace {

Blob releasedDeflate(const Blob &raw) {
    uLongf compressedSize = compressBound((uLong)raw.size());
    Blob out(compressedSize + 4);
    const uint32_t rawSize = (uint32_t)raw.size();
    std::memcpy(out.data(), &rawSize, 4);
    if (compress2(out.data() + 4, &compressedSize, raw.data(), (uLong)raw.size(), Z_DEFAULT_COMPRESSION) != Z_OK) return {};
    out.resize(compressedSize + 4);
    return out;
}

std::optional<Blob> releasedInflate(const Blob &blob) {
    if (blob.size() < 5) return std::nullopt;
    uint32_t rawSize;
    std::memcpy(&rawSize, blob.data(), 4);
    if (rawSize == 0 || rawSize > 64 * 1024 * 1024) return std::nullopt;
    Blob raw(rawSize);
    uLongf destLen = rawSize;
    if (uncompress(raw.data(), &destLen, blob.data() + 4, (uLong)(blob.size() - 4)) != Z_OK || destLen != rawSize) {
        return std::nullopt;
    }
    return raw;
}

template <typename T>
void compare(const T &data) {
    const Blob written = data.compress();
    const std::optional<Blob> payload = releasedInflate(written);
    CHECK(payload.has_value(), "a released version reads it");
    if (!payload) return;
    const Blob released = releasedDeflate(*payload);
    const std::optional<T> back = T::decompress(released.data(), released.size());
    CHECK(back.has_value(), "what a released version wrote reads");
    CHECK(back && releasedInflate(back->compress()) == payload, "and is the same");

    std::mt19937 rng(7);
    bool same = true;
    int refused = 0;
    for (int i = 0; i < 400; ++i) {
        Blob damaged = released;
        switch (i % 4) {
            case 0: damaged.resize(rng() % damaged.size()); break;                                  // cut off
            case 1: damaged[4 + rng() % (damaged.size() - 4)] ^= (uint8_t)(1 + rng() % 255); break; // one byte
            case 2: damaged.insert(damaged.end(), 1 + rng() % 9, (uint8_t)rng()); break;            // more after it
            case 3: damaged[rng() % 3] ^= (uint8_t)(1 + rng() % 255); break;                        // the size
        }
        const std::optional<Blob> expected = releasedInflate(damaged);
        const bool reads = T::decompress(damaged.data(), damaged.size()).has_value();
        same = same && reads == (expected == payload);
        refused += !reads;
    }
    CHECK(same, "damaged ones are turned down alike");
    CHECK(refused >= 290 && refused <= 310, "all but those with bytes after the end");
}

}  // namespace

int main() {
    const std::vector<float> samples = synthetic::samples();
    TrackAnalyzer stereo(synthetic::kSampleRate, 2, synthetic::kFrames, true);
    stereo.process(samples.data(), synthetic::kFrames, 2);
    TEST_CASE("stereo");
    compare(stereo.finish());
    TEST_CASE("detail");
    const std::optional<WaveformDetail> detail = stereo.takeDetail();
    CHECK(detail.has_value(), "there is one");
    if (detail) compare(*detail);

    TEST_CASE("mono");
    TrackAnalyzer mono(48000, 1, synthetic::kFrames, false);
    mono.process(samples.data(), synthetic::kFrames, 1);
    compare(mono.finish());

    TEST_CASE("silence");
    TrackAnalyzer silent(44100, 2, 44100, false);
    const std::vector<float> zeros(2 * 44100, 0.0f);
    silent.process(zeros.data(), 44100, 2);
    compare(silent.finish());
    return testsupport::summarize("CacheBlobTests");
}
