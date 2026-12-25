//
//  TagTexts.h
//  foo_simplaylist_mac
//
//  A track's date, genres and BPM as its tags have them (S48): which of a field's values count, and what Local's table
//  holds of them. fb2k/TagRead.h reads the values.
//

#pragma once

#include "TagValues.h"

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

struct TagTexts {
    std::string date;                  // the first value with a year, else the first
    std::string bpm;                   // the first value
    std::vector<std::string> genres;  // every value as stored; TagValues::genresOf has the genres in them
};

// From every value of each field.
inline TagTexts tagTextsFrom(std::vector<std::string> dates, std::vector<std::string> bpms, std::vector<std::string> genres) {
    TagTexts out;
    for (const std::string &date : dates) {
        if (TagValues::yearOf(date) == 0) continue;
        out.date = date;
        break;
    }
    if (out.date.empty() && !dates.empty()) out.date = std::move(dates.front());
    if (!bpms.empty()) out.bpm = std::move(bpms.front());
    out.genres = std::move(genres);
    return out;
}

// The same as Local's table holds them.
struct TagFacts {
    uint16_t year = 0, bpm = 0;          // 0: none
    std::vector<std::string> genreKeys;  // of each genre: equal keys are the same genre
};

template <class KeyOf>
TagFacts tagFactsOf(const TagTexts &texts, KeyOf &&keyOf) {
    TagFacts out;
    out.year = TagValues::yearOf(texts.date);
    out.bpm = TagValues::bpmOf(texts.bpm);
    for (const std::string &genre : TagValues::genresOf(texts.genres)) out.genreKeys.push_back(keyOf(genre));
    return out;
}

JL_COMPONENT_END
