//
//  LocalTrackIndex.h
//  foo_plorg_mac
//
//  Finds the local file that is the same recording as a TIDAL track, among the
//  Media Library's tracks. The rules are those of the TIDAL component's
//  Core/TrackMatcher. Foundation only (no foobar2000 SDK), so
//  Scripts/run_tests.sh compiles it standalone.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

namespace plorg_link {

struct TrackFacts {
    std::string location;
    std::string artist;   // all of them in one string, e.g. "A; B" or "A feat. B"
    std::string title;
    std::string isrc;
    std::string tidalId;
    double seconds = 0;   // 0 = unknown
};

enum class TrackMatchKind { None, TidalId, Isrc, Search };

class LocalTrackIndex {
public:
    void add(const TrackFacts &track);
    size_t size() const { return tracks_.size(); }

    // The track with the same TIDAL id; else with the same ISRC; else with a
    // shared artist, the same title (or the same but for a trailing "(...)" of
    // facts.title) and a length within 2 s. The first of these that finds any
    // decides. Of several the closest in length wins; when that is unclear the
    // answer is None. location is set unless the answer is None.
    TrackMatchKind find(const TrackFacts &facts, std::string &location) const;

private:
    struct Track {
        std::string location;
        std::vector<std::string> artists;  // folded names
        double seconds;
    };
    typedef std::unordered_map<std::string, std::vector<uint32_t>> Lookup;

    bool closest(const std::vector<uint32_t> &candidates, double seconds, std::string &location) const;
    std::vector<uint32_t> sameRecording(const std::string &title, const std::vector<std::string> &artists,
                                        double seconds) const;

    std::vector<Track> tracks_;
    Lookup byTidalId_, byIsrc_;
    Lookup byTitle_;  // folded title + length, see titleKey()
};

} // namespace plorg_link
