//
//  GroupDetectionService.mm
//  foo_simplaylist_mac
//
//  See GroupDetectionService.h.
//

#include "GroupDetectionService.h"

#import "PlaylistCallbacks.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"
#include "../Core/BackgroundBuildPolicy.h"
#include "../Core/CompilationGroupKey.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/ShutdownGate.h"
#include "../Core/TitleFormatHelper.h"
#if SIMPLAYLIST_PROBE
#import "OpenPathProbe.h"
#endif

#include <algorithm>
#include <atomic>
#include <cstring>
#include <string>
#include <utility>

namespace simplaylist {

namespace {

// The one switch: false makes every read the plain loop, with nothing else changing, if the shadow
// check finds that formatTitle_v2 differs or the timings find queryMultiParallel slower. The check
// itself asks for each kind of read by name, so it goes on comparing all three.
constexpr bool kBatchedMetadbReads = true;

enum class Reads { Parallel, Batch, Loop };

// What a read's marks say it is, query_called's b: OpenPathTimers.h.
enum QueryKind : int32_t {
    kQueryBatch = 0,       // queryMulti, on the thread that asks
    kQueryParallel = 1,    // queryMultiParallel
    kQueryBackground = 2,  // the background builder's queryMulti, on its own thread (N1)
};

// How a source reads, and what its marks say it is. The loop that stands in for a queryMultiParallel
// marks itself as one, for the in-flight trial and the report with the switch off. That's untested:
// the switch has been on in every build so far.
struct ReadPlan {
    Reads reads;
    int32_t markedAs;
};

// What a job reads with. Compiled once per job, on the thread that asks, and used by all of the
// host's threads at once, as sort_by_format does. The metadb goes with it, so a worker has no
// service to look up on its way through a quit.
struct CompiledSpec {
    titleformat_object::ptr header;
    titleformat_object::ptr subgroup;  // empty if the spec has none
    titleformat_object::ptr group;     // the group pattern (P9-D10), empty if the spec has none
    titleformat_object::ptr compilation;  // "1" for a track tagged as a compilation; with a group pattern only
    metadb_v2::ptr metadb;             // empty on a host without it, which reads in a loop

    explicit CompiledSpec(const GroupSpec &spec) {
        header = TitleFormatHelper::compileWithFallback(spec.headerPattern.c_str(), nullptr);
        if (!spec.subgroupPattern.empty()) {
            subgroup = TitleFormatHelper::compileWithFallback(spec.subgroupPattern.c_str(), nullptr);
        }
        if (spec.hasGroupPattern()) {
            group = TitleFormatHelper::compileWithFallback(spec.groupPattern.c_str(), nullptr);
            compilation = TitleFormatHelper::compileWithFallback(kCompilationFlagScript, nullptr);
        }
        metadb_v2::tryGet(metadb);
    }
};

#if SIMPLAYLIST_PROBE

// A query's call, its first answer and its return, for the in-flight trial and the report. a = the
// query's number in this process, b = its QueryKind, c = tracks. The first answer is how a worker knows
// it's inside the call: by then the host's threads are running. Until then, the call's mark is what says
// it's in one.
class QueryMarks {
public:
    QueryMarks(int32_t kind, size_t tracks) : m_id(nextId()), m_kind(kind), m_tracks((int32_t)tracks) {
        SPL_MARK(query_called, m_id, m_kind, m_tracks);
    }
    ~QueryMarks() { SPL_MARK(query_returned, m_id, m_kind, m_tracks); }

    void entered() {
        if (!m_entered.load(std::memory_order_relaxed) && !m_entered.exchange(true, std::memory_order_relaxed)) {
            SPL_MARK(query_entered, m_id, m_kind, m_tracks);
        }
    }

private:
    static int32_t nextId() {
        static std::atomic<int32_t> latest{0};
        return latest.fetch_add(1, std::memory_order_relaxed) + 1;
    }

