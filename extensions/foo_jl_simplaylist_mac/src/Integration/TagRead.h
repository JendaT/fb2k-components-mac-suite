//
//  TagRead.h
//  foo_simplaylist_mac
//
//  A track's date, genres and BPM as its tags have them (S48), read without title formatting. The links in the list, the
//  track menu and Local's table all read through here, so a track clicked is among the ones its value finds.
//

#pragma once

#include "../fb2k_sdk.h"

#include <cstdint>
#include <string>
#include <vector>

namespace simplaylist {

struct TagTexts {
    std::string date;                  // the first value with a year, else the first
    std::string bpm;                   // the first value
    std::vector<std::string> genres;  // every value as stored; TagValues::genresOf has the genres in them
};

// From what foobar2000 has read of the track; each field from the file's own info, else the one a stream announced.
// Empty for a track it has no info of. Any thread.
TagTexts tagTextsOf(const metadb_handle_ptr &track);

// The same as Local's table holds them.
struct TagFacts {
    uint16_t year = 0, bpm = 0;          // 0: none
    std::vector<std::string> genreKeys;  // tagKey of each genre
};
TagFacts tagFactsOf(const TagTexts &texts);

}  // namespace simplaylist
