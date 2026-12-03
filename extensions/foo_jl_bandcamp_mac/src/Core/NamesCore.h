//
//  NamesCore.h
//  Display names for one Bandcamp album. Sellers type credits freely ("1.NAME", "V.A",
//  "Artist - Title" in the title field); the raw names are kept elsewhere and these rules
//  turn them into what the user sees. Header-only, no SDK.
//

#pragma once

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <cstring>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "../../../../shared/ArtistNames.h"

namespace bcnames {

struct SongIn { std::string title, artist; int number = 0; };
struct SongOut { std::string title, artist; };
struct AlbumOut { std::string title, artist; std::vector<SongOut> songs; };

namespace detail {

inline std::string trim(const std::string& s) { return artistnames::detail::trim(s); }
inline std::string lower(const std::string& s) { return artistnames::detail::lowerAscii(s); }
inline bool startsWith(const std::string& s, const char* p) { return s.compare(0, strlen(p), p) == 0; }

// "V.A", "VA", "V/A", "Various", "Various Artists / Compiled by N", "Compiled by N",
// "Complied by N", "by N".
inline bool isVaLike(const std::string& name) {
    if (artistnames::isVariousArtists(name)) return true;
    const std::string k = artistnames::artistKey(name);
    if (k == "va" || k == "various") return true;
    const std::string l = lower(trim(name));
    return startsWith(l, "various artist") || startsWith(l, "compiled by") ||
           startsWith(l, "complied by") || startsWith(l, "by ");
}

inline bool endsInLabelWord(const std::string& name) {
    const std::string t = trim(name);
    const size_t sp = t.find_last_of(" \t");
    const std::string k = artistnames::artistKey(sp == std::string::npos ? t : t.substr(sp + 1));
    return k == "records" || k == "recordings" || k == "rec" || k == "label" || k == "crew" ||
           k == "collective" || k == "productions";
}

// "1.NAME", "10. NAME", "01 - Title": removed only when the number is the song's own.
inline std::string stripNumber(const std::string& s, int number) {
    if (number <= 0) return s;
    const size_t n = s.size();
    size_t i = 0;
    while (i < n && std::isspace((unsigned char)s[i])) i++;
    size_t j = i;
    while (j < n && std::isdigit((unsigned char)s[j])) j++;
    if (j == i || j - i > 4 || atoi(s.substr(i, j - i).c_str()) != number) return s;
    size_t k = j;
    while (k < n && std::isspace((unsigned char)s[k])) k++;
    if (k >= n) return s;
    const char c = s[k];
    const bool dashNext = k + 1 < n && std::isdigit((unsigned char)s[k + 1]);
    if ((c == '.' || c == '-') && !dashNext) k++;
    else if (c == ')') k++;
    else if (s.compare(k, 3, "\xE2\x80\x93") == 0) k += 3;
    else return s;
    while (k < n && std::isspace((unsigned char)s[k])) k++;
    if (k >= n) return s;
    return s.substr(k);
}

// First " - " (or en/em dash) split into trimmed, non-empty halves.
inline bool splitDash(const std::string& s, std::string& x, std::string& y) {
    static const char* seps[] = {" - ", " \xE2\x80\x93 ", " \xE2\x80\x94 "};
    size_t best = std::string::npos, bestLen = 0;
    for (const char* sep : seps) {
        const size_t p = s.find(sep);
        if (p != std::string::npos && p < best) { best = p; bestLen = strlen(sep); }
    }
    if (best == std::string::npos) {   // "X -Y": the space after the dash is missing
        best = s.find(" -");
        bestLen = 2;
    }
    if (best == std::string::npos) return false;
    x = trim(s.substr(0, best));
    y = trim(s.substr(best + bestLen));
    return !x.empty() && !y.empty();
}

inline bool isVersionName(const std::string& y) {
    static const std::set<std::string> words = {
        "full", "original", "radio", "extended", "album", "club", "single", "dub", "vocal",
        "instrumental", "mix", "version", "edit", "remix", "cut", "clean", "explicit"};
    std::string w;
    size_t count = 0;
    auto flush = [&]() -> bool {
        if (w.empty()) return true;
        count++;
        const bool ok = words.count(w) > 0;
        w.clear();
        return ok;
    };
    for (char c : lower(y)) {
        if (std::isalnum((unsigned char)c)) w.push_back(c);
        else if (!flush()) return false;
    }
    if (!flush()) return false;
    return count > 0;
}

// "X - Y" that may be an artist and a title.
inline bool splittable(const std::string& title, std::string& x, std::string& y) {
    if (!splitDash(title, x, y)) return false;
    if (x.find(':') != std::string::npos) return false;
    const std::string k = artistnames::artistKey(x);
    if (k.empty() || k == "bonustrack") return false;
    return !isVersionName(y);
}

inline std::string collapsed(const std::string& key) {
    std::string r;
    for (char c : key) if (r.empty() || r.back() != c) r.push_back(c);
    return r;
}

// Spellings that differ only by a doubled letter become the most frequent one (a tie: the
// first pointer's, i.e. the album artist's, else the first seen). Also inside collaborations.
inline void unifySpelling(const std::vector<std::string*>& names) {
    struct Entry { std::string key, spelling; int count = 0; size_t order = 0; bool first = false; };
    std::map<std::string, std::vector<Entry>> groups;   // collapsed key -> spellings
    size_t order = 0;
    for (size_t n = 0; n < names.size(); n++) {
        for (const std::string& part : artistnames::splitArtists(*names[n])) {
            const std::string key = artistnames::artistKey(part);
            if (key.size() < 5) continue;
            auto& g = groups[collapsed(key)];
            auto it = std::find_if(g.begin(), g.end(), [&](const Entry& e) { return e.key == key; });
            if (it == g.end()) {
                Entry e; e.key = key; e.spelling = part; e.order = order++; e.first = (n == 0);
                g.push_back(e);
                it = g.end() - 1;
            }
            it->count++;
            if (n == 0) it->first = true;
        }
    }
    std::map<std::string, const Entry*> winner;   // loser key -> winning entry
    for (auto& kv : groups) {
        const auto& g = kv.second;
        if (g.size() < 2) continue;
        const Entry* w = &g[0];
        for (const Entry& e : g) {
            if (e.count != w->count ? e.count > w->count
                                    : (e.first != w->first ? e.first : e.order < w->order))
                w = &e;
        }
        for (const Entry& e : g) {
            const size_t d = e.key.size() > w->key.size() ? e.key.size() - w->key.size() : w->key.size() - e.key.size();
            if (e.key != w->key && d <= 2) winner[e.key] = w;
        }
    }
    if (winner.empty()) return;
    for (std::string* s : names) {
        for (const std::string& part : artistnames::splitArtists(*s)) {
            auto it = winner.find(artistnames::artistKey(part));
            if (it == winner.end()) continue;
            const size_t p = s->find(part);
            if (p != std::string::npos) s->replace(p, part.size(), it->second->spelling);
        }
    }
}

}  // namespace detail

inline bool isVaLike(const std::string& name) { return detail::isVaLike(name); }

// The names to show for one album. `label` is the selling page's name ("" when unknown).
inline AlbumOut cleanNames(const std::string& albumTitle, const std::string& rawAlbumArtist,
                           const std::string& label, const std::vector<SongIn>& in) {
    using artistnames::artistKey;
    AlbumOut out;
    out.songs.reserve(in.size());
    for (const SongIn& s : in)
        out.songs.push_back({detail::stripNumber(s.title, s.number), detail::stripNumber(s.artist, s.number)});

    const bool va = detail::isVaLike(rawAlbumArtist);
    std::string albumArtist = detail::trim(rawAlbumArtist);
    {
        std::vector<std::string*> names;
        names.push_back(&albumArtist);
        for (SongOut& s : out.songs) names.push_back(&s.artist);
        // A VA-like album artist still names people ("Compiled by N"): they win ties.
        std::string credited = albumArtist;
        if (va) {
            const std::string l = detail::lower(albumArtist);
            const size_t p = l.find("by ");
            credited = (p != std::string::npos && (p == 0 || !std::isalnum((unsigned char)l[p - 1])))
                           ? detail::trim(albumArtist.substr(p + 3)) : std::string();
            names[0] = &credited;
        }
        detail::unifySpelling(names);
    }
    const std::string rawKey = artistKey(albumArtist);

    std::string display = albumArtist;
    if (va) {
        const std::string l = detail::trim(label);
        display = (l.empty() || artistKey(l).empty() || detail::isVaLike(l)) ? "Various Artists" : l;
    }

    // Compilation: VA-like, a label word, or at least 3 songs all reading "X - Y" with 2+ different X.
    bool compilation = va || detail::endsInLabelWord(albumArtist);
    if (!compilation && out.songs.size() >= 3) {
        std::set<std::string> xs;
        bool all = true;
        for (const SongOut& s : out.songs) {
            std::string x, y;
            if (!detail::splittable(s.title, x, y)) { all = false; break; }
            xs.insert(artistKey(x));
        }
        compilation = all && xs.size() >= 2;
    }

    for (SongOut& s : out.songs) {
        const bool repeats = s.artist.empty() || detail::isVaLike(s.artist) || artistKey(s.artist) == rawKey;
        std::string x, y;
        bool split = false, artistSet = false;
        if (repeats && detail::splittable(s.title, x, y)) {
            if (!va && !rawKey.empty() && artistKey(x) == rawKey) {
                s.title = y; split = true;
            } else {
                bool collab = false;
                if (!va && !rawKey.empty()) {
                    const auto parts = artistnames::splitArtists(x);
                    if (parts.size() > 1)
                        for (const auto& p : parts) if (artistKey(p) == rawKey) collab = true;
                }
                if (collab || compilation) { s.artist = x; s.title = y; split = true; artistSet = true; }
            }
        }
        if (artistSet) continue;
        if (repeats && (!s.artist.empty() || split)) s.artist = display;
    }

    {
        std::vector<std::string*> names;
        if (!va) names.push_back(&display);
        for (SongOut& s : out.songs) names.push_back(&s.artist);
        detail::unifySpelling(names);
    }
    out.artist = display;

    out.title = albumTitle;
    std::string x, y;
    if (!va && !rawKey.empty() && detail::splitDash(albumTitle, x, y) && artistKey(x) == rawKey)
        out.title = y;
    return out;
}

}  // namespace bcnames
