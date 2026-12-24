//
//  LocalGroups.h
//  foo_simplaylist_mac
//
//  Local's album and artist rows (unified-search design 5.5, U3-1 P2): grouped from a search's first kWindow hits, in
//  the hits' order. One script per hit formats the four fields a row needs, each empty when the track has none, split
//  by $char(31):
//  - an album's key is "%album artist%|%album%"; a track with no %album% joins no album;
//  - an artist's key is %artist%, not %album artist%, so a compilation's hit makes no "Various Artists" row; a track
//    with no %artist% joins no artist.
//  Groups go by hit count, most first, ties by first appearance. A group's row is read from its first hit. The count of
//  groups is exact only when the window held every hit; past it, it is unknown (the host then prints rows with "+",
//  SearchSession's unknownIsPartial).
//
//  Users: LocalSourceProvider.mm (on the search queue, the abort checked every kAbortStride hits) and the probe's
//  search_flow reference, with the same script. Tested by tests/LocalGroupsTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//
//  Header-only, no SDK and no Foundation.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace LocalGroups {

inline constexpr size_t kWindow = 2000;      // the first hits grouped (design 5.5)
inline constexpr size_t kAbortStride = 256;  // hits between abort checks

// One call per hit: album artist, album, artist and year, each in brackets so a missing field formats empty.
inline constexpr const char *kScript =
    "[%album artist%]$char(31)[%album%]$char(31)[%artist%]$char(31)[$year(%date%)]";

struct Fields {
    std::string albumArtist;
    std::string album;
    std::string artist;
    std::string year;
};

// kScript's output split at its separators; a field the text doesn't reach is empty.
inline Fields split(std::string_view formatted) {
    Fields out;
    std::string *const parts[] = {&out.albumArtist, &out.album, &out.artist, &out.year};
    size_t part = 0;
    size_t start = 0;
    while (part < 4) {
        const size_t end = formatted.find('\x1f', start);
        *parts[part++] = std::string(formatted.substr(start, end == std::string_view::npos ? std::string_view::npos
                                                                                            : end - start));
        if (end == std::string_view::npos) break;
        start = end + 1;
    }
    return out;
}

// "" for a track that joins no album.
inline std::string albumKey(const Fields &fields) {
    return fields.album.empty() ? std::string() : fields.albumArtist + "|" + fields.album;
}

// "" for a track that joins no artist.
inline const std::string &artistKey(const Fields &fields) { return fields.artist; }

struct Group {
    std::string key;
    size_t hits = 0;
    size_t first = 0;  // its first hit's place in the window
};

struct Result {
    std::vector<Group> groups;    // at most the limit, most hits first, ties by first appearance
    std::optional<size_t> total;  // every group's count; none when the window didn't hold every hit
};

// keys: the window's hits' keys, in hit order ("" joins no group); totalHits: the search's hit count, the window's or
// more; limit: the groups wanted.
inline Result group(const std::vector<std::string> &keys, size_t totalHits, size_t limit) {
    std::vector<Group> all;
    std::unordered_map<std::string_view, size_t> at;  // views into keys, which outlive the map
    for (size_t i = 0; i < keys.size(); i++) {
        if (keys[i].empty()) continue;
        const auto found = at.find(keys[i]);
        if (found != at.end()) {
            all[found->second].hits++;
            continue;
        }
        at.emplace(keys[i], all.size());
        Group group;
        group.key = keys[i];
        group.hits = 1;
        group.first = i;
        all.push_back(std::move(group));
    }
    Result out;
    if (keys.size() >= totalHits) out.total = all.size();
    std::stable_sort(all.begin(), all.end(), [](const Group &a, const Group &b) { return a.hits > b.hits; });
    if (all.size() > limit) all.resize(limit);
    out.groups = std::move(all);
    return out;
}

}  // namespace LocalGroups
JL_COMPONENT_END
