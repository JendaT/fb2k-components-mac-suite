//
//  BpmAnalysis.cpp
//  core/bpm/fb2k
//
//  Both phases of core/bpm/AnalysisRun.h inside one threaded_process run.
//  The decode that gives a track its tempo also gives its beat grid, stored
//  for the seekbar.
//

#include "bpm/fb2k/BpmAnalysis.h"

#include "bpm/AnalysisRun.h"
#include "bpm/fb2k/BpmJob.h"
#include "bpm/fb2k/BpmTagWriter.h"
#include "bpm/fb2k/GridProvider.h"
#include "bpm/fb2k/Platform.h"
#include "bpm/fb2k/TrackDecode.h"

#include <atomic>
#include <chrono>
#include <exception>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

namespace {

constexpr Millis kPollInterval{ 100 };

TrackRow makeRow(const metadb_handle_ptr &handle) {
    const char *path = handle->get_path();
    const bool remote = !isTidalPath(path) && filesystem::g_is_remote_or_unrecognized(path);
    std::optional<std::string_view> bpmTag;
    std::string_view isrc;
    metadb_info_container::ptr info;
    if (handle->get_info_ref(info)) {
        const file_info &fi = info->info();
        if (const char *value = fi.meta_get("BPM", 0)) bpmTag = value;
        if (const char *value = fi.meta_get("ISRC", 0)) isrc = value;
    }
    return rowOf(path, remote, bpmTag, isrc);
}

class Receiver final : public TidalReceiver {
public:
    Receiver(const std::shared_ptr<AnalysisJob> &job, std::unordered_map<const metadb_handle *, size_t> index)
        : answers(std::shared_ptr<std::vector<TrackRow>>(job, &job->rows)), index_(std::move(index)) {}

    void answer(const metadb_handle_ptr &item, const TidalAnswer &answer) override {
        const auto it = index_.find(item.get_ptr());
        answers.answer(it != index_.end() ? std::optional(it->second) : std::nullopt, answer);
    }
    void done() override { answers.done(); }
    bool cancelled() override { return answers.cancelled(); }