    const int32_t m_id;
    const int32_t m_kind;
    const int32_t m_tracks;
    std::atomic<bool> m_entered{false};
};

#else

struct QueryMarks {
    QueryMarks(int32_t, size_t) {}
    void entered() {}
};

#endif

// A job's tracks as detection reads them. Reads hold until the next prepare.
class SdkTrackSource final : public TrackSource {
public:
    SdkTrackSource(const metadb_handle_list &handles, const CompiledSpec &compiled, ReadPlan plan)
        : m_handles(handles), m_compiled(compiled), m_plan(plan) {}

    size_t count() const override { return m_handles.get_count(); }

    void prepare(size_t begin, size_t end) override {
        const size_t tracks = end - begin;
        m_begin = begin;
        m_headers.resize(tracks);
        m_subgroups.resize(m_compiled.subgroup.is_valid() ? tracks : 0);
        m_keys.resize(m_compiled.group.is_valid() ? tracks : 0);
        for (std::string &text : m_headers) text.clear();
        for (std::string &text : m_subgroups) text.clear();
        for (std::string &text : m_keys) text.clear();
        m_lengths.assign(tracks, 0);
#if defined(DEBUG) || SIMPLAYLIST_PROBE
        m_answered.assign(tracks, 0);
        m_noInfo.assign(tracks, 0);
#endif
        if (tracks == 0) return;

        switch (m_plan.reads) {
            case Reads::Parallel:
                readParallel(tracks);
                break;
            case Reads::Batch:
                readBatch(tracks);
                break;
            case Reads::Loop:
                readLoop(tracks);
                break;
        }
    }

    const char *header(size_t i) override { return m_headers[i - m_begin].c_str(); }
    const char *subgroup(size_t i) override { return m_subgroups[i - m_begin].c_str(); }
    double length(size_t i) override { return m_lengths[i - m_begin]; }
    const char *key(size_t i) override {
        return m_compiled.group.is_valid() ? m_keys[i - m_begin].c_str() : m_headers[i - m_begin].c_str();
    }

#if defined(DEBUG) || SIMPLAYLIST_PROBE
    bool answered(size_t i) const { return m_answered[i - m_begin] != 0; }
    bool noInfo(size_t i) const { return m_noInfo[i - m_begin] != 0; }
#endif

private:
    // Each track has its own slot, so the host's threads share nothing here. The list itself is
    // indexed through m_handles, which doesn't touch a track's reference count.
    void answer(size_t slot, const metadb_v2::rec_t &record, pfc::string8 &buffer) {
        const metadb_handle_ptr &handle = m_handles[m_begin + slot];
        handle->formatTitle_v2_(record, nullptr, buffer, m_compiled.header, nullptr);
        m_headers[slot] = buffer.c_str();
        if (m_compiled.subgroup.is_valid()) {
            handle->formatTitle_v2_(record, nullptr, buffer, m_compiled.subgroup, nullptr);
            m_subgroups[slot] = buffer.c_str();
        }
        if (m_compiled.group.is_valid()) {
            handle->formatTitle_v2_(record, nullptr, buffer, m_compiled.group, nullptr);
            const std::string groupText = buffer.c_str();
            bool compilation = false;
            if (m_compiled.compilation.is_valid()) {
                handle->formatTitle_v2_(record, nullptr, buffer, m_compiled.compilation, nullptr);
                compilation = *buffer.c_str() != '\0';
            }
            m_keys[slot] = groupKeyFor(groupText.c_str(), compilation, m_headers[slot].c_str());
        }
        m_lengths[slot] = record.info.is_valid() ? record.info->info().get_length() : 0;
#if defined(DEBUG) || SIMPLAYLIST_PROBE
        m_answered[slot] = 1;
        m_noInfo[slot] = record.info.is_valid() ? 0 : 1;
#endif
    }

    void readParallel(size_t tracks) {
        struct Thread {
            Thread() { buffer.prealloc(512); }
            pfc::string8 buffer;
        };
        QueryMarks marks(m_plan.markedAs, tracks);
        const pfc::list_partial_ref_t<metadb_handle_ptr> part(m_handles, m_begin, tracks);
        m_compiled.metadb->queryMultiParallelEx_<Thread>(part, [&](size_t i, const metadb_v2::rec_t &record, Thread &thread) {
            marks.entered();
            answer(i, record, thread.buffer);
        });
    }

