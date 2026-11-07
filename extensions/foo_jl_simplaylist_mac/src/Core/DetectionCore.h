//
//  DetectionCore.h
//  foo_simplaylist_mac
//
//  Pure group detection: a list's groups read through a TrackSource, whole or around one track,
//  and the fingerprint a cached layout is checked against. No SDK and no host here. Nothing in the
//  product detects through this yet: S16 gives it a source on metadb_v2.
//

#pragma once

#import <Foundation/Foundation.h>

#include "GroupLayout.h"
#include "PlaylistHost.h"

#include <cstddef>
#include <cstdint>
#include <functional>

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
};

struct IndexRange {
    size_t begin = 0;
    size_t end = 0;
};

// Null means never cancelled.
using Cancelled = std::function<bool()>;

// What detection returns, for a list with items and a spec that groups, is a layout with durations
// and the spec key, but no fingerprint: that reads a TrackList, which a source isn't, so whoever
// holds the list adds it before caching. With no items or no grouping it's flatLayout, and the
// source isn't read.

// The whole list, a chunk at a time, on any thread. Null if cancelled, which is looked at before
// each chunk. The same result at any chunkSize: the header and the subgroup detector carry across
// chunks.
GroupLayoutPtr detectFull(TrackSource &source, const GroupSpec &spec, const Cancelled &cancelled,
                          size_t chunkSize = kDetectionChunk);

// The groups around one track, at a cost that doesn't depend on how deep it is or how long the
// list is. Nothing shows one yet (GroupLayout.h). A target past the end means the last track.
//
// Covers `before` tracks before the target, the target and `after` tracks after it, then out to
// whole groups, and that makes it equal a full scan over [detectedBegin, detectedEnd), since a
// group's start resets the subgroup detector.
//
// A walk out to a group's edge stops at kWindowWalkCap. A group longer than that is cut there: a
// start the full scan doesn't have, a duration for only what's covered and maybe a subgroup at the
// cut, until detectFull corrects it.
//
// Usually one prepare, of the range and 64 tracks to each side for the walks. A walk that runs out
// of those makes a second, out to the caps.
GroupLayoutPtr detectWindow(TrackSource &source, const GroupSpec &spec, size_t target, size_t before, size_t after);

// Re-detects a dirty range of a layout an edit has shifted. Only declared, so a call doesn't link:
// S15 brings it, with the applyDelta and the property test it needs.
GroupLayoutPtr detectSpan(TrackSource &source, const GroupSpec &spec, const GroupLayout &shifted, IndexRange dirty,
                          const Cancelled &cancelled);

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
uint64_t layoutFingerprint(NSArray<NSNumber *> *groupStarts, size_t itemCount, const TrackList &tracks);

}  // namespace simplaylist
