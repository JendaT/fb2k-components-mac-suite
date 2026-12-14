//
//  RowsRating.h
//  foo_simplaylist_mac
//
//  The rating in Rows' Three Lines layout: the stars a track's rating draws, which star a click hit and what rating it
//  sets, and which command of the host's Rating menu stands for a rating. SDK-free and Foundation-free, so it is tested
//  standalone (Tests/RowsRatingTests.cpp); the view draws and hit-tests with it, and SimPlaylistContextMenu.mm finds the
//  command with it.
//
//  The rating itself is read from foo_ultimate_playcount when it is installed (%upc_rating%, or %2003_rating% with its
//  Playcount 2003 prefix), else from foo_playcount (%rating%): 1 to 5, or none. A value above 5 is read as a 0-100 scale.
//
//  It is written only through the Rating commands of those two components' own context menus, "Playback Statistics >
//  Rating" and "Ultimate Playcount > Rating", for each that is enabled: neither has an API for it, and a file's tags are
//  never written to from here. ratingTargets picks the menus, ratingMenuItem the command in each. Loved, which only
//  Ultimate Playcount has, is its Love and Unlove commands (lovedMenuItem).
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

// The one whole number in a name, or -1 when it has none or several.
inline int singleNumber(const std::string &text) {
    int found = -1, count = 0;
    for (std::size_t i = 0; i < text.size();) {
        if (!std::isdigit((unsigned char)text[i])) { i++; continue; }
        long long value = 0;
        for (; i < text.size() && std::isdigit((unsigned char)text[i]); i++) value = std::min<long long>(value * 10 + (text[i] - '0'), 100000);
        found = (int)value;
        count++;
    }
    return count == 1 ? found : -1;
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
        if (rating_detail::singleNumber(name) == rating) return i;  // "Set 4", "Rate 4 stars", "Rating: 4"
    }
    return std::nullopt;
}

// Which command of Ultimate Playcount's menu loves or unloves the tracks: named Love or Unlove. Its variants that act
// elsewhere ("Love (this computer only)", Last.fm's and ListenBrainz's) are other names, and not matched.
inline std::optional<std::size_t> lovedMenuItem(const std::vector<std::string> &names, bool loved) {
    using namespace rating_detail;
    for (std::size_t i = 0; i < names.size(); i++) {
        if (trimmed(lowered(names[i])) == (loved ? "love" : "unlove")) return i;
    }
    return std::nullopt;
}

// Whether a submenu is a Rating menu: named Rating, as both components name theirs, or beginning so ("Rating (1-5)").
inline bool isRatingMenuName(std::string_view name) {
    const std::string text = rating_detail::trimmed(rating_detail::lowered(name));
    return text == "rating" || (text.rfind("rating ", 0) == 0);
}

// Whose group a menu is, by the name of the submenu the commands sit under: foo_playcount's "Playback Statistics", and
// foo_ultimate_playcount's "Ultimate Playcount". Any name with both words of the second, or "playback statistics" in it,
// counts: the components word them a little differently from one version to the next. Another component's, "Playcount 2003"
// among them, is none.
enum class RatingProvider { None, Playcount, UltimatePlaycount };

inline RatingProvider ratingProviderOfGroup(std::string_view group) {
    const std::string name = rating_detail::trimmed(rating_detail::lowered(group));
    if (name.find("ultimate") != std::string::npos && name.find("playcount") != std::string::npos) {
        return RatingProvider::UltimatePlaycount;
    }
    if (name.find("playback statistics") != std::string::npos || name == "playback stats" || name == "foo_playcount") {
        return RatingProvider::Playcount;
    }
    return RatingProvider::None;
}

// Whether a List column shows the rating, and so draws its stars and takes a click on them: its pattern reads the rating
// field of either component (%rating%, %upc_rating% or %2003_rating%), or it is named Rating, as the playback statistics
// components name theirs. A column that only mentions a rating in text it builds still reads the field, so is one.
inline bool isRatingColumn(std::string_view name, std::string_view pattern) {
    using namespace rating_detail;
    const std::string text = lowered(pattern);
    for (const char *field : {"%rating%", "%upc_rating%", "%2003_rating%"}) {
        if (text.find(field) != std::string::npos) return true;
    }
    const std::string title = trimmed(lowered(name));
    return title == "rating" || title == "ratings";
}

// Where a row of stars total wide starts in a cell, for a column's alignment: 0 left, 1 center, 2 right. Never left of the
// cell, so a cell narrower than the stars shows their first ones.
inline double starsLeft(double cellLeft, double cellWidth, double total, int alignment) {
    double left = cellLeft;
    if (alignment == 1) left = cellLeft + (cellWidth - total) / 2;
    if (alignment == 2) left = cellLeft + cellWidth - total;
    return std::max(left, cellLeft);
}

// Which of the Rating menus found to set the rating in: given each one's group name (empty when it sits at the top), the
// first of each known component's, in the order found. A Rating menu whose group isn't one of the two, another
// component's or one a person moved out of its group, is left alone: it can't be told whose it is.
inline std::vector<std::size_t> ratingTargets(const std::vector<std::string> &groups) {
    std::vector<std::size_t> targets;
    bool seen[3] = {false, false, false};
    for (std::size_t i = 0; i < groups.size(); i++) {
        const RatingProvider provider = ratingProviderOfGroup(groups[i]);
        if (provider == RatingProvider::None || seen[(int)provider]) continue;
        seen[(int)provider] = true;
        targets.push_back(i);
    }
    return targets;
}

}  // namespace simplaylist
