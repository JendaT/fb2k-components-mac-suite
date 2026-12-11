//
//  RowsRating.h
//  foo_simplaylist_mac
//
//  The rating in Rows' Three Lines layout: the stars a track's rating draws, which star a click hit and what rating it
//  sets, and which command of the host's Rating menu stands for a rating. SDK-free and Foundation-free, so it is tested
//  standalone (Tests/RowsRatingTests.cpp); the view draws and hit-tests with it, and SimPlaylistContextMenu.mm finds the
//  command with it.
//
//  The rating itself is %rating% (playback statistics): 1 to 5, or none. A value above 5 is read as a 0-100 scale.
//

#pragma once

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace simplaylist {

inline constexpr int kMaxRating = 5;

// The rating a %rating% text says: 0 for none or for text that isn't a number, 1-5 as it stands, and a larger number
// (a 0-100 rating) as one star to each 20, rounded.
inline int parseRating(std::string_view text) {
    std::size_t i = 0;
    while (i < text.size() && std::isspace((unsigned char)text[i])) i++;
    long long value = 0;
    bool any = false;
    for (; i < text.size() && std::isdigit((unsigned char)text[i]); i++) {
        any = true;
        value = value * 10 + (text[i] - '0');
        if (value > 100000) break;
    }
    if (!any || value <= 0) return 0;
    if (value <= kMaxRating) return (int)value;
    return (int)std::clamp<long long>(std::llround((double)value / 20.0), 1, kMaxRating);
}

// The rating a click on a star sets: that star's number, or none (0) when it is the rating the track has, so a second click
// on the same star clears it. clickedStar is 1-5.
inline int ratingAfterClick(int current, int clickedStar) {
    if (clickedStar < 1 || clickedStar > kMaxRating) return current;
    return clickedStar == current ? 0 : clickedStar;
}

// The star, 1-5, that a click at x hits when the five stars are drawn from left, each a cell cellWidth wide; 0 for a
// click outside them.
inline int starAtX(double x, double left, double cellWidth) {
    if (!(cellWidth > 0) || x < left) return 0;
    const int star = (int)std::floor((x - left) / cellWidth) + 1;
    return star >= 1 && star <= kMaxRating ? star : 0;
}

// The five stars as text: rating filled ones, the rest hollow.
inline std::string starsText(int rating) {
    rating = std::clamp(rating, 0, kMaxRating);
    std::string text;
    for (int i = 0; i < kMaxRating; i++) text += i < rating ? "\xE2\x98\x85" : "\xE2\x98\x86";  // U+2605, U+2606
    return text;
}

namespace rating_detail {

inline std::string lowered(std::string_view name) {
    std::string out;
    for (char c : name) {
        if (c == '&') continue;  // a mnemonic
        out += (char)std::tolower((unsigned char)c);
    }
    return out;
}

inline std::string trimmed(const std::string &text) {
    std::size_t begin = 0, end = text.size();
    while (begin < end && (std::isspace((unsigned char)text[begin]) || text[begin] == '<' || text[begin] == '(' || text[begin] == '['))
        begin++;
    while (end > begin && (std::isspace((unsigned char)text[end - 1]) || text[end - 1] == '>' || text[end - 1] == ')' || text[end - 1] == ']'))
        end--;
    return text.substr(begin, end - begin);
}

inline std::size_t occurrences(const std::string &text, std::string_view glyph) {
    std::size_t count = 0;
    for (std::size_t at = text.find(glyph); at != std::string::npos; at = text.find(glyph, at + glyph.size())) count++;
    return count;
}

}  // namespace rating_detail

// Which of a Rating menu's commands sets this rating, by their names, or none. A command is named by its number ("4",
// "4 stars"), by its stars ("★★★★", with or without hollow ones after), and for no rating by "<not set>", "none", "clear",
// "remove", "unrated" or "0". The first match.
inline std::optional<std::size_t> ratingMenuItem(const std::vector<std::string> &names, int rating) {
    using namespace rating_detail;
    if (rating < 0 || rating > kMaxRating) return std::nullopt;
    const std::string number = std::to_string(rating);
    for (std::size_t i = 0; i < names.size(); i++) {
        const std::string name = trimmed(lowered(names[i]));
        if (name.empty()) continue;
        const std::size_t solid = occurrences(name, "\xE2\x98\x85") + occurrences(name, "\xE2\xAD\x90") + (int)std::count(name.begin(), name.end(), '*');
        const std::size_t hollow = occurrences(name, "\xE2\x98\x86");
        if (rating == 0) {
            if (name == "0" || name.find("not set") != std::string::npos || name.find("no rating") != std::string::npos ||
                name.find("unrated") != std::string::npos || name.find("none") != std::string::npos ||
                name.find("clear") != std::string::npos || name.find("remove") != std::string::npos ||
                (solid == 0 && hollow == kMaxRating)) {
                return i;
            }
            continue;
        }
        if (name == number) return i;
        if (name.rfind(number, 0) == 0 && name.size() > number.size() && name[number.size()] == ' ' &&
            name.find("star") != std::string::npos) {
            return i;
        }
        if (solid == (std::size_t)rating && (hollow == 0 || solid + hollow == kMaxRating)) return i;
    }
    return std::nullopt;
}

}  // namespace simplaylist
