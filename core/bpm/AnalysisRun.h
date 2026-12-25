//
//  AnalysisRun.h
//  core/bpm
//
//  The two phases of "Analyze BPM":
//    1. TIDAL (when its component is installed): tracks with an ISRC tag and
//       tidal:// entries. Only exact matches (track ID or ISRC) are used; the
//       artist + title search is never asked for, so a cover or remaster can
//       not lend its tempo to the wrong file.
//    2. Local analysis of every local file still without a result, several
//       tracks at a time.
//

#pragma once

#include "bpm/BeatGridAnalyzer.h"
#include "bpm/TrackFeed.h"
#include "bpm/TrackRow.h"
#include "common/Base.h"
#include "common/DateTime.h"

#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

bool isTidalPath(std::string_view path);
// `remote`: foobar2000 doesn't take the path for a file on a disk. The tags
// are the first BPM and ISRC value, if there is one.
TrackRow rowOf(std::string_view path, bool remote, std::optional<std::string_view> bpmTag, std::string_view isrc);

struct TidalAnswer {
    enum class Status { Unavailable, Found, NotFound };
    Status status = Status::Unavailable;
    bool exact = false;             // matched by track ID or ISRC
    float bpm = 0;                  // 0: TIDAL has none
};
// The tempo, if the answer has one that can be trusted
std::optional<double> tempoOf(const TidalAnswer &answer);

// Tempo references for a track's beat grid
BeatGridHints hintsOf(std::optional<std::string_view> bpmTag, const std::optional<TidalAnswer> &tidal);

bool asksTidal(const TrackRow &row);
void applyAnswer(TrackRow &row, const TidalAnswer &answer);

// TIDAL answers on the main thread while the analysis waits on another one;
// answers that come after it gave up find the rows still there
class TidalAnswers {
public:
    explicit TidalAnswers(std::shared_ptr<std::vector<TrackRow>> rows) : rows_(std::move(rows)) {}

    // Without a row: an answer nobody waits for, only counted
    void answer(std::optional<std::size_t> row, const TidalAnswer &answer);
    void done();
    bool cancelled() const { return cancelled_.load(); }

    bool waitDone(Millis limit);    // false: time ran out
    void cancel() { cancelled_ = true; }
    std::size_t answered() const { return answered_.load(); }

private:
    std::shared_ptr<std::vector<TrackRow>> rows_;
    std::mutex mutex_;
    std::condition_variable wake_;
    bool done_ = false;
    std::atomic<bool> cancelled_{ false };
    std::atomic<std::size_t> answered_{ 0 };
};

// The rows to analyse here. The others without a result get their reason.
std::vector<std::size_t> localWork(std::vector<TrackRow> &rows);

// One processor is left to the rest of the computer
unsigned workerCount(unsigned processors, std::size_t tracks);

// The tempo from one decode and the grid made of it, or why there is none
void applyAnalysis(TrackRow &row, const DecodedTrack &track, const BeatGrid &grid);

// Several workers sharing the tracks of one run
class LocalRun {
public:
    // `rows` isn't empty
    LocalRun(std::vector<std::size_t> rows, unsigned workers);

    // `share` takes the decoded share of the track. It throws where the run is aborted.
    using Analyse = std::function<void(std::size_t row, std::atomic<double> &share)>;
    // One worker, each with its own number: takes the next track until none is
    // left or the run is aborted. Whatever `analyse` throws ends this worker only.
    void work(unsigned worker, const std::function<bool()> &aborting, const Analyse &analyse);

    // Finished tracks plus the decoded share of the ones in flight, so the bar
    // moves within long tracks instead of only between them. 0 to 1
    double progress() const;
    std::size_t current() const { return current_.load(); }     // the row begun last
    unsigned workers() const { return static_cast<unsigned>(shares_.size()); }

private:
    std::vector<std::size_t> rows_;
    std::atomic<std::size_t> next_{ 0 }, finished_{ 0 }, current_;
    std::vector<std::atomic<double>> shares_;
};

// The threads that run LocalRun::work
struct Workers {
    virtual ~Workers() = default;                   // returns when the last one has ended
    virtual bool waitDone(Millis limit) = 0;        // false: time ran out
};

JL_COMPONENT_END