    void readBatch(size_t tracks) {
        QueryMarks marks(m_plan.markedAs, tracks);
        pfc::string8 buffer;
        const pfc::list_partial_ref_t<metadb_handle_ptr> part(m_handles, m_begin, tracks);
        m_compiled.metadb->queryMulti_(part, [&](size_t i, const metadb_v2::rec_t &record) {
            marks.entered();
            answer(i, record, buffer);
        });
    }

    // What every worker did before metadb_v2: the metadb asked per track, on one thread.
    void readLoop(size_t tracks) {
        QueryMarks marks(m_plan.markedAs, tracks);
        pfc::string8 buffer;
        for (size_t slot = 0; slot < tracks; slot++) {
            const metadb_handle_ptr &handle = m_handles[m_begin + slot];
            handle->format_title(nullptr, buffer, m_compiled.header, nullptr);
            m_headers[slot] = buffer.c_str();
            if (m_compiled.subgroup.is_valid()) {
                handle->format_title(nullptr, buffer, m_compiled.subgroup, nullptr);
                m_subgroups[slot] = buffer.c_str();
            }
            if (m_compiled.group.is_valid()) {
                handle->format_title(nullptr, buffer, m_compiled.group, nullptr);
                const std::string groupText = buffer.c_str();
                bool compilation = false;
                if (m_compiled.compilation.is_valid()) {
                    handle->format_title(nullptr, buffer, m_compiled.compilation, nullptr);
                    compilation = *buffer.c_str() != '\0';
                }
                m_keys[slot] = groupKeyFor(groupText.c_str(), compilation, m_headers[slot].c_str());
            }
            m_lengths[slot] = handle->get_length();
#if defined(DEBUG) || SIMPLAYLIST_PROBE
            m_answered[slot] = 1;
#endif
            marks.entered();
        }
    }

    const metadb_handle_list &m_handles;
    const CompiledSpec &m_compiled;
    const ReadPlan m_plan;
    size_t m_begin = 0;
    std::vector<std::string> m_headers;
    std::vector<std::string> m_subgroups;
    std::vector<std::string> m_keys;  // the group pattern's text, only with one
    std::vector<double> m_lengths;
#if defined(DEBUG) || SIMPLAYLIST_PROBE
    std::vector<char> m_answered;
    std::vector<char> m_noInfo;
#endif
};

ReadPlan readsWanted(const CompiledSpec &compiled, Reads wanted, int32_t markedAs) {
    return {kBatchedMetadbReads && compiled.metadb.is_valid() ? wanted : Reads::Loop, markedAs};
}

ReadPlan readsWanted(const CompiledSpec &compiled, Reads wanted) {
    return readsWanted(compiled, wanted, wanted == Reads::Parallel ? kQueryParallel : kQueryBatch);
}

// What a full layout needs before it can be cached, from the very list it was detected on.
GroupLayoutPtr withFingerprint(const GroupLayoutPtr &detected, const TrackList &tracks) {
    if (!detected) return nullptr;
    auto layout = std::make_shared<GroupLayout>(*detected);
    layout->fingerprint = layoutFingerprint(layout->groupStarts, layout->itemCount, tracks);
    return layout;
}

// onMain: the span read inline, which times its fingerprint (E1). A worker's isn't marked: its read is what span_bg and
// val_bg are for.
GroupLayoutPtr detectJob(const LayoutDetector::Job &job, const CompiledSpec &compiled, Reads reads, const Cancelled &cancelled,
                         bool onMain) {
    SdkTrackSource source(handlesOf(*job.tracks), compiled, readsWanted(compiled, reads));
    GroupLayoutPtr detected = job.base && job.dirty ? detectSpan(source, job.spec, *job.base, *job.dirty, cancelled)
                                                    : detectFull(source, job.spec, cancelled);
    if (onMain) SPL_BEGIN(span_print);
    GroupLayoutPtr result = withFingerprint(detected, *job.tracks);
    if (onMain) SPL_END(span_print);
    return result;
}

// What the block on its queue owns, in the shutdown gate from when it's queued. Counted as a job out for as long
// as it lives, which the background builder waits for (N1).
struct AsyncWork {
    DetectionJobCount counted;
    LayoutDetector::Job job;
    CompiledSpec compiled;

