//
//  ColumnRoles.h
//  foo_simplaylist_mac
//
//  Which of List's columns are drawn in the track text's font (Appearance's Track text size) and which in the details' (its
//  Details size). SDK-free and Foundation-free, so it is tested standalone (Tests/ColumnRolesTests.cpp).
//
//  The track text is the title, not "the first column": the default columns start with a narrow Playing column, whose pattern
//  is empty and which holds only the play mark, then "#", then the Title. So the column whose pattern reads %title%, the first
//  there is, is the track text's; with none, the first column that has a pattern. The Playing column, an empty first column,
//  takes the track text's size too, as the play mark in it is the track text's. Every other column is the details'.
//

#pragma once

#include <algorithm>
#include <cctype>
#include <cstddef>
#include <string>
#include <string_view>
#include <vector>

namespace simplaylist {

inline bool patternReadsTitle(std::string_view pattern) {
    std::string lowered;
    for (char c : pattern) lowered += (char)std::tolower((unsigned char)c);
    return lowered.find("%title%") != std::string::npos;
}

// The columns drawn in the track text's font, ascending, from each column's pattern in order. None when there are no columns.
inline std::vector<std::size_t> trackFontColumns(const std::vector<std::string> &patterns) {
    std::vector<std::size_t> columns;
    if (patterns.empty()) return columns;
    std::size_t title = patterns.size();
    for (std::size_t i = 0; i < patterns.size() && title == patterns.size(); i++) {
        if (patternReadsTitle(patterns[i])) title = i;
    }
    for (std::size_t i = 0; i < patterns.size() && title == patterns.size(); i++) {
        if (!patterns[i].empty()) title = i;
    }
    if (title == patterns.size()) title = 0;  // no column has a pattern: the first
    if (patterns[0].empty()) columns.push_back(0);  // the Playing column
    if (title != 0 || !patterns[0].empty()) columns.push_back(title);
    std::sort(columns.begin(), columns.end());
    columns.erase(std::unique(columns.begin(), columns.end()), columns.end());
    return columns;
}

}  // namespace simplaylist
