//
//  LayoutJobs.cpp
//  foo_simplaylist_mac
//

#include "LayoutJobs.h"

#include "OpenPathMarks.h"

#include <cassert>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

using Path = LayoutDetector::Path;

// What the task on its lane owns, in the shutdown gate from when it's queued. Counted as a job out for as long as it
// lives, which the background builder waits for.
struct Work {
    struct Counted {
        explicit Counted(const LayoutJobs::Host &h) : host(h) { host.activity.jobBegan(); }
        ~Counted() { host.activity.jobEnded(host.now()); }
        Counted(const Counted &) = delete;
        Counted &operator=(const Counted &) = delete;
        const LayoutJobs::Host &host;
    };
    const std::shared_ptr<const LayoutJobs::Host> host;
    Counted counted;
    const std::unique_ptr<LayoutJobs::Read> read;

    Work(std::shared_ptr<const LayoutJobs::Host> h, LayoutDetector::Job &&job)
        : host(std::move(h)), counted(*host), read(host->prepare(std::move(job))) {}
};

// What a lookup's task owns, in the shutdown gate from when it's queued: releasing either list is a run of host calls.
struct FindWork {
    TrackListPtr tracks;
    ChangedTracksPtr changed;
};

const char *workerName(Path path) {
    switch (path) {
        case Path::Continuation: return "Group detection continuation";
        case Path::Validation: return "Group validation";
        case Path::Span: return "Group detection span";
    }
    return "Group detection continuation";
}

const char *hopName(Path path) {
    switch (path) {
        case Path::Continuation: return "Group detection merge";
        case Path::Validation: return "Group validation apply";
        case Path::Span: return "Group detection span apply";
    }
    return "Group detection merge";
}

// A worker's timers by the path it's on. The end of the hop is in each path's completion. A span's read is span_bg from
// queued to built, as val_bg is a validation's.
void markQueued(Path path) {
    switch (path) {
        case Path::Continuation: SPL_BEGIN(cont_wait); break;
        case Path::Validation: SPL_BEGIN(val_bg); break;
        case Path::Span: SPL_BEGIN(span_bg); break;
    }
}

void markStarted(Path path) {
    if (path == Path::Continuation) SPL_END(cont_wait);
}

void markBuildBegin(Path path) {
    switch (path) {
        case Path::Continuation: SPL_BEGIN(cont_build); break;
        case Path::Validation: SPL_BEGIN(val_build); break;
        case Path::Span: break;
    }
}

void markBuildEnd(Path path) {
    switch (path) {
        case Path::Continuation: SPL_END(cont_build); break;
        case Path::Validation:
            SPL_END(val_build);
            SPL_END(val_bg);
            break;
        case Path::Span: SPL_END(span_bg); break;
    }
}

void markHopBegin(Path path) {
    switch (path) {
        case Path::Continuation: SPL_BEGIN(cont_hop); break;
        case Path::Validation: SPL_BEGIN(val_main); break;
        case Path::Span: SPL_BEGIN(span_hop); break;
    }
}

void hop(const std::shared_ptr<const LayoutJobs::Host> &host, const char *what, std::function<void()> body) {
    host->executor.postMain([host, what, body = std::move(body)] { host->guarded(what, body); });
}

}  // namespace

LayoutJobs::LayoutJobs(Host host)
    : m_host(std::make_shared<const Host>(std::move(host))),
      m_tokens([shared = m_host] { return shared->gate.isShuttingDown(); }),
      m_lane(m_host->executor.makeLane("foo_simplaylist.detection", Priority::UserInitiated)),
      m_findLane(m_host->executor.makeLane("foo_simplaylist.changed_tracks", Priority::UserInitiated)) {}

