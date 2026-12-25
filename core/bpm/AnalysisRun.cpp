//
//  AnalysisRun.cpp
//  core/bpm
//

#include "bpm/AnalysisRun.h"

#include "bpm/BpmValue.h"
#include "bpm/TempoEstimator.h"

#include <algorithm>
#include <string>

JL_COMPONENT_BEGIN(bpm)

namespace {

constexpr unsigned kMaxWorkers = 8;
constexpr const char *kNoTidalTempo = "TIDAL has no BPM for this track";

} // namespace

bool isTidalPath(std::string_view path) { return path.starts_with("tidal://"); }

TrackRow rowOf(std::string_view path, bool remote, std::optional<std::string_view> bpmTag, std::string_view isrc) {
    TrackRow row;
    row.isTidalStream = isTidalPath(path);
    row.isLocalFile = !row.isTidalStream && !remote;
    if (bpmTag) {
        row.currentTag = *bpmTag;
        row.currentBpm = parseBpm(*bpmTag);
    }
    row.hasIsrc = !isrc.empty();
    return row;
}

std::optional<double> tempoOf(const TidalAnswer &answer) {
    if (answer.status != TidalAnswer::Status::Found || !answer.exact || !(answer.bpm > 0.0f)) return std::nullopt;
    return answer.bpm;
}

BeatGridHints hintsOf(std::optional<std::string_view> bpmTag, const std::optional<TidalAnswer> &tidal) {
    BeatGridHints hints;
    if (bpmTag) {
        if (const auto bpm = parseBpm(*bpmTag)) hints.tagBpm = *bpm;
    }
    if (tidal) {
        if (const auto bpm = tempoOf(*tidal)) hints.tidalBpm = *bpm;
    }
    return hints;
}

bool asksTidal(const TrackRow &row) { return row.hasIsrc || row.isTidalStream; }

void applyAnswer(TrackRow &row, const TidalAnswer &answer) {
    if (const auto bpm = tempoOf(answer)) {
        row.source = ResultSource::Tidal;
        row.bpm = *bpm;
    } else if (row.isTidalStream) {
        row.problem = answer.status == TidalAnswer::Status::Unavailable ? "TIDAL unavailable (signed out, offline or rate limited)"
                                                                        : kNoTidalTempo;
    }
}

void TidalAnswers::answer(std::optional<std::size_t> row, const TidalAnswer &answer) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (row) applyAnswer(rows_->at(*row), answer);
    answered_++;
}

void TidalAnswers::done() {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        done_ = true;
    }
    wake_.notify_all();
}

bool TidalAnswers::waitDone(Millis limit) {
    std::unique_lock<std::mutex> lock(mutex_);
    return wake_.wait_for(lock, limit, [this] { return done_; });
}

std::vector<std::size_t> localWork(std::vector<TrackRow> &rows) {
    std::vector<std::size_t> out;
    for (std::size_t i = 0; i < rows.size(); i++) {
        TrackRow &row = rows[i];
        if (row.source != ResultSource::None) continue;
        if (row.isLocalFile) {
            out.push_back(i);
        } else if (row.problem.empty()) {
            row.problem = row.isTidalStream ? kNoTidalTempo : "Not a local file";
        }
    }
    return out;
}

unsigned workerCount(unsigned processors, std::size_t tracks) {
    const unsigned free = processors > 1 ? processors - 1 : 1;
    return static_cast<unsigned>(std::min<std::size_t>({ free, kMaxWorkers, tracks }));
}

void applyAnalysis(TrackRow &row, const DecodedTrack &track, const BeatGrid &grid) {
    // The network grid's tempo; no grid means no steady beat anywhere, where
    // the classic estimate would only guess (181, 187 BPM on ambient). The
    // classic estimate only where the model could not run.
    const TempoResult result = track.networkRan ? networkTempo(grid) : estimateTempo(track.envelope, track.framesPerSecond);
    if (!result.valid) {
        row.problem = track.seconds < kMinimumSeconds ? "Too short to analyze" : "No beat found";
        return;
    }
    row.source = ResultSource::Analysis;
    row.bpm = result.bpm;
    row.strength = result.strength;
}

LocalRun::LocalRun(std::vector<std::size_t> rows, unsigned workers) : rows_(std::move(rows)), current_(rows_.front()), shares_(workers) {}

void LocalRun::work(unsigned worker, const std::function<bool()> &aborting, const Analyse &analyse) {
    std::atomic<double> &share = shares_.at(worker);
    while (!aborting()) {
        const std::size_t k = next_.fetch_add(1);
        if (k >= rows_.size()) return;
        current_ = rows_[k];
        try {
            analyse(rows_[k], share);
        } catch (...) {
            return;
        }
        share = 0.0;
        finished_++;
    }
}

double LocalRun::progress() const {
    double done = static_cast<double>(finished_.load());
    for (const auto &share : shares_) done += share.load();
    return std::min(1.0, done / static_cast<double>(rows_.size()));
}

JL_COMPONENT_END
