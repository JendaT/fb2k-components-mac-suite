//
//  DetectionCore.h
//  foo_simplaylist_mac
//
//  Pure group detection: a list's groups read through a TrackSource, whole, around one track or
//  over what an edit touched, and the fingerprint a cached layout is checked against. No SDK and
//  no host here. Integration/GroupDetectionService.h gives it a source on metadb_v2, and is what
//  the panel asks, through LayoutDetector below.
//

#pragma once

#include "GroupLayout.h"
#include "simplaylist/PlaylistHost.h"
#include "CoreNames.h"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <utility>
#include <vector>

namespace simplaylist {

// How much of a list a detection reads between looks at whether it's still wanted.
inline constexpr size_t kDetectionChunk = 2048;
// How far a window goes on past what it was asked for, to reach a group's start and end.
inline constexpr size_t kWindowWalkCap = 2048;

// One job's view of a list's tracks, used from one thread. Detection prepares a range and then
// reads inside it, so a source can fetch the range in one go. A read is only good inside the
// range prepared last, and what header and subgroup return only until the next call on the source.
class TrackSource {
public:
    virtual ~TrackSource() = default;
    virtual size_t count() const = 0;
    virtual void prepare(size_t begin, size_t end) = 0;  // may batch or parallelize internally
    virtual const char *header(size_t i) = 0;            // never null
    virtual const char *subgroup(size_t i) = 0;          // only asked if the spec has a subgroup pattern
    virtual double length(size_t i) = 0;                 // seconds; 0 or less adds nothing to a group
    // What a group boundary compares (P9-D10): the group pattern's text when the spec has one,
    // otherwise the header. Good until the next call, as header's is.
    virtual const char *key(size_t i) { return header(i); }
};

// Null means never cancelled.
using Cancelled = std::function<bool()>;

// What detection returns, for a list with items and a spec that groups, is a layout with durations
// and the spec key, but no fingerprint: that reads a TrackList, which a source isn't, so whoever
// holds the list adds it before caching. With no items or no grouping it's flatLayout, and the
// source isn't read.

// Every detection below starts a group where the source's key changes (TrackSource::key: the
// header, or the group pattern's text when the spec has one), and names it with its first track's
// header.

// The whole list, a chunk at a time, on any thread. Null if cancelled, which is looked at before
// each chunk. The same result at any chunkSize: the key and the subgroup detector carry across
// chunks.
GroupLayoutPtr detectFull(TrackSource &source, const GroupSpec &spec, const Cancelled &cancelled,
                          size_t chunkSize = kDetectionChunk);

// The groups around one track, at a cost that doesn't depend on how deep it is or how long the
// list is. deriveDisplayLayout shows one with estimated groups around it, until detectFull corrects
// it. A target past the end means the last track.
//
// Covers `before` tracks before the target, the target and `after` tracks after it, then out to
// whole groups, and that makes it equal a full scan over [detectedBegin, detectedEnd), since a
// group's start resets the subgroup detector.
//
// Usually one prepare, of the range and 64 tracks to each side for the walks. A walk that runs out of
// those goes on by itself, in steps that double (128, 256 and on), so a group costs about what its
// own length costs, at most twice that, in one more prepare per step. No track is read twice.
//
// A walk stops at kWindowWalkCap. A group longer than that is cut there: a start the full scan doesn't
// have, and maybe a subgroup at the cut, until detectFull corrects it. Its header has the right text
// and a duration of 0, which shows as no time, as the sum of what's read would be a shorter time than
// the group's. A group cut on both sides is the worst case: `before` + `after` + 4,097 reads.
GroupLayoutPtr detectWindow(TrackSource &source, const GroupSpec &spec, size_t target, size_t before, size_t after);

// Re-detects what an edit touched in a layout applyDelta has shifted (PlaylistDelta.h), and takes
// the rest from that layout. On any thread, like detectFull, with the same result as detectFull on
// the list as it now is, at a cost that goes by the size of the groups around dirty and not the
// length of the list: one dirty track in a 10,000-track group reads that group.
// Null if cancelled, which is looked at before each chunk.
//
// From the group holding the track before dirty.begin: that track hasn't changed, and it's there
// because the first dirty track may now belong to its group. Every start below dirty.begin is
// true, so the scan begins on one.
//
// Up to the first group start at or past dirty.end that's a start in both the shifted layout and
// this scan. The tracks from there on haven't changed and a group's start resets the subgroup
// detector, so the rest is the same, durations too. A start up there is always the old list's, so
// its track differs from the one before it unless that one is dirty, which makes this at most one
// group past dirty.end.
//
// An empty dirty still reads the group before it, which is how a removal at the list's end gets
// its last group's duration.
//
// A layout this can't build on is no error, only slower: this is then detectFull. That's one that
// isn't full, has no groups or no durations, or was made for another spec or another count.
GroupLayoutPtr detectSpan(TrackSource &source, const GroupSpec &spec, const GroupLayout &shifted, IndexRange dirty,
                          const Cancelled &cancelled, size_t chunkSize = kDetectionChunk);

// The most tracks detectSpan(shifted, dirty) prepares, worked out from shifted alone, so it can be asked
// before anything is read: from the group holding the track before dirty to the first start past dirty
// that's sure to be a stop, and that start's own track. That's the first one, unless the track before it
// is dirty, and then the next, with the first read twice. The list's length for a layout detectSpan
// can't build on, as it then reads everything.
size_t spanReadBound(const GroupLayout &shifted, IndexRange dirty);

// Whether a layout still belongs to a list, without reading a single tag: 64-bit FNV-1a over the
// item count, then the location of each sampled group's first track. Written out rather than
// std::hash so it's the same on every run. It's stored, so a change here is a format change.
//
// Every group when there are at most 4,096, otherwise every ceil(G/4096)th and the last, so the
// cost has a ceiling and the stride depends only on G.
//
// It catches inserts, removals and most reorders that happened while the playlist wasn't
// watched. It can miss a change between two samples above 4,096 groups, and it can't see a tag
// edit. Those show until validation lands, which corrects them.
uint64_t layoutFingerprint(const SharedList<int64_t> &groupStarts, size_t itemCount, const TrackList &tracks);

// Which job a panel still wants. A job takes a token when it's asked for, which cancels the one
// before it. Its Cancelled holds the count itself, so it can outlive whoever made it, and it also
// says yes once the host is going down, which closing answers, on any thread.
class DetectionTokens {
public:
    explicit DetectionTokens(Cancelled closing) : m_closing(std::move(closing)) {}

