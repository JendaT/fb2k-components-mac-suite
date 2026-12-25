//
//  TrackFeedTests.cpp
//  core/bpm
//
//  From decoded chunks to the envelope and the network's beats, with a
//  stand-in for the network. fixtures/track_feed.txt has the values recorded
//  from the component when it still did this in its decode loop.
//

#include "bpm/TrackFeed.h"
#include "bpm/tests/FeedSignal.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <map>
#include <string>

using namespace jl;
using namespace jl::bpm;

namespace {

TrackFeed::MakeNetwork networkWith(NetworkChunker::Runner run, MakeRateConverter converter = {},
                                   std::shared_ptr<const Clock> clock = std::make_shared<ManualClock>()) {
    return [=](double rate) { return std::make_unique<NetworkFeed>(rate, run, converter, clock); };
}

template <typename Sample>
DecodedTrack decoded(const std::vector<Sample> &samples, unsigned channels, unsigned rate, size_t block,
                     TrackFeed::MakeNetwork network) {
    TrackFeed feed(0, std::move(network));
    const size_t frames = samples.size() / channels;
    for (size_t at = 0; at < frames; at += block) {
        CHECK(feed.add(samples.data() + at * channels, std::min(block, frames - at), channels, rate));
    }
    return feed.finish();
}

struct Recorded {
    std::vector<double> track;
    std::map<std::string, std::vector<double>> values;
};

std::vector<Recorded> readRecorded() {
    std::ifstream in(std::string(JL_FIXTURES) + "/track_feed.txt", std::ios::binary);
    std::vector<Recorded> out;
    for (std::string line; std::getline(in, line);) {
        const std::vector<std::string_view> fields = text::split(line, "\t");
        std::vector<double> values;
        for (size_t i = 1; i < fields.size(); i++) values.push_back(num::parseDouble(fields[i]).value());
        if (fields[0] == "track") out.push_back({ values, {} });
        else out.back().values[std::string(fields[0])] = values;
    }
    return out;
}

template <typename T> void checkValues(const std::vector<T> &got, const std::vector<double> &expected, double tolerance) {
    CHECK_EQ(got.size(), expected.size());
    double worst = 0.0;
    for (size_t i = 0; i < std::min(got.size(), expected.size()); i++) worst = std::max(worst, std::fabs(static_cast<double>(got[i]) - expected[i]));
    CHECK_NEAR(worst, 0.0, tolerance);
}

template <typename Sample> void checkRecorded(double tolerance) {
    const std::vector<Recorded> all = readRecorded();
    CHECK_EQ(all.size(), 3);
    for (const Recorded &r : all) {
        const auto rate = static_cast<unsigned>(r.track.at(0)), channels = static_cast<unsigned>(r.track.at(1));
        const std::vector<double> track = clickTrack(rate, channels, 35, 120.0 + rate / 22050);
        const std::vector<Sample> samples(track.begin(), track.end());
        TrackFeed feed(40, networkWith(risingBands));
        const size_t frames = samples.size() / channels;
        for (size_t at = 0; at < frames; at += 5000) {
            CHECK(feed.add(samples.data() + at * channels, std::min<size_t>(5000, frames - at), channels, rate));
        }
        CHECK_NEAR(feed.share(), r.track.at(2), 1e-9);
        const DecodedTrack d = feed.finish();
        CHECK_EQ(d.problem, "");
        CHECK(d.networkRan);
        CHECK_NEAR(d.framesPerSecond, r.track.at(3), 1e-6);
        CHECK_NEAR(d.seconds, r.track.at(4), 1e-9);
        CHECK_NEAR(static_cast<double>(d.envelope.size()), r.track.at(5), 0);
        CHECK(d.network.source == BeatSource::BeatThis);
        checkValues(d.network.beats, r.values.at("beats"), tolerance);
        checkValues(d.network.downbeats, r.values.at("downbeats"), tolerance);
        checkValues(d.network.confidence, r.values.at("confidence"), tolerance * 10);

        const BeatGrid grid = analyseDecodedTrack(d, {});
        CHECK_NEAR(grid.valid ? 1 : 0, r.track.at(6), 0);
        CHECK(grid.source == BeatSource::BeatThis);
        CHECK_NEAR(grid.bpm, r.track.at(7), 1e-6);
        CHECK_NEAR(grid.anchorSeconds, r.track.at(8), 1e-5);
        CHECK_NEAR(grid.barPhase, r.track.at(9), 0);
        CHECK_NEAR(static_cast<double>(grid.bars.size()), r.track.at(10), 0);
    }
}

TEST(recordedDouble) { checkRecorded<double>(1e-5); }
TEST(recordedFloat) { checkRecorded<float>(1e-4); }

TEST(chunkSizeMakesNoDifference) {
    const std::vector<double> samples = clickTrack(44100, 2, 32, 126);
    const DecodedTrack a = decoded(samples, 2, 44100, 1024, networkWith(risingBands));
    const DecodedTrack b = decoded(samples, 2, 44100, 90001, networkWith(risingBands));
    CHECK(a.networkRan && b.networkRan);
    CHECK_EQ(a.envelope.size(), b.envelope.size());
    checkValues(a.network.beats, b.network.beats, 1e-5);
    CHECK_EQ(a.seconds, b.seconds);
}

TEST(nothingDecoded) {
    TrackFeed feed(100, networkWith(risingBands));
    CHECK_EQ(feed.share(), 0.0);
    const DecodedTrack d = feed.finish();
    CHECK_EQ(d.problem, "No audio decoded");
    CHECK(!d.networkRan && d.envelope.empty());
}

TEST(rateChange) {
    const std::vector<double> samples = clickTrack(44100, 1, 1, 120);
    TrackFeed feed(10, networkWith(risingBands));
    CHECK(feed.add(samples.data(), samples.size(), 1, 44100));
    CHECK(!feed.add(samples.data(), samples.size(), 1, 48000));
    const DecodedTrack d = feed.finish();
    CHECK_EQ(d.problem, "Sample rate changes within the track");
    CHECK(d.envelope.empty() && !d.networkRan);
}

TEST(channelsMayChange) {
    const std::vector<double> samples = clickTrack(44100, 2, 1, 120);
    TrackFeed feed(10, networkWith(risingBands));
    CHECK(feed.add(samples.data(), samples.size(), 1, 44100));
    CHECK(feed.add(samples.data(), samples.size() / 2, 2, 44100));
    const DecodedTrack d = feed.finish();
    CHECK_EQ(d.problem, "");
    CHECK_NEAR(d.seconds, 3.0, 1e-9);
}

TEST(share) {
    const std::vector<double> samples = clickTrack(8000, 1, 1, 120);
    TrackFeed known(4, {}), over(0.5, {}), unknown(0, {}), negative(-1, {});
    for (TrackFeed *feed : { &known, &over, &unknown, &negative }) CHECK(feed->add(samples.data(), samples.size(), 1, 8000));
    CHECK_NEAR(known.share(), 0.25, 1e-12);
    CHECK_EQ(over.share(), 1.0);
    CHECK_EQ(unknown.share(), 0.0);
    CHECK_EQ(negative.share(), 0.0);
}

// What was decoded in three hours is analysed, the rest isn't asked for
TEST(threeHoursAtMost) {
    const std::vector<float> minute(100 * 60, 0.0f);
    TrackFeed feed(0, {});
    bool more = true;
    for (int i = 0; i < 180; i++) more = more && feed.add(minute.data(), minute.size(), 1, 100);
    CHECK(more);
    CHECK(!feed.add(minute.data(), 1, 1, 100));
    const DecodedTrack d = feed.finish();
    CHECK_EQ(d.problem, "");
    CHECK_NEAR(d.seconds, 3 * 3600 + 0.01, 1e-6);
}

TEST(withoutNetworkTheClassicTracker) {
    const std::vector<double> samples = clickTrack(44100, 1, 32, 126);
    int asked = 0;
    const DecodedTrack d = decoded(samples, 1, 44100, 4096, [&](double rate) {
        asked++;
        CHECK_EQ(rate, 44100.0);
        return std::unique_ptr<NetworkFeed>();
    });
    CHECK_EQ(asked, 1);
    CHECK(!d.networkRan);
    const BeatGrid grid = analyseDecodedTrack(d, {});
    CHECK(grid.valid && grid.source == BeatSource::Classic);
    CHECK_NEAR(grid.bpm, 126, 0.01);
}

// A network that fails in the middle leaves the whole track to the classic tracker
TEST(failingNetwork) {
    const std::vector<double> samples = clickTrack(22050, 1, 65, 126);
    int runs = 0;
    const DecodedTrack d = decoded(samples, 1, 22050, 4096, networkWith([&](const float *in, std::int64_t rows, float *b, float *db) {
        return ++runs < 2 && risingBands(in, rows, b, db);
    }));
    CHECK_EQ(runs, 2);
    CHECK_EQ(d.problem, "");
    CHECK(!d.networkRan && d.network.beats.empty());
    CHECK(analyseDecodedTrack(d, {}).source == BeatSource::Classic);
}

TEST(silentNetworkMeansNoGrid) {
    const std::vector<double> samples = clickTrack(22050, 1, 32, 126);
    const DecodedTrack d = decoded(samples, 1, 22050, 4096, networkWith([](const float *, std::int64_t rows, float *b, float *db) {
        std::fill_n(b, rows, -5.0f);
        std::fill_n(db, rows, -5.0f);
        return true;
    }));
    CHECK(d.networkRan && d.network.beats.empty());
    CHECK(!analyseDecodedTrack(d, {}).valid);
}

// Every other sample of 44.1 kHz audio, but only where the rate says 48 kHz
struct EveryOther final : RateConverter {
    size_t at = 0;
    bool process(const float *samples, size_t count, std::vector<float> &out) override {
        for (size_t i = 0; i < count; i++) if (at++ % 2 == 0) out.push_back(samples[i]);
        return true;
    }
    bool finish(std::vector<float> &) override { return true; }
};

TEST(converterForOtherRates) {
    const std::vector<double> samples = clickTrack(44100, 1, 32, 126);
    double asked = 0;
    const DecodedTrack d = decoded(samples, 1, 48000, 4096, networkWith(risingBands, [&](double rate) {
        asked = rate;
        return std::make_unique<EveryOther>();
    }));
    CHECK_EQ(asked, 48000.0);
    CHECK(d.networkRan);
    CHECK(d.network.beats.size() > 60);

    const DecodedTrack none = decoded(samples, 1, 48000, 4096, networkWith(risingBands));
    CHECK(!none.networkRan);
    CHECK_EQ(none.problem, "");
}

TEST(timeInTheNetwork) {
    const auto clock = std::make_shared<ManualClock>();
    const std::vector<double> samples = clickTrack(22050, 1, 32, 126);
    const DecodedTrack d = decoded(samples, 1, 22050, 4096, networkWith([&](const float *in, std::int64_t rows, float *b, float *db) {
        clock->advance(std::chrono::milliseconds(250));
        return risingBands(in, rows, b, db);
    }, {}, clock));
    CHECK_NEAR(d.networkSeconds, 0.5, 1e-9);                       // two chunks
}

} // namespace
