//
//  AnalysisReferenceTests.cpp
//  foo_wave_seekbar_mac
//
//  The analysis of SyntheticTrack.h, and the two cache blobs of it, against
//  the ones recorded in Tests/fixtures/reference. Values may differ by one
//  step of the stored format, since processors round differently.
//
//  WAVESEEK_RECORD=1 build/tests/AnalysisReferenceTests records anew.
//
// TEST_DEPS: src/Core/WaveformData.cpp src/Core/ColumnAggregator.cpp src/Core/TrackAnalyzer.cpp
// TEST_LIBS: -lz
//

#include "SyntheticTrack.h"
#include "TestSupport.h"
#include "../src/Core/TrackAnalyzer.h"

#include <cstdlib>
#include <fstream>
#include <iterator>

using namespace waveseek::analysis;

namespace {

std::string fixture(const char *name) {
    const std::string here = __FILE__;
    return here.substr(0, here.find_last_of('/') + 1) + "fixtures/reference/" + name;
}

std::vector<uint8_t> readFile(const char *name) {
    std::ifstream in(fixture(name), std::ios::binary);
    return { std::istreambuf_iterator<char>(in), {} };
}

void writeFile(const char *name, const std::vector<uint8_t> &bytes) {
    std::ofstream out(fixture(name), std::ios::binary);
    out.write((const char *)bytes.data(), (std::streamsize)bytes.size());
}

// Largest difference, INFINITY when the sizes differ
template <typename T>
double farthest(const std::vector<T> &a, const std::vector<T> &b) {
    if (a.size() != b.size()) return INFINITY;
    double worst = 0.0;
    for (size_t i = 0; i < a.size(); ++i) worst = std::max(worst, std::fabs((double)a[i] - (double)b[i]));
    return worst;
}

// The same in dB, for levels; silence only equals silence
double farthestDb(const std::vector<float> &a, const std::vector<float> &b) {
    if (a.size() != b.size()) return INFINITY;
    double worst = 0.0;
    for (size_t i = 0; i < a.size(); ++i) {
        if ((a[i] > 0.0f) != (b[i] > 0.0f)) return INFINITY;
        if (a[i] > 0.0f) worst = std::max(worst, std::fabs(10.0 * std::log10((double)a[i] / b[i])));
    }
    return worst;
}

const double kSample = 1.01 * 2.0 / 32767.0, kRms = 1.01 * 2.0 / 65535.0, kDb = 0.0101;

} // namespace

int main() {
    const std::vector<float> samples = synthetic::samples();
    TrackAnalyzer analyzer(synthetic::kSampleRate, 2, synthetic::kFrames, true);
    analyzer.process(samples.data(), synthetic::kFrames, 2);
    const WaveformData fresh = analyzer.finish();
    const std::optional<WaveformDetail> freshDetail = analyzer.takeDetail();
    TEST_CASE("analysis");
    CHECK(fresh.isValid() && freshDetail && freshDetail->isValid(), "the track analyses");
    if (!freshDetail) return testsupport::summarize("AnalysisReferenceTests");
    if (std::getenv("WAVESEEK_RECORD")) {
        writeFile("waveform.bin", fresh.compress());
        writeFile("detail.bin", freshDetail->compress());
    }

    TEST_CASE("recorded waveform");
    const std::vector<uint8_t> blob = readFile("waveform.bin");
    const auto w = WaveformData::decompress(blob.data(), blob.size());
    // Through the format once, as the recorded one went
    const std::vector<uint8_t> again = fresh.compress();
    const auto f = WaveformData::decompress(again.data(), again.size());
    CHECK(w && f, "both blobs read");
    if (!w || !f) return testsupport::summarize("AnalysisReferenceTests");
    CHECK(w->channelCount == 2 && w->sampleRate == 8000 && w->blockFrames == f->blockFrames && w->hopFrames == 800,
          "the shape");
    CHECK_NEAR(w->duration, synthetic::kFrames / 8000.0, 1e-12, "duration");
    CHECK_NEAR(f->duration, w->duration, 1e-12, "duration, analysed now");
    for (int ch = 0; ch < 2; ++ch) {
        CHECK_NEAR(farthest(w->blockMin[ch], f->blockMin[ch]), 0.0, kSample, "block minimum");
        CHECK_NEAR(farthest(w->blockMax[ch], f->blockMax[ch]), 0.0, kSample, "block maximum");
        CHECK_NEAR(farthest(w->blockRms[ch], f->blockRms[ch]), 0.0, kRms, "block RMS");
        CHECK_NEAR(farthestDb(w->hopKms[ch], f->hopKms[ch]), 0.0, kDb, "K-weighted level");
        CHECK_NEAR(farthestDb(w->hopMs[ch], f->hopMs[ch]), 0.0, kDb, "level");
    }
    CHECK_NEAR(farthest(w->hopLR, f->hopLR), 0.0, 1e-3, "correlation");
    for (int b = 0; b < 3; ++b) CHECK_NEAR(farthestDb(w->hopBand[b], f->hopBand[b]), 0.0, kDb, "band level");
    CHECK_NEAR(farthestDb(w->hopKmsSum, f->hopKmsSum), 0.0, kDb, "level over all channels");
    CHECK(!w->clipRunFrames.empty() && w->clipRunFrames == f->clipRunFrames, "clip runs");
    CHECK_NEAR(w->summary.integrated, f->summary.integrated, 1e-3, "integrated loudness");
    CHECK_NEAR(w->summary.range, f->summary.range, 1e-3, "loudness range");
    CHECK_NEAR(w->summary.truePeak, f->summary.truePeak, 1e-3, "true peak");
    CHECK_NEAR(w->summary.samplePeak, f->summary.samplePeak, 1e-3, "sample peak");
    CHECK(w->summary.clipRuns == f->summary.clipRuns, "number of clip runs");

    TEST_CASE("recorded detail");
    const std::vector<uint8_t> detailBlob = readFile("detail.bin");
    const auto d = WaveformDetail::decompress(detailBlob.data(), detailBlob.size());
    CHECK(d && d->matches(*w), "it reads, and belongs to the waveform");
    if (d) {
        CHECK(d->frames == synthetic::kFrames && d->blockFrames == freshDetail->blockFrames, "the shape");
        for (int ch = 0; ch < 2; ++ch) {
            CHECK(farthest(d->blockMin[ch], freshDetail->blockMin[ch]) <= 1.0, "minimum");
            CHECK(farthest(d->blockMax[ch], freshDetail->blockMax[ch]) <= 1.0, "maximum");
            CHECK(farthest(d->blockRms[ch], freshDetail->blockRms[ch]) <= 1.0, "RMS");
        }
    }

    // What is read and written again keeps its bytes behind the compression,
    // and its size in front of it
    TEST_CASE("written again");
    CHECK(d && d->compress().size() > 4 && std::equal(detailBlob.begin(), detailBlob.begin() + 4, d->compress().begin()),
          "the detail's size");
    const std::vector<uint8_t> rewritten = w->compress();
    const auto w2 = WaveformData::decompress(rewritten.data(), rewritten.size());
    CHECK(w2 && w2->blockMin[0] == w->blockMin[0] && w2->blockRms[1] == w->blockRms[1] && w2->hopKmsSum == w->hopKmsSum &&
              w2->clipRunFrames == w->clipRunFrames, "the same values");
    CHECK(std::equal(blob.begin(), blob.begin() + 4, rewritten.begin()), "the waveform's size");

    return testsupport::summarize("AnalysisReferenceTests");
}