    explicit AsyncWork(LayoutDetector::Job &&asked) : job(std::move(asked)), compiled(job.spec) {}
};

const char *workerName(LayoutDetector::Path path) {
    switch (path) {
        case LayoutDetector::Path::Continuation: return "Group detection continuation";
        case LayoutDetector::Path::Validation: return "Group validation";
        case LayoutDetector::Path::Span: return "Group detection span";
    }
    return "Group detection continuation";
}

const char *hopName(LayoutDetector::Path path) {
    switch (path) {
        case LayoutDetector::Path::Continuation: return "Group detection merge";
        case LayoutDetector::Path::Validation: return "Group validation apply";
        case LayoutDetector::Path::Span: return "Group detection span apply";
    }
    return "Group detection merge";
}

// A worker's timers by the path it's on. The end of the hop is in each path's completion. A span's
// read is span_bg from queued to built, as val_bg is a validation's.
void markQueued(LayoutDetector::Path path) {
    switch (path) {
        case LayoutDetector::Path::Continuation: SPL_BEGIN(cont_wait); break;
        case LayoutDetector::Path::Validation: SPL_BEGIN(val_bg); break;
        case LayoutDetector::Path::Span: SPL_BEGIN(span_bg); break;
    }
}

void markStarted(LayoutDetector::Path path) {
    switch (path) {
        case LayoutDetector::Path::Continuation: SPL_END(cont_wait); break;
        case LayoutDetector::Path::Validation: break;
        case LayoutDetector::Path::Span: break;
    }
}

void markBuildBegin(LayoutDetector::Path path) {
    switch (path) {
        case LayoutDetector::Path::Continuation: SPL_BEGIN(cont_build); break;
        case LayoutDetector::Path::Validation: SPL_BEGIN(val_build); break;
        case LayoutDetector::Path::Span: break;
    }
}

void markBuildEnd(LayoutDetector::Path path) {
    switch (path) {
        case LayoutDetector::Path::Continuation: SPL_END(cont_build); break;
        case LayoutDetector::Path::Validation:
            SPL_END(val_build);
            SPL_END(val_bg);
            break;
        case LayoutDetector::Path::Span: SPL_END(span_bg); break;
    }
}

void markHopBegin(LayoutDetector::Path path) {
    switch (path) {
        case LayoutDetector::Path::Continuation: SPL_BEGIN(cont_hop); break;
        case LayoutDetector::Path::Validation: SPL_BEGIN(val_main); break;
        case LayoutDetector::Path::Span: SPL_BEGIN(span_hop); break;
    }
}

// What a lookup's block owns, in the shutdown gate from when it's queued: releasing either list is a
// run of host calls.
struct FindWork {
    TrackListPtr tracks;
    ChangedTracksPtr changed;
};

}  // namespace

GroupDetectionService::GroupDetectionService()
    : m_queue(dispatch_queue_create("foo_simplaylist.detection",
                                    dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0))),
      m_findQueue(dispatch_queue_create("foo_simplaylist.changed_tracks",
                                        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0))) {}

GroupLayoutPtr GroupDetectionService::detectWindowNow(const TrackListPtr &tracks, const GroupSpec &spec, size_t target,
                                                      size_t before, size_t after) {
    SPL_BEGIN(sync_compile);
    const CompiledSpec compiled(spec);
    SPL_END(sync_compile);
    SPL_BEGIN(sync_build);
    SdkTrackSource source(handlesOf(*tracks), compiled, readsWanted(compiled, Reads::Batch));
    GroupLayoutPtr window = detectWindow(source, spec, target, before, after);
    SPL_END(sync_build);
    return window;
}

GroupLayoutPtr GroupDetectionService::detectSpanNow(const Job &job) {
    SPL_BEGIN(span_compile);
    const CompiledSpec compiled(job.spec);
    SPL_END(span_compile);
    return detectJob(job, compiled, Reads::Batch, nullptr, true);
}

