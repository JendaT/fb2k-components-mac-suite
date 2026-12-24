//
//  LocalTrackIndex.mm
//  foo_plorg_mac
//
//  Local file for a TIDAL track. See LocalTrackIndex.h.
//

#include "LocalTrackIndex.h"

#import <Foundation/Foundation.h>

#include <algorithm>
#include <cmath>
#include <cstring>

namespace plorg_link {

namespace {

// How far two lengths of the same recording may be apart, seconds.
const double kLengthTolerance = 2.0;

// TIDAL gives whole seconds, so a smaller difference than this says nothing
// about which of two files is the closer one.
const double kClearlyCloser = 0.5;

bool isASCII(const std::string &s) {
    for (unsigned char c : s) {
        if (c >= 0x80) return false;
    }
    return true;
}

bool isSpace(char c) {
    return c == ' ' || (c >= '\t' && c <= '\r');
}

// White space collapsed, none at the ends.
std::string collapsed(const std::string &s) {
    std::string out;
    out.reserve(s.size());
    for (char c : s) {
        if (!isSpace(c)) out += c;
        else if (!out.empty() && out.back() != ' ') out += ' ';
    }
    if (!out.empty() && out.back() == ' ') out.pop_back();
    return out;
}

std::string foldedASCII(const std::string &s) {
    std::string out = s;
    for (char &c : out) {
        if (c >= 'A' && c <= 'Z') c = (char)(c + ('a' - 'A'));
        else if (c == '[') c = '(';
        else if (c == ']') c = ')';
    }
    return out;
}

// Case, diacritics and width folded, typographic quotes and square brackets
// unified, white space collapsed.
std::string folded(const std::string &s) {
    if (isASCII(s)) return collapsed(foldedASCII(s));
    @autoreleasepool {
        NSString *string = [[NSString alloc] initWithBytes:s.data() length:s.size()
                                                  encoding:NSUTF8StringEncoding];
        if (!string) return collapsed(foldedASCII(s));  // not UTF-8
        string = [string stringByFoldingWithOptions:NSCaseInsensitiveSearch |
                                                    NSDiacriticInsensitiveSearch |
                                                    NSWidthInsensitiveSearch
                                             locale:nil];
        static NSDictionary<NSString *, NSString *> *const kQuotes = @{
            @"\u2018": @"'", @"\u2019": @"'", @"\u201C": @"\"", @"\u201D": @"\"",
        };
        for (NSString *quote in kQuotes) {
            string = [string stringByReplacingOccurrencesOfString:quote withString:kQuotes[quote]];
        }
        NSArray<NSString *> *words =
            [string componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        const char *utf8 = [words componentsJoinedByString:@" "].UTF8String;
        return utf8 ? collapsed(foldedASCII(utf8)) : collapsed(foldedASCII(s));
    }
}

bool isWordByte(char c) {
    return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || (unsigned char)c >= 0x80;
}

// Length of the separator between two artists at s[i], 0 when there is none.
size_t separatorLength(const std::string &s, size_t i) {
    if (strchr(";,/&", s[i])) return 1;
    if (i > 0 && isWordByte(s[i - 1])) return 0;
    static const char *const kWords[] = {"feat", "featuring", "ft", "vs", "x"};
    for (const char *word : kWords) {
        size_t length = strlen(word);
        if (s.compare(i, length, word) != 0) continue;
        size_t end = i + length;
        if (end < s.size() && isWordByte(s[end])) continue;
        bool takesDot = length == 2 || length == 4;  // feat., ft., vs.
        if (takesDot && end < s.size() && s[end] == '.') length++;
        return length;
    }
    return 0;
}

// Every name in an artist tag, whole and split at the usual separators, so
// "Alder & Birch" still matches a duo of that name and "A feat. B" either one.
std::vector<std::string> artistNames(const std::string &artist) {
    std::vector<std::string> names;
    auto add = [&](const std::string &name) {
        if (!name.empty() && std::find(names.begin(), names.end(), name) == names.end()) {
            names.push_back(name);
        }
    };
    const std::string whole = folded(artist);
    add(whole);
    size_t start = 0, i = 0;
    while (i < whole.size()) {
        size_t length = separatorLength(whole, i);
        if (length == 0) {
            i++;
            continue;
        }
        add(collapsed(whole.substr(start, i - start)));
        i += length;
        start = i;
    }
    add(collapsed(whole.substr(start)));
    return names;
}

bool shareAName(const std::vector<std::string> &a, const std::vector<std::string> &b) {
    for (const std::string &name : a) {
        if (std::find(b.begin(), b.end(), name) != b.end()) return true;
    }
    return false;
}

// A folded title without its trailing "(...)", "" when it has none or is
// nothing else.
std::string withoutTrailingGroup(const std::string &title) {
    if (title.empty() || title.back() != ')') return "";
    size_t open = title.rfind('(');
    if (open == std::string::npos || title.find(')', open) != title.size() - 1) return "";
    return collapsed(title.substr(0, open));
}

// The 12 characters of an ISRC ("us-ab1-23-45678" -> "USAB12345678"), "" when
// it is not a well-formed one.
std::string normalizedISRC(const std::string &isrc) {
    std::string out;
    for (char c : isrc) {
        if (c >= 'a' && c <= 'z') c = (char)(c - ('a' - 'A'));
        if ((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) out += c;
    }
    if (out.size() != 12) return "";
    for (size_t i = 0; i < out.size(); i++) {
        bool digit = out[i] >= '0' && out[i] <= '9';
        if (i < 2 && digit) return "";   // country
        if (i >= 5 && !digit) return ""; // year, designation
    }
    return out;
}

long lengthSlot(double seconds) {
    return (long)std::floor(seconds / kLengthTolerance);
}

// A length within the tolerance is in the same slot or the one beside it.
std::string titleKey(const std::string &foldedTitle, long slot) {
    return foldedTitle + '\n' + std::to_string(slot);
}

} // namespace

void LocalTrackIndex::add(const TrackFacts &track) {
    const uint32_t number = (uint32_t)tracks_.size();
    tracks_.push_back({track.location, artistNames(track.artist), track.seconds});

    const std::string tidalId = collapsed(track.tidalId);
    if (!tidalId.empty()) byTidalId_[tidalId].push_back(number);
    const std::string isrc = normalizedISRC(track.isrc);
    if (!isrc.empty()) byIsrc_[isrc].push_back(number);
    const std::string title = folded(track.title);
    if (!title.empty() && track.seconds > 0) {
        byTitle_[titleKey(title, lengthSlot(track.seconds))].push_back(number);
    }
}

// The candidate closest in length; false when there is none or it is unclear.
bool LocalTrackIndex::closest(const std::vector<uint32_t> &candidates, double seconds,
                              std::string &location) const {
    const Track *best = nullptr;
    double bestGap = INFINITY, nextGap = INFINITY;
    bool several = false;
    for (uint32_t number : candidates) {
        const Track &track = tracks_[number];
        if (best && track.location == best->location) continue;  // listed twice
        double gap = seconds > 0 && track.seconds > 0 ? std::fabs(track.seconds - seconds) : INFINITY;
        if (!best || gap < bestGap) {
            if (best) {
                several = true;
                nextGap = bestGap;
            }
            best = &track;
            bestGap = gap;
        } else {
            several = true;
            nextGap = std::min(nextGap, gap);
        }
    }
    if (!best) return false;
    // Lengths unknown: nothing to tell them apart by.
    if (several && (std::isinf(bestGap) || nextGap - bestGap < kClearlyCloser)) return false;
    location = best->location;
    return true;
}

std::vector<uint32_t> LocalTrackIndex::sameRecording(const std::string &title,
                                                     const std::vector<std::string> &artists,
                                                     double seconds) const {
    std::vector<uint32_t> out;
    if (title.empty() || artists.empty() || seconds <= 0) return out;
    const long slot = lengthSlot(seconds);
    for (long s = slot - 1; s <= slot + 1; s++) {
        auto found = byTitle_.find(titleKey(title, s));
        if (found == byTitle_.end()) continue;
        for (uint32_t number : found->second) {
            const Track &track = tracks_[number];
            if (std::fabs(track.seconds - seconds) > kLengthTolerance) continue;
            if (shareAName(track.artists, artists)) out.push_back(number);
        }
    }
    return out;
}

TrackMatchKind LocalTrackIndex::find(const TrackFacts &facts, std::string &location) const {
    auto byId = byTidalId_.find(collapsed(facts.tidalId));
    if (byId != byTidalId_.end()) {
        return closest(byId->second, facts.seconds, location) ? TrackMatchKind::TidalId
                                                              : TrackMatchKind::None;
    }
    auto byCode = byIsrc_.find(normalizedISRC(facts.isrc));
    if (byCode != byIsrc_.end()) {
        return closest(byCode->second, facts.seconds, location) ? TrackMatchKind::Isrc
                                                                : TrackMatchKind::None;
    }

    const std::vector<std::string> artists = artistNames(facts.artist);
    const std::string title = folded(facts.title);
    std::vector<uint32_t> candidates = sameRecording(title, artists, facts.seconds);
    if (candidates.empty()) {
        candidates = sameRecording(withoutTrailingGroup(title), artists, facts.seconds);
    }
    return closest(candidates, facts.seconds, location) ? TrackMatchKind::Search : TrackMatchKind::None;
}

} // namespace plorg_link
