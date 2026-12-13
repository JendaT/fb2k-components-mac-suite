//
//  RowsStats.h
//  foo_simplaylist_mac
//
//  The playback statistics of a row in Rows, as the data source hands them over (-rowsTextForIndex:inPlaylist:): which string
//  is which, and how each is read. SDK-free and Foundation-free, so it is tested standalone (Tests/RowsStatsTests.cpp).
//
//  The statistics come from foo_ultimate_playcount when it is installed, else from foo_playcount: for each, the Ultimate
//  Playcount field (%upc_<name>%, or %2003_<name>% when its prefix is set to that) is tried first, then foo_playcount's own
//  (%rating%, %last_played%, %play_count%). Loved, skip count and the current time (%upc_now%) only Ultimate Playcount has.
//  Only the data is here: Three Lines draws the rating and the last played date, and nothing draws the rest.
//

#pragma once

#include <algorithm>
#include <cctype>
#include <cstddef>
#include <string>
#include <string_view>
#include <vector>

#include "RowsRating.h"

namespace simplaylist {

// The strings -rowsTextForIndex:inPlaylist: answers, in order. Always kRowsTextCount, empty where the track has none.
enum RowsTextIndex : int {
    kRowsTextTitle = 0,
    kRowsTextArtist,
    kRowsTextLength,
    kRowsTextAlbum,
    kRowsTextRating,      // 1-5, empty if not rated
    kRowsTextLastPlayed,  // a date, without its time
    kRowsTextPlayCount,   // empty if the track has no statistics, "0" if never played
    kRowsTextSkipCount,
    kRowsTextLoved,       // "1" if loved, else empty
    kRowsTextNow,         // the current time as Ultimate Playcount formats it, when the row was last formatted
    kRowsTextCount
};

struct RowsStats {
    int rating = 0;             // 0 when not rated
    long playCount = 0;
    long skipCount = 0;
    bool loved = false;
    std::string lastPlayed;     // empty when never played
    std::string now;
};

// A count: the leading digits, 0 for none, and never more than a billion.
inline long parseCount(std::string_view text) {
    std::size_t i = 0;
    while (i < text.size() && std::isspace((unsigned char)text[i])) i++;
    long long value = 0;
    for (; i < text.size() && std::isdigit((unsigned char)text[i]); i++) {
        value = value * 10 + (text[i] - '0');
        if (value >= 1000000000LL) return 1000000000L;
    }
    return (long)value;
}

// Loved is "1"; anything else, or nothing, is not.
inline bool parseLoved(std::string_view text) {
    while (!text.empty() && std::isspace((unsigned char)text.front())) text.remove_prefix(1);
    while (!text.empty() && std::isspace((unsigned char)text.back())) text.remove_suffix(1);
    return text == "1";
}

// The statistics in one row's strings; a list shorter than kRowsTextCount, as an older data source gives, reads the
// missing ones as none.
inline RowsStats parseRowsStats(const std::vector<std::string> &text) {
    const auto at = [&](int index) -> std::string_view {
        return index < (int)text.size() ? std::string_view(text[index]) : std::string_view();
    };
    RowsStats stats;
    stats.rating = parseRating(at(kRowsTextRating));
    stats.playCount = parseCount(at(kRowsTextPlayCount));
    stats.skipCount = parseCount(at(kRowsTextSkipCount));
    stats.loved = parseLoved(at(kRowsTextLoved));
    stats.lastPlayed = std::string(at(kRowsTextLastPlayed));
    stats.now = std::string(at(kRowsTextNow));
    return stats;
}

}  // namespace simplaylist
