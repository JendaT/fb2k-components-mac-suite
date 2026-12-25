//
//  AnalysisRunTests.cpp
//  core/bpm
//

#include "bpm/AnalysisRun.h"
#include "bpm/TempoEstimator.h"
#include "common/tests/Check.h"

#include <memory>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using namespace jl;
using namespace jl::bpm;

namespace {

using Status = TidalAnswer::Status;
const TidalAnswer kExact{ Status::Found, true, 128.5f };

TEST(rows) {
    const TrackRow file = rowOf("file:///Music/a.flac", false, "127,5", "XX0000000001");
    CHECK(file.isLocalFile && !file.isTidalStream && file.hasIsrc);
    CHECK_EQ(file.currentTag, "127,5");
    CHECK_EQ(file.currentBpm.value_or(0), 127.5);
    CHECK(file.source == ResultSource::None && file.problem.empty());

    const TrackRow radio = rowOf("http://example.invalid/live", true, std::nullopt, "");
    CHECK(!radio.isLocalFile && !radio.isTidalStream && !radio.hasIsrc);
    CHECK(radio.currentTag.empty() && !radio.currentBpm);

    CHECK(rowOf("tidal://track/1", false, "fast", "").isTidalStream);
    CHECK(!rowOf("tidal://track/1", false, "fast", "").isLocalFile);
    CHECK_EQ(rowOf("tidal://track/1", false, "fast", "").currentTag, "fast");
    CHECK(!rowOf("tidal://track/1", false, "fast", "").currentBpm);
    CHECK(!rowOf("TIDAL://track/1", true, "", "").isTidalStream);
}

TEST(whoAsksTidal) {
    CHECK(asksTidal(rowOf("a.flac", false, {}, "XX0000000001")));
    CHECK(!asksTidal(rowOf("a.flac", false, {}, "")));
    CHECK(asksTidal(rowOf("tidal://track/1", false, {}, "")));
}

TEST(onlyExactAnswersCount) {
    CHECK_EQ(tempoOf(kExact).value_or(0), 128.5);
    CHECK(!tempoOf({ Status::Found, false, 128.5f }));      // artist and title only
    CHECK(!tempoOf({ Status::Found, true, 0 }));
    CHECK(!tempoOf({ Status::Unavailable, true, 128.5f }));
    CHECK(!tempoOf({ Status::NotFound, true, 128.5f }));
}

std::string problemAfter(TrackRow row, const TidalAnswer &answer) {
    applyAnswer(row, answer);
    return row.problem;
}

TEST(answers) {
    TrackRow row = rowOf("a.flac", false, {}, "XX0000000001");
    applyAnswer(row, kExact);
    CHECK(row.source == ResultSource::Tidal);
    CHECK_EQ(row.bpm, 128.5);

    // A file is analysed instead, a stream has only this
    const TrackRow file = rowOf("a.flac", false, {}, "XX0000000001"), stream = rowOf("tidal://track/1", false, {}, "");
    CHECK_EQ(problemAfter(file, { Status::Unavailable, false, 0 }), "");
    CHECK_EQ(problemAfter(file, { Status::NotFound, false, 0 }), "");
    CHECK_EQ(problemAfter(stream, { Status::Unavailable, false, 0 }), "TIDAL unavailable (signed out, offline or rate limited)");
    CHECK_EQ(problemAfter(stream, { Status::NotFound, false, 0 }), "TIDAL has no BPM for this track");
    CHECK_EQ(problemAfter(stream, { Status::Found, true, 0 }), "TIDAL has no BPM for this track");
}

TEST(hints) {
    CHECK_EQ(hintsOf("128", kExact).tagBpm, 128.0);
    CHECK_EQ(hintsOf("128", kExact).tidalBpm, 128.5);
    const BeatGridHints none;
    CHECK_EQ(hintsOf("fast", std::nullopt).tagBpm, none.tagBpm);
    CHECK_EQ(hintsOf(std::nullopt, TidalAnswer{ Status::Found, false, 90 }).tidalBpm, none.tidalBpm);
}

TEST(waitingForTidal) {
    auto rows = std::make_shared<std::vector<TrackRow>>(std::vector{ rowOf("a.flac", false, {}, "X"), rowOf("tidal://track/1", false, {}, "") });
    TidalAnswers answers(rows);
    CHECK(!answers.waitDone(Millis(1)));
    std::thread other([&] {
        answers.answer(0, kExact);
        answers.answer(std::nullopt, kExact);
        answers.answer(1, { Status::NotFound, false, 0 });
        answers.done();
    });
    while (!answers.waitDone(Millis(1000))) {}
    other.join();
    CHECK_EQ(answers.answered(), 3u);
    CHECK((*rows)[0].source == ResultSource::Tidal);
    CHECK((*rows)[1].source == ResultSource::None && !(*rows)[1].problem.empty());
    CHECK(!answers.cancelled());
}

TEST(answersAfterTheUserGaveUp) {
    auto rows = std::make_shared<std::vector<TrackRow>>(1);
    const std::weak_ptr<std::vector<TrackRow>> watched = rows;
    {
        TidalAnswers answers(std::exchange(rows, nullptr));
        answers.cancel();
        CHECK(answers.cancelled());
        answers.answer(0, kExact);
        CHECK(!watched.expired());
    }
    CHECK(watched.expired());
}

TEST(whatIsLeftForHere) {
    std::vector<TrackRow> rows{ rowOf("a.flac", false, {}, ""), rowOf("b.flac", false, {}, "X"), rowOf("http://example.invalid", true, {}, ""),
                                rowOf("tidal://track/1", false, {}, ""), rowOf("tidal://track/2", false, {}, ""), rowOf("c.flac", false, {}, "") };
    applyAnswer(rows[1], kExact);
    applyAnswer(rows[4], { Status::Unavailable, false, 0 });
    CHECK(localWork(rows) == (std::vector<std::size_t>{ 0, 5 }));
    CHECK_EQ(rows[2].problem, "Not a local file");
    CHECK_EQ(rows[3].problem, "TIDAL has no BPM for this track");
    CHECK_EQ(rows[4].problem, "TIDAL unavailable (signed out, offline or rate limited)");
    CHECK(rows[0].problem.empty() && rows[1].problem.empty());
}

TEST(workers) {
    CHECK_EQ(workerCount(0, 100), 1u);      // unknown
    CHECK_EQ(workerCount(1, 100), 1u);
    CHECK_EQ(workerCount(4, 100), 3u);
    CHECK_EQ(workerCount(32, 100), 8u);
    CHECK_EQ(workerCount(32, 2), 2u);
}

TEST(tempoFromTheGrid) {
    DecodedTrack track;
    track.networkRan = true;
    track.seconds = 200;
    BeatGrid grid;
    TrackRow row;
    applyAnalysis(row, track, grid);
    CHECK_EQ(row.problem, "No beat found");
    track.seconds = 5.9;
    applyAnalysis(row, track, grid);
    CHECK_EQ(row.problem, "Too short to analyze");
    CHECK(row.source == ResultSource::None);

    TrackRow found;
    grid.valid = true;
    grid.bpm = 173.98;
    grid.tempoStrength = 0.25f;
    grid.source = BeatSource::BeatThis;
    applyAnalysis(found, track, grid);
    CHECK(found.source == ResultSource::Analysis && found.problem.empty());
    CHECK_EQ(found.bpm, 173.98);
    CHECK_EQ(found.strength, 0.25);
}

// Without the network the classic estimate decides, whatever the grid says
TEST(tempoWithoutTheNetwork) {
    DecodedTrack track;
    track.framesPerSecond = 100;
    track.seconds = 40;
    track.envelope.assign(4000, 0.0f);
    for (std::size_t i = 0; i < track.envelope.size(); i += 50) track.envelope[i] = 1;
    const TempoResult expected = estimateTempo(track.envelope, 100);
    CHECK(expected.valid);
    TrackRow row;
    applyAnalysis(row, track, {});
    CHECK(row.source == ResultSource::Analysis);
    CHECK_EQ(row.bpm, expected.bpm);
    CHECK_EQ(row.strength, expected.strength);
}

const auto never = [] { return false; };

TEST(progressMovesWithinTracks) {
    LocalRun run({ 4, 7 }, 1);
    CHECK_EQ(run.current(), 4u);
    CHECK_EQ(run.progress(), 0.0);
    std::vector<double> seen;
    std::vector<std::size_t> order;
    run.work(0, never, [&](std::size_t row, std::atomic<double> &share) {
        order.push_back(row);
        CHECK_EQ(run.current(), row);
        seen.push_back(run.progress());     // the track before counts once
        share = 0.5;
        seen.push_back(run.progress());
        share = 1.5;                    // longer than the file says
        seen.push_back(run.progress());
    });
    CHECK(order == (std::vector<std::size_t>{ 4, 7 }));
    CHECK(seen == (std::vector{ 0.0, 0.25, 0.75, 0.5, 0.75, 1.0 }));
    CHECK_EQ(run.progress(), 1.0);
}

TEST(aThrowEndsOneWorker) {
    LocalRun run({ 0, 1, 2, 3 }, 2);
    std::vector<std::size_t> begun;
    const LocalRun::Analyse analyse = [&](std::size_t row, std::atomic<double> &) {
        begun.push_back(row);
        if (row == 1) throw std::runtime_error("no");
    };
    run.work(0, never, analyse);
    CHECK(begun == (std::vector<std::size_t>{ 0, 1 }));
    run.work(1, never, analyse);
    CHECK(begun == (std::vector<std::size_t>{ 0, 1, 2, 3 }));
    CHECK_EQ(run.progress(), 0.75);
}

TEST(abortStopsBetweenTracks) {
    LocalRun run({ 0, 1, 2 }, 1);
    int analysed = 0;
    run.work(0, [&] { return analysed == 2; }, [&](std::size_t, std::atomic<double> &) { analysed++; });
    CHECK_EQ(analysed, 2);
}

TEST(everyTrackOnceAmongWorkers) {
    std::vector<std::size_t> rows;
    for (std::size_t i = 0; i < 500; i++) rows.push_back(i * 2);
    LocalRun run(rows, 6);
    CHECK_EQ(run.workers(), 6u);
    std::vector<std::atomic<int>> times(1000);
    std::vector<std::thread> threads;
    for (unsigned worker = 0; worker < run.workers(); worker++) {
        threads.emplace_back([&, worker] { run.work(worker, never, [&](std::size_t row, std::atomic<double> &) { times[row]++; }); });
    }
    for (std::thread &thread : threads) thread.join();
    bool once = true;
    for (std::size_t i = 0; i < times.size(); i++) once = once && times[i] == (i % 2 == 0 ? 1 : 0);
    CHECK(once);
    CHECK_EQ(run.progress(), 1.0);
}

} // namespace
