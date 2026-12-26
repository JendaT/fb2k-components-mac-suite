//
//  TrackFeatureReferenceTests.cpp
//  foo_wave_seekbar_mac
//
//  What version 2.3.0 stored of FeatureTrack.h: it is read, gives the same
//  bytes when it is packed again, and today's analysis of the track agrees.
//  Another FFT and logarithm round a few of the 8-bit levels the other way.
//

#include "FeatureTrack.h"
#include "TestSupport.h"
#include "common/gzip/Gzip.h"
#include "wave_seekbar/TrackFeatureAnalyzer.h"
#include "wave_seekbar/TrackFeatureCodec.h"

#include <fstream>
#include <iterator>

using namespace jl::wave_seekbar;

namespace {

std::vector<uint8_t> stored() {
    std::ifstream file(JL_FIXTURES "/features-2.3.0.bin", std::ios::binary);
    return { std::istreambuf_iterator<char>(file), {} };
}

jl::Bytes contents(const std::vector<uint8_t>& blob) {
    return jl::inflateZlib({ blob.data() + 4, blob.size() - 4 }, 100000000).value();
}

struct Difference {
    double most = 0.0;
    size_t count = 0;       // by more than `level`
};
template <class T> Difference difference(const std::vector<T>& a, const std::vector<T>& b, double level) {
    if (a.size() != b.size()) return { INFINITY, a.size() };
    Difference d;
    for (size_t i = 0; i < a.size(); ++i) {
        const double by = std::fabs(static_cast<double>(a[i]) - static_cast<double>(b[i]));
        d.most = std::max(d.most, by);
        d.count += by > level;
    }
    return d;
}

std::optional<TrackFeatures> analysed() {
    const std::vector<float> pcm = featuretrack::samples();
    TrackFeatureAnalyzer analyzer(featuretrack::kRate, pcm.size() / 2);
    analyzer.process(pcm.data(), pcm.size() / 2, 2);
    std::vector<FeaturePart> parts;
    parts.push_back(analyzer.takePart());
    return TrackFeatureAnalyzer::finish(std::move(parts));
}

}  // namespace

int main() {
    const std::vector<uint8_t> blob = stored();
    TEST_CASE("read");
    CHECK(blob.size() > 1000, "the fixture is there");
    const auto was = decodeFeatures(blob.data(), blob.size());
    CHECK(was && was->isValid(), "it is read");
    if (!was) return testsupport::summarize("TrackFeatureReference");
    CHECK(contents(encodeFeatures(*was)) == contents(blob), "packed again it is the same");

    TEST_CASE("analysed today");
    const auto now = analysed();
    CHECK(now && now->isValid(), "features");
    if (!now) return testsupport::summarize("TrackFeatureReference");
    CHECK(now->duration == was->duration && now->fineRate == was->fineRate && now->fineCount == was->fineCount, "size");
    CHECK_NEAR(now->bpm, was->bpm, 1e-9, "tempo");
    CHECK_NEAR(now->beatOffset, was->beatOffset, 1e-9, "beat");
    CHECK(now->segmentCount == was->segmentCount, "sections");
    CHECK(difference(now->segments, was->segments, 1.0).most < 1e-4, "their edges, kinds and levels");
    CHECK(difference(now->track, was->track, 1.0).most < 4e-4, "columns");
    CHECK(difference(now->fineFeat, was->fineFeat, 1.0).most < 1e-4, "fine features");
    CHECK(difference(now->ssm, was->ssm, 1.0).most < 2e-3, "self-similarity");
    const Difference spec = difference(now->spec, was->spec, 1e-3), chroma = difference(now->chroma, was->chroma, 1e-3),
                     fine = difference(now->fineSpec, was->fineSpec, 0.5);
    printf("     8-bit levels off: spectrum %zu, chroma %zu, fine spectrum %zu; track %.2g, fine %.2g, similarity %.2g\n", spec.count, chroma.count,
           fine.count, difference(now->track, was->track, 1.0).most, difference(now->fineFeat, was->fineFeat, 1.0).most,
           difference(now->ssm, was->ssm, 1.0).most);
    CHECK(spec.most < 1.01 / 255.0 && spec.count <= 100, "spectrum");
    CHECK(chroma.most < 1.01 / 255.0 && chroma.count <= 100, "chroma");
    CHECK(fine.most <= 1.0 && fine.count <= 100, "fine spectrum");
    return testsupport::summarize("TrackFeatureReference");
}
