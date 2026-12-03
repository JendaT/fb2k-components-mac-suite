//
//  ArtistNames.h
//  Pure artist-name helpers: splitting collaboration strings, "Various
//  Artists" detection and a folded comparison key. Header-only, no SDK.
//
#pragma once

#include <cctype>
#include <string>
#include <string_view>
#include <vector>

namespace artistnames {

namespace detail {

inline std::string lowerAscii(std::string_view v) {
    std::string r(v);
    for (auto& c : r) c = (char)std::tolower((unsigned char)c);
    return r;
}

inline std::string trim(const std::string& v) {
    size_t b = 0, e = v.size();
    while (b < e && std::isspace((unsigned char)v[b])) b++;
    while (e > b && std::isspace((unsigned char)v[e - 1])) e--;
    return v.substr(b, e - b);
}

inline bool isJoinerWord(const std::string& w) {
    std::string l = lowerAscii(w);
    return l == "vs" || l == "vs." || l == "feat" || l == "feat." || l == "ft" || l == "ft." ||
           l == "featuring" || l == "featuring." || l == "x" || l == "&";
}

// Lowercase ASCII fold for U+00C0..U+00FF.
inline const char* latin1Fold(unsigned cp) {
    static const char* t[64] = {
        "a","a","a","a","a","a","ae","c","e","e","e","e","i","i","i","i",
        "d","n","o","o","o","o","o","","o","u","u","u","u","y","th","ss",
        "a","a","a","a","a","a","ae","c","e","e","e","e","i","i","i","i",
        "d","n","o","o","o","o","o","","o","u","u","u","u","y","th","y"};
    return t[cp - 0xC0];
}

// Lowercase ASCII fold for U+0100..U+017F (run-length table).
inline const char* latinExtAFold(unsigned cp) {
    struct Run { const char* s; int n; };
    static const Run runs[] = {
        {"a",6},{"c",8},{"d",4},{"e",10},{"g",8},{"h",4},{"i",10},{"ij",2},{"j",2},
        {"k",3},{"l",10},{"n",6},{"n",1},{"n",2},{"o",6},{"oe",2},{"r",6},{"s",8},
        {"t",6},{"u",12},{"w",2},{"y",3},{"z",6},{"s",1}};
    unsigned idx = cp - 0x100;
    for (const Run& r : runs) {
        if (idx < (unsigned)r.n) return r.s;
        idx -= (unsigned)r.n;
    }
    return "";
}

// Simple Unicode lowercase fold for Latin-1, Latin Ext-A, Greek and Cyrillic.
inline unsigned foldCase(unsigned cp) {
    if (cp >= 0xC0 && cp <= 0xDE) return cp == 0xD7 ? cp : cp + 0x20;
    if (cp >= 0x100 && cp <= 0x17F) {
        if (cp == 0x130 || cp == 0x131 || cp == 0x138 || cp == 0x149 || cp == 0x17F) return cp;
        if (cp == 0x178) return 0xFF;
        if ((cp >= 0x139 && cp <= 0x148) || (cp >= 0x179 && cp <= 0x17E))
            return (cp & 1) ? cp + 1 : cp;  // odd uppercase
        return (cp & 1) ? cp : cp + 1;      // even uppercase
    }
    if (cp >= 0x391 && cp <= 0x3A9) return cp == 0x3A2 ? cp : cp + 0x20;
    if (cp == 0x386) return 0x3AC;
    if (cp >= 0x388 && cp <= 0x38A) return cp + 0x25;
    if (cp == 0x38C) return 0x3CC;
    if (cp == 0x38E || cp == 0x38F) return cp + 0x3F;
    if (cp == 0x3C2) return 0x3C3;  // final sigma
    if (cp >= 0x410 && cp <= 0x42F) return cp + 0x20;
    if (cp >= 0x400 && cp <= 0x40F) return cp + 0x50;
    if (cp == 0x3AA) return 0x3CA;
    if (cp == 0x3AB) return 0x3CB;
    if (cp == 0x4C0) return 0x4CF;
    if (cp >= 0x4C1 && cp <= 0x4CE) return (cp & 1) ? cp + 1 : cp;  // odd uppercase
    if ((cp >= 0x460 && cp <= 0x481) || (cp >= 0x48A && cp <= 0x4BF) || (cp >= 0x4D0 && cp <= 0x4FF))
        return (cp & 1) ? cp : cp + 1;
    return cp;
}

// Greek base letter for lowercase accented/dialytika forms (accent-insensitive key).
inline unsigned greekStrip(unsigned cp) {
    switch (cp) {
        case 0x3AC: return 0x3B1;
        case 0x3AD: return 0x3B5;
        case 0x3AE: return 0x3B7;
        case 0x3AF: case 0x3CA: case 0x390: return 0x3B9;
        case 0x3CC: return 0x3BF;
        case 0x3CD: case 0x3CB: case 0x3B0: return 0x3C5;
        case 0x3CE: return 0x3C9;
        default: return cp;
    }
}

} // namespace detail

// "A & B", "A vs B", "A feat. B", "A ft B", "A x B", "A, B", "A (B)" -> {"A","B"}.
// Joiners (vs, feat, ft, featuring, x, &) must be whole words with a word on each
// side; "AT&T", "Malcolm X" are left alone ("and" is never a joiner).
// Every balanced "(...)" / "[...]" group is cut out; the rest is split as above
// and each group's content (minus a leading ft/feat/featuring word) is split the
// same way and appended in order of appearance. Unbalanced brackets stay literal;
// a group that is just "official" is dropped. A "Friends" pseudo-artist is
// dropped and duplicates are removed (first occurrence wins).
inline std::vector<std::string> splitArtists(std::string_view name) {
    std::vector<std::string> out;
    auto add = [&](std::string t) {
        t = detail::trim(t);
        if (t.empty() || detail::lowerAscii(t) == "friends") return;
        for (const auto& o : out) if (o == t) return;
        out.push_back(t);
    };

    std::string s;
    std::vector<std::string> groups;
    {
        const std::string in = detail::trim(std::string(name));
        for (size_t i = 0; i < in.size(); i++) {
            const char o = in[i];
            if (o == '(' || o == '[') {
                const char c = (o == '(') ? ')' : ']';
                int depth = 0;
                size_t j = i;
                for (; j < in.size(); j++) {
                    if (in[j] == o) depth++;
                    else if (in[j] == c && --depth == 0) break;
                }
                if (j < in.size()) {
                    groups.push_back(in.substr(i + 1, j - i - 1));
                    s += ' ';
                    i = j;
                    continue;
                }
            }
            s += o;
        }
        s = detail::trim(s);
    }

    std::vector<std::string> words;
    {
        std::string w;
        for (char c : s) {
            if (std::isspace((unsigned char)c)) {
                if (!w.empty()) words.push_back(w);
                w.clear();
            } else w.push_back(c);
        }
        if (!w.empty()) words.push_back(w);
    }

    std::string cur;
    auto append = [&](const std::string& w) { if (!cur.empty()) cur += ' '; cur += w; };
    for (size_t i = 0; i < words.size(); i++) {
        const std::string& w = words[i];
        const bool hasNext = i + 1 < words.size();
        if (i > 0 && hasNext && detail::isJoinerWord(w)) {
            add(cur); cur.clear();
        } else if (hasNext && w.size() > 1 && w.back() == ',') {
            append(w.substr(0, w.size() - 1));
            add(cur); cur.clear();
        } else {
            append(w);
        }
    }
    add(cur);
    for (const std::string& g : groups) {
        std::string c = detail::trim(g);
        if (detail::lowerAscii(c) == "official") continue;
        size_t sp = 0;
        while (sp < c.size() && !std::isspace((unsigned char)c[sp])) sp++;
        if (sp < c.size()) {
            std::string l = detail::lowerAscii(c.substr(0, sp));
            if (l == "ft" || l == "ft." || l == "feat" || l == "feat." || l == "featuring")
                c = detail::trim(c.substr(sp));
        }
        if (c.empty()) continue;
        for (const auto& p : splitArtists(c)) add(p);
    }
    return out;
}

inline bool isVariousArtists(std::string_view name) {
    std::string l = detail::lowerAscii(detail::trim(std::string(name)));
    return l == "various artists" || l == "va" || l == "v/a" || l == "v.a" || l == "v.a.";
}

// Case-, accent- and punctuation-insensitive comparison key. In a name with Latin letters, the
// Greek letters used as decoration count as the ones they look like ("KiLLΔTK" = "Killatk").
inline std::string artistKey(std::string_view name) {
    std::string out;
    bool latin = false;
    for (char ch : name) latin = latin || ((unsigned char)ch < 0x80 && std::isalpha((unsigned char)ch));
    size_t i = 0;
    const size_t n = name.size();
    while (i < n) {
        unsigned char c = (unsigned char)name[i];
        if (c < 0x80) {
            if (std::isalnum(c)) out.push_back((char)std::tolower(c));
            i++;
            continue;
        }
        size_t len = (c >= 0xF0) ? 4 : (c >= 0xE0) ? 3 : (c >= 0xC0) ? 2 : 1;
        if (i + len > n) len = n - i;
        if (len == 3 && c == 0xE2 && (unsigned char)name[i + 1] == 0x80) {
            unsigned char b3 = (unsigned char)name[i + 2];
            if (b3 >= 0x90 && b3 <= 0xA7) { i += len; continue; } // U+2010-2027 punctuation
        }
        if (len == 2) {
            if (c == 0xCC || (c == 0xCD && (unsigned char)name[i + 1] <= 0xAF)) { i += len; continue; } // U+0300-036F
            const unsigned orig = ((c & 0x1Fu) << 6) | ((unsigned char)name[i + 1] & 0x3Fu);
            const unsigned cp = detail::greekStrip(detail::foldCase(orig));
            if (latin && (cp == 0x3B4 || cp == 0x3BB)) { out += 'a'; i += len; continue; }  // delta, lambda
            if (latin && cp == 0x3C3) { out += 'e'; i += len; continue; }                     // sigma
            if (cp >= 0xC0 && cp <= 0xFF) { out += detail::latin1Fold(cp); i += len; continue; }
            if (cp >= 0x100 && cp <= 0x17F) { out += detail::latinExtAFold(cp); i += len; continue; }
            if (cp != orig && cp < 0x800) {
                out.push_back((char)(0xC0 | (cp >> 6)));
                out.push_back((char)(0x80 | (cp & 0x3F)));
                i += len;
                continue;
            }
        }
        out.append(name.substr(i, len));  // unknown scripts kept verbatim
        i += len;
    }
    return out;
}

} // namespace artistnames