void GroupDetectionService::detectAsync(Job job, Done done, Failed failed) {
    dispatch_assert_queue(dispatch_get_main_queue());
    const Path path = job.path;
    const Cancelled cancelled = m_tokens.cancelledFor(m_tokens.begin());

    SPL_BEGIN(job_compile);
    auto work = std::make_shared<GateHeld<AsyncWork>>(hostShutdownGate(), std::move(job));
    SPL_END(job_compile);

    markQueued(path);
    dispatch_async(m_queue, ^{
        const bool finished = runGuarded(workerName(path), ^{
            markStarted(path);
            if (!*work || cancelled()) return;
#if SIMPLAYLIST_PROBE
            if (SPL_PROBE_ARMED()) {
                spl_probe::holdDetectionWorker(cancelled);
                if (cancelled()) return;
            }
#endif

            markBuildBegin(path);
            GroupLayoutPtr result = detectJob(work->value().job, work->value().compiled, Reads::Parallel, cancelled, false);
            if (!result) return;
            markBuildEnd(path);
            if (cancelled()) return;

            // Captures no part of the job: its place in the gate would then wait for main.
            markHopBegin(path);
            dispatchAsyncGuarded(dispatch_get_main_queue(), hopName(path), ^{
                if (cancelled()) return;
                // From the hop's start on main, where markHopBegin's spans hold the wait for main too (P9S-F).
                SPL_BEGIN(job_land);
                // The flush-first rule, for an answer: it's about the tracks as they were when the job
                // began, and an edit noted since has its flush queued behind this. A flush that refreshes
                // this panel cancels the job, and its new one answers instead, so a list from before
                // the edit never goes up over it. One that changes nothing here leaves the answer to land.
                SimPlaylistCallbackManager::instance().flushPendingNow();
                if (!cancelled()) done(result);
                SPL_END(job_land, path == Path::Continuation ? 1 : (path == Path::Validation ? 2 : 3));
            });
        });
        // It threw, and the guard has logged it: no answer is coming. A job still wanted says so on main, flush first as
        // an answer does, so an edit noted since starts its own job and this one's failure is dropped with the cancel.
        // Captures nothing of the job, as the answer's hop doesn't.
        if (finished || cancelled()) return;
        dispatchAsyncGuarded(dispatch_get_main_queue(), hopName(path), ^{
            if (cancelled()) return;
            SimPlaylistCallbackManager::instance().flushPendingNow();
            if (!cancelled()) failed();
        });
    });
}

void GroupDetectionService::cancelAll() {
    m_tokens.cancelAll();
}

void GroupDetectionService::findTracksAsync(TrackListPtr tracks, ChangedTracksPtr changed, Found found, Failed failed) {
    dispatch_assert_queue(dispatch_get_main_queue());
    auto work = std::make_shared<GateHeld<FindWork>>(hostShutdownGate(), FindWork{std::move(tracks), std::move(changed)});
    dispatch_async(m_findQueue, ^{
        const bool finished = runGuarded("Changed tracks", ^{
            if (!*work || hostIsShuttingDown()) return;
            const FindWork &asked = work->value();
            SPL_BEGIN(find_bg);
            auto positions = std::make_shared<const std::vector<IndexRange>>(asked.changed->positionsIn(*asked.tracks));
#if SIMPLAYLIST_PROBE
            size_t foundTracks = 0;
            for (const IndexRange &range : *positions) foundTracks += range.end - range.begin;
            SPL_END(find_bg, (int32_t)foundTracks, (int32_t)asked.changed->count(), (int32_t)asked.tracks->count());
#endif

            // Captures no part of the work, as a job's hop doesn't. An answer is about the list as it was asked
            // for, so what the callbacks have noted since goes to the panels first.
            dispatchAsyncGuarded(dispatch_get_main_queue(), "Changed tracks found", ^{
                if (hostIsShuttingDown()) return;
                SPL_BEGIN(find_hop);
                SimPlaylistCallbackManager::instance().flushPendingNow();
                found(*positions);
                SPL_END(find_hop);
            });
        });
        // It threw, and the guard has logged it: the lookup has no answer, and says so on main in its place, flush first.
        if (finished || hostIsShuttingDown()) return;
        dispatchAsyncGuarded(dispatch_get_main_queue(), "Changed tracks failed", ^{
            if (hostIsShuttingDown()) return;
            SimPlaylistCallbackManager::instance().flushPendingNow();
            failed();
        });
    });
}