void LayoutJobs::detectAsync(LayoutDetector::Job job, LayoutDetector::Done done, LayoutDetector::Failed failed) {
    assert(m_host->executor.onMain());
    const Path path = job.path;
    const Cancelled cancelled = m_tokens.cancelledFor(m_tokens.begin());

    SPL_BEGIN(job_compile);
    auto work = std::make_shared<GateHeld<Work, QuitGate>>(m_host->gate, m_host, std::move(job));
    SPL_END(job_compile);

    markQueued(path);
    m_lane->post([host = m_host, path, cancelled, work = std::move(work), done = std::move(done), failed = std::move(failed)] {
        const bool finished = host->guarded(workerName(path), [&] {
            markStarted(path);
            if (!*work || cancelled()) return;
            if (host->beforeRead) {
                host->beforeRead(cancelled);
                if (cancelled()) return;
            }

            markBuildBegin(path);
            GroupLayoutPtr result = work->value().read->run(cancelled);
            if (!result) return;
            markBuildEnd(path);
            if (cancelled()) return;

            // Captures no part of the job: its place in the gate would then wait for main.
            markHopBegin(path);
            hop(host, hopName(path), [flush = host->flushPending, path, cancelled, done, result = std::move(result)] {
                if (cancelled()) return;
                // From the hop's start on main, where markHopBegin's spans hold the wait for main too (P9S-F).
                SPL_BEGIN(job_land);
                // The flush-first rule, for an answer: it's about the tracks as they were when the job
                // began, and an edit noted since has its flush queued behind this. A flush that refreshes
                // this panel cancels the job, and its new one answers instead, so a list from before
                // the edit never goes up over it. One that changes nothing here leaves the answer to land.
                flush();
                if (!cancelled()) done(result);
                SPL_END(job_land, path == Path::Continuation ? 1 : (path == Path::Validation ? 2 : 3));
                (void)path;
            });
        });
        // It threw, and the guard has logged it: no answer is coming. A job still wanted says so on main, flush first as
        // an answer does, so an edit noted since starts its own job and this one's failure is dropped with the cancel.
        // Captures nothing of the job, as the answer's hop doesn't.
        if (finished || cancelled()) return;
        hop(host, hopName(path), [flush = host->flushPending, cancelled, failed] {
            if (cancelled()) return;
            flush();
            if (!cancelled()) failed();
        });
    });
}

void LayoutJobs::findTracksAsync(TrackListPtr tracks, ChangedTracksPtr changed, LayoutDetector::Found found,
                                 LayoutDetector::Failed failed) {
    assert(m_host->executor.onMain());
    auto work = std::make_shared<GateHeld<FindWork, QuitGate>>(m_host->gate, FindWork{std::move(tracks), std::move(changed)});
    m_findLane->post([host = m_host, work = std::move(work), found = std::move(found), failed = std::move(failed)] {
        const bool finished = host->guarded("Changed tracks", [&] {
            if (!*work || host->gate.isShuttingDown()) return;
            const FindWork &asked = work->value();
            SPL_BEGIN(find_bg);
            auto positions = std::make_shared<const std::vector<IndexRange>>(asked.changed->positionsIn(*asked.tracks));
            [[maybe_unused]] size_t foundTracks = 0;
            for (const IndexRange &range : *positions) foundTracks += range.end - range.begin;
            SPL_END(find_bg, (int32_t)foundTracks, (int32_t)asked.changed->count(), (int32_t)asked.tracks->count());

            // Captures no part of the work, as a job's hop doesn't. An answer is about the list as it was asked
            // for, so what the callbacks have noted since goes to the panels first.
            hop(host, "Changed tracks found", [host, positions, found] {
                if (host->gate.isShuttingDown()) return;
                SPL_BEGIN(find_hop);
                host->flushPending();
                found(*positions);
                SPL_END(find_hop);
            });
        });
        // It threw, and the guard has logged it: the lookup has no answer, and says so on main in its place, flush first.
        if (finished || host->gate.isShuttingDown()) return;
        hop(host, "Changed tracks failed", [host, failed] {
            if (host->gate.isShuttingDown()) return;
            host->flushPending();
            failed();
        });
    });
}

JL_COMPONENT_END
