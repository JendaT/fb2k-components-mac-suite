//
//  LayoutDetection.cpp
//  foo_simplaylist_mac
//
//  See LayoutDetection.h.
//

#include "LayoutDetection.h"

#include "SDKGuard.h"
#include "SdkPlaylists.h"
#include "TitleFormatHelper.h"
#include "simplaylist/OpenPathMarks.h"

#include <algorithm>
#include <atomic>
#include <cstring>
#include <string>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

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
    metadb_v2::ptr metadb;             // empty on a host without it, which reads in a loop

    explicit CompiledSpec(const GroupSpec &spec) {
        header = TitleFormatHelper::compileWithFallback(spec.headerPattern.c_str(), nullptr);
        if (!spec.subgroupPattern.empty()) {
            subgroup = TitleFormatHelper::compileWithFallback(spec.subgroupPattern.c_str(), nullptr);
        }
        if (spec.hasGroupPattern()) {
            group = TitleFormatHelper::compileWithFallback(spec.groupPattern.c_str(), nullptr);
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
            m_keys[slot] = buffer.c_str();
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
                m_keys[slot] = buffer.c_str();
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

class JobRead final : public LayoutJobs::Read {
public:
    explicit JobRead(LayoutDetector::Job &&asked) : m_job(std::move(asked)), m_compiled(m_job.spec) {}
    GroupLayoutPtr run(const Cancelled &cancelled) override {
        return detectJob(m_job, m_compiled, Reads::Parallel, cancelled, false);
    }

private:
    const LayoutDetector::Job m_job;
    const CompiledSpec m_compiled;
};

LayoutJobs::Host jobsHost(LayoutDetection::Host host) {
    return {host.executor, host.gate, host.activity, std::move(host.now),
            [](LayoutDetector::Job job) -> std::unique_ptr<LayoutJobs::Read> { return std::make_unique<JobRead>(std::move(job)); },
            [](const char *what, const std::function<void()> &body) { return runGuarded(what, body); },
            std::move(host.flushPending), std::move(host.beforeRead)};
}

}  // namespace

LayoutDetection::LayoutDetection(Host host) : m_jobs(jobsHost(std::move(host))) {}

GroupLayoutPtr LayoutDetection::detectWindowNow(const TrackListPtr &tracks, const GroupSpec &spec, size_t target,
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

GroupLayoutPtr LayoutDetection::detectSpanNow(const Job &job) {
    SPL_BEGIN(span_compile);
    const CompiledSpec compiled(job.spec);
    SPL_END(span_compile);
    return detectJob(job, compiled, Reads::Batch, nullptr, true);
}

void LayoutDetection::detectAsync(Job job, Done done, Failed failed) {
    m_jobs.detectAsync(std::move(job), std::move(done), std::move(failed));
}

void LayoutDetection::cancelAll() { m_jobs.cancelAll(); }

void LayoutDetection::findTracksAsync(TrackListPtr tracks, ChangedTracksPtr changed, Found found, Failed failed) {
    m_jobs.findTracksAsync(std::move(tracks), std::move(changed), std::move(found), std::move(failed));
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

JL_COMPONENT_END