    // Main thread.
    uint64_t begin() { return ++(*m_latest); }
    void cancelAll() { ++(*m_latest); }

    // Any thread.
    Cancelled cancelledFor(uint64_t token) const {
        return [latest = m_latest, token, closing = m_closing] { return latest->load() != token || (closing && closing()); };
    }

private:
    Cancelled m_closing;
    std::shared_ptr<std::atomic<uint64_t>> m_latest = std::make_shared<std::atomic<uint64_t>>(0);
};

// What the panel asks of detection. Main thread, and every list has to come from the same host as
// the detector.
class LayoutDetector {
public:
    // Which of the panel's paths a job belongs to, which names its worker and its timers.
    enum class Path {
        Continuation,  // the whole list, to correct a window that's up
        Validation,    // the whole list, to check a layout that's up
        Span,          // what an edit touched, in a layout applyDelta shifted (S20)
    };

    struct Job {
        Path path = Path::Continuation;
        GroupSpec spec;
        TrackListPtr tracks;
        // With both, only the groups around dirty in base (detectSpan). Otherwise the whole list.
        GroupLayoutPtr base;
        std::optional<IndexRange> dirty;
    };
    // On main, with a full layout: durations, spec key and fingerprint. A job cancelled before it
    // gets here doesn't call this at all, and GroupDetectionService hands the panels what the host's
    // callbacks have noted first, which can cancel it.
    using Done = std::function<void(GroupLayoutPtr result)>;
    // On main, after what the host's callbacks have noted has gone to the panels: where the changed
    // tracks are in the list that was asked about, sorted and apart, empty if nowhere.
    using Found = std::function<void(std::vector<IndexRange> positions)>;
    // On main, for a job or a lookup whose worker threw, which its guard has logged: there's no answer, and
    // this says so, so what asked stops waiting for one. Not an empty answer: nothing was found or read. After
    // what the callbacks have noted has gone to the panels, as an answer is, and never for a job cancelled by
    // then, nor once the host is going down.
    using Failed = std::function<void()>;

    virtual ~LayoutDetector() = default;

    // These read on the thread that asks, with no fan-out over the host's threads.
    virtual GroupLayoutPtr detectWindowNow(const TrackListPtr &tracks, const GroupSpec &spec, size_t target,
                                           size_t before, size_t after) = 0;
    virtual GroupLayoutPtr detectSpanNow(const Job &job) = 0;

    // Off main, one at a time. A new job cancels the one before it. One still wanted ends in done or failed.
    virtual void detectAsync(Job job, Done done, Failed failed) = 0;
    virtual void cancelAll() = 0;

    // Where the metadb's changed tracks are in a list, off main and on a queue of its own, so it neither
    // waits for a job nor cancels one: a note about tracks this list hasn't got must cost a correction on
    // its way nothing. Each one asked is answered or failed, in the order asked, unless the host is going down.
    virtual void findTracksAsync(TrackListPtr tracks, ChangedTracksPtr changed, Found found, Failed failed) = 0;
};

}  // namespace simplaylist
