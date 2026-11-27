//
//  FakeTrackSource.h
//  foo_simplaylist_mac
//
//  A list of tracks in memory, what detection reads it through, and how tests compare what comes
//  back.
//
//  No "Tests" suffix in the name, so run_tests.sh doesn't make a binary of it.
//

#pragma once

#import <Foundation/Foundation.h>

#include "../src/Core/DetectionCore.h"
#include "TestHarness.h"

#include <memory>
#include <string>
#include <vector>

namespace {

using namespace simplaylist;

struct Track {
    std::string header;
    std::string subgroup;
    double length = 0;
    std::string key;  // the group pattern's text (P9-5), read only by a source made with keys
};
using Tracks = std::vector<Track>;

// Holds a source to what its contract says: a read outside the range prepared last is counted,
// and a string is freed at the next call, so a pointer kept past that is an ASan failure.
class FakeSource final : public TrackSource {
public:
    // keys: the source answers key() with each track's key, as one with a group pattern does.
    // Otherwise key() is header(), as TrackSource's own is.
    explicit FakeSource(const Tracks &tracks, bool keys = false) : m_tracks(tracks), m_keys(keys) {}

    size_t count() const override { return m_tracks.size(); }
    void prepare(size_t begin, size_t end) override {
        prepares.push_back({begin, end});
        preparedTracks += end - begin;
        if (begin > end || end > m_tracks.size()) outside++;
        m_prepared = {begin, end};
    }
    const char *header(size_t i) override {
        headerCalls++;
        check(i);
        return handOut(m_tracks[i].header);
    }
    const char *subgroup(size_t i) override {
        subgroupCalls++;
        check(i);
        return handOut(m_tracks[i].subgroup);
    }
    double length(size_t i) override {
        lengthCalls++;
        check(i);
        return m_tracks[i].length;
    }
    const char *key(size_t i) override {
        if (!m_keys) return header(i);
        keyCalls++;
        check(i);
        return handOut(m_tracks[i].key);
    }

    std::vector<IndexRange> prepares;
    size_t preparedTracks = 0;
    size_t headerCalls = 0;
    size_t subgroupCalls = 0;
    size_t lengthCalls = 0;
    size_t keyCalls = 0;
    size_t outside = 0;

private:
    void check(size_t i) {
        if (i < m_prepared.begin || i >= m_prepared.end) outside++;
    }
    const char *handOut(const std::string &text) {
        m_handedOut = std::make_unique<std::string>(text);
        return m_handedOut->c_str();
    }

    const Tracks &m_tracks;
    const bool m_keys;
    IndexRange m_prepared;
    std::unique_ptr<std::string> m_handedOut;
};

GroupSpec specOf(bool subgroups, bool showFirst) {
    GroupSpec spec;
    spec.headerPattern = "%album%";
    spec.subgroupPattern = subgroups ? "%discnumber%" : "";
    spec.showFirstSubgroup = showFirst;
    return spec;
}

// The same with a group pattern, which a FakeSource made with keys answers from each track's key.
inline GroupSpec keyedSpecOf(bool subgroups, bool showFirst) {
    GroupSpec spec = specOf(subgroups, showFirst);
    spec.groupPattern = "['['%date%']' ][%album%]";
    return spec;
}

// Keys from what a track already has, so an edit that changes a track changes its key with it: A and
// B share one (the header changes where the key doesn't), and C's carries its subgroup (the key
// changes where the header doesn't).
inline Tracks withDerivedKeys(Tracks tracks) {
    for (Track &track : tracks) {
        track.key = track.header == "A" || track.header == "B" ? "AB" : track.header + "|" + track.subgroup;
    }
    return tracks;
}

inline void checkSameLayoutImpl(const GroupLayout &got, const GroupLayout &want, const char *what, const char *file,
                                int line) {
    g_checks++;
    const bool same = equalRaw(got, want) && [got.groupDurations isEqualToArray:want.groupDurations] &&
                      got.specKey == want.specKey;
    if (!same) {
        FAIL_AT(file, line, "%s: got %zu..%zu of %zu, %s %s %s %s %s, expected %zu..%zu of %zu, %s %s %s %s %s", what,
                got.detectedBegin, got.detectedEnd, got.itemCount, got.groupStarts.description.UTF8String,
                got.groupHeaders.description.UTF8String, got.groupDurations.description.UTF8String,
                got.subgroupStarts.description.UTF8String, got.subgroupHeaders.description.UTF8String,
                want.detectedBegin, want.detectedEnd, want.itemCount, want.groupStarts.description.UTF8String,
                want.groupHeaders.description.UTF8String, want.groupDurations.description.UTF8String,
                want.subgroupStarts.description.UTF8String, want.subgroupHeaders.description.UTF8String);
    }
}
#define checkSameLayout(got, want, what) checkSameLayoutImpl(got, want, what, __FILE__, __LINE__)

// Every group the same size, each one disc.
inline Tracks evenTracks(size_t count, size_t groupSize) {
    Tracks tracks(count);
    for (size_t i = 0; i < count; i++) {
        tracks[i].header = "Album " + std::to_string(i / groupSize);
        tracks[i].subgroup = "Disc 1";
        tracks[i].length = 200;
    }
    return tracks;
}

}  // namespace