    TidalAnswers answers;

private:
    std::unordered_map<const metadb_handle *, size_t> index_;
};

// Returns false when the user aborted.
bool askTidal(const std::shared_ptr<AnalysisJob> &job, const std::shared_ptr<TidalLookup> &tidal, threaded_process_status &status,
              abort_callback &abort) {
    metadb_handle_list items;
    std::unordered_map<const metadb_handle *, size_t> index;
    for (size_t i = 0; i < job->rows.size(); i++) {
        if (!asksTidal(job->rows[i])) continue;
        items.add_item(job->tracks[i]);
        index[job->tracks[i].get_ptr()] = i;
    }
    if (items.get_count() == 0) return true;

    auto receiver = std::make_shared<Receiver>(job, std::move(index));
    const size_t total = items.get_count();
    status.set_item("Looking up tempo on TIDAL...");
    status.set_progress(0, total);
    fb2k::inMainThread([tidal, items, receiver] { tidal->lookup(items, receiver); });

    while (!receiver->answers.waitDone(kPollInterval)) {
        if (abort.is_aborting()) {
            receiver->answers.cancel();
            return false;
        }
        status.set_progress(receiver->answers.answered(), total);
    }
    return true;
}

void analyzeRow(TrackRow &row, const metadb_handle_ptr &handle, abort_callback &abort, std::atomic<double> &share) {
    const MonoTime started = systemClock()->continuous();
    const DecodedTrack track = decodeTrack(handle, abort, &share);
    if (!track.problem.empty()) {
        row.problem = track.problem;
        return;
    }
    const BeatGrid grid = analyseDecodedTrack(track, hintsFor(handle));
    storeAnalysedGrid(handle, grid, std::chrono::duration<double>(systemClock()->continuous() - started).count());
    applyAnalysis(row, track, grid);
}

// The workers use what the caller has on its stack, so it never leaves before them
struct WaitForWorkers {
    Lane &lane;
    ~WaitForWorkers() {
        while (!lane.waitIdle(kPollInterval)) {}
    }
};

void analyzeLocally(const std::shared_ptr<AnalysisJob> &job, threaded_process_status &status, abort_callback &abort) {
    std::vector<size_t> todo = localWork(job->rows);
    if (todo.empty()) return;
    const size_t total = todo.size();
    const unsigned workers = workerCount(pfc::getOptimalWorkerThreadCount(), total);
    LocalRun run(std::move(todo), workers);

    const std::shared_ptr<Lane> lane = executor().makeLane("BPM analysis", Priority::Utility, static_cast<int>(workers));
    WaitForWorkers wait{ *lane };
    for (unsigned worker = 0; worker < workers; worker++) {
        lane->post([&, worker] {
            run.work(worker, [&] { return abort.is_aborting(); }, [&](size_t row, std::atomic<double> &share) {
                // Decoders may leave objects to an autorelease pool. No
                // exception may pass through it.
                std::exception_ptr thrown;
                pfc::inAutoReleasePool([&] {
                    try {
                        analyzeRow(job->rows[row], job->tracks[row], abort, share);
                    } catch (...) {
                        thrown = std::current_exception();
                    }
                });
                if (thrown) std::rethrow_exception(thrown);
            });
        });
    }

    status.set_progress(0, total);
    for (bool idle = false; !idle;) {
        idle = lane->waitIdle(kPollInterval);
        status.set_progress_float(run.progress());
        status.set_item_path(job->tracks[run.current()]->get_path());
    }
}

void run(const std::shared_ptr<AnalysisJob> &job, const std::shared_ptr<TidalLookup> &tidal, threaded_process_status &status,
         abort_callback &abort) {
    try {
        if (tidal && !askTidal(job, tidal, status, abort)) return;
        status.set_title("Analyzing BPM");
        analyzeLocally(job, status, abort);
    } catch (exception_aborted const &) {
    } catch (std::exception const &e) {
        FB2K_console_formatter() << "BPM: analysis failed: " << e.what();
    }
}

void review(const std::shared_ptr<AnalysisJob> &job) {
    if (job->rows.empty()) return;
    showReview(std::make_shared<ReviewModel>(reviewOf(*job)), [job](const std::vector<ReviewModel::Tag> &tags) {
        metadb_handle_list items;
        std::vector<std::string> values;
        for (const ReviewModel::Tag &tag : tags) {
            items.add_item(job->tracks[tag.track]);
            values.push_back(tag.value);
        }
        writeBpmTags(items, values);
    });
}

} // namespace

void startAnalysis(metadb_handle_list_cref items) {
    if (items.get_count() == 0) return;

    auto job = std::make_shared<AnalysisJob>();
    std::unordered_set<const metadb_handle *> seen;
    for (size_t i = 0; i < items.get_count(); i++) {
        const metadb_handle_ptr &item = items[i];
        if (item.is_empty() || !seen.insert(item.get_ptr()).second) continue;
        job->tracks.push_back(item);
        job->rows.push_back(makeRow(item));
    }

    // Made here, on the main thread, before the workers ask for them
    executor();
    systemClock();
    // Without foo_jl_tidal everything is analysed locally
    const std::shared_ptr<TidalLookup> tidal = tidalLookup();

    auto callback = threaded_process_callback_lambda::create(
        [](threaded_process_callback::ctx_t) {},
        [job, tidal](threaded_process_status &status, abort_callback &abort) { run(job, tidal, status, abort); },
        [job](threaded_process_callback::ctx_t, bool aborted) {
            if (!aborted) review(job);
        });

    threaded_process::get()->run_modeless(
        callback,
        threaded_process::flag_show_progress | threaded_process::flag_show_item | threaded_process::flag_show_abort,
        core_api::get_main_window(), "Analyzing BPM");
}

JL_COMPONENT_END