struct BackgroundDetection::State {
    TrackListPtr tracks;
    GroupSpec spec;
    CompiledSpec compiled;

    State(TrackListPtr list, const GroupSpec &asked) : tracks(std::move(list)), spec(asked), compiled(asked) {}
};

BackgroundDetection::BackgroundDetection(TrackListPtr tracks, const GroupSpec &spec)
    : m_state(std::make_unique<State>(std::move(tracks), spec)) {}

BackgroundDetection::~BackgroundDetection() = default;

size_t BackgroundDetection::count() const {
    return m_state->tracks ? m_state->tracks->count() : 0;
}

GroupLayoutPtr BackgroundDetection::run(size_t chunkTracks, const Cancelled &between) {
    if (!m_state->tracks) return nullptr;
    SdkTrackSource source(handlesOf(*m_state->tracks), m_state->compiled,
                          readsWanted(m_state->compiled, Reads::Batch, kQueryBackground));
    return withFingerprint(detectFull(source, m_state->spec, between, chunkTracks), *m_state->tracks);
}

#if defined(DEBUG) || SIMPLAYLIST_PROBE

DetectionShadow runDetectionShadow(const metadb_handle_list &tracks, const GroupSpec &spec, const Cancelled &cancelled) {
    DetectionShadow shadow;
    const CompiledSpec compiled(spec);
    if (compiled.metadb.is_empty()) return shadow;

    const bool hasSubgroup = compiled.subgroup.is_valid();
    const bool hasKey = compiled.group.is_valid();
    SdkTrackSource parallel(tracks, compiled, {Reads::Parallel, kQueryParallel});
    SdkTrackSource batch(tracks, compiled, {Reads::Batch, kQueryBatch});
    SdkTrackSource loop(tracks, compiled, {Reads::Loop, kQueryBatch});

    const size_t count = tracks.get_count();
    for (size_t begin = 0; begin < count;) {
        if (cancelled && cancelled()) break;
        const size_t end = begin + std::min(kDetectionChunk, count - begin);
        parallel.prepare(begin, end);
        batch.prepare(begin, end);
        loop.prepare(begin, end);
        for (size_t i = begin; i < end; i++) {
            const bool headerSame = strcmp(parallel.header(i), loop.header(i)) == 0;
            const bool subgroupSame = !hasSubgroup || strcmp(parallel.subgroup(i), loop.subgroup(i)) == 0;
            const bool keySame = !hasKey || strcmp(parallel.key(i), loop.key(i)) == 0;
            const bool lengthSame = parallel.length(i) == loop.length(i);
            const bool batchSame = strcmp(batch.header(i), loop.header(i)) == 0 &&
                                   (!hasSubgroup || strcmp(batch.subgroup(i), loop.subgroup(i)) == 0) &&
                                   (!hasKey || strcmp(batch.key(i), loop.key(i)) == 0) &&
                                   batch.length(i) == loop.length(i);
            const bool answered = parallel.answered(i) && batch.answered(i);

            shadow.compared++;
            if (parallel.noInfo(i)) shadow.noInfo++;
            if (!headerSame) shadow.headerMismatches++;
            if (!subgroupSame) shadow.subgroupMismatches++;
            if (!keySame) shadow.keyMismatches++;
            if (!lengthSame) shadow.lengthMismatches++;
            if (!batchSame) shadow.batchMismatches++;
            if (!answered) shadow.unanswered++;
            if (!headerSame || !subgroupSame || !keySame || !lengthSame || !batchSame || !answered) {
                shadow.mismatches++;
                if (shadow.firstMismatches.size() < 5) shadow.firstMismatches.push_back(i);
            }
        }
        begin = end;
    }
    return shadow;
}

#endif

}  // namespace simplaylist
