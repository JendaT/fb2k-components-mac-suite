//
//  MatchCore.h
//  Pure rules for matching a Bandcamp album to an album in the local library
//  (no SDK, no networking).
//
#pragma once

#include <algorithm>
#include <cctype>
#include <cmath>
#include <string>
#include <vector>

#include "../../../../shared/ArtistNames.h"

namespace bcmatch {

struct Song  { std::string title, artist; int number = 0; double duration = 0; };
struct Album { std::string title, artist; std::vector<Song> songs; };
struct AlbumMatch { int localAlbum = -1; std::vector<int> songs; };  // songs[i] = local song index or -1

// artistnames::artistKey; the trimmed input when that is empty (symbols-only names).
inline std::string fold(const std::string& s) {
    std::string k = artistnames::artistKey(s);
    return k.empty() ? artistnames::detail::trim(s) : k;
}

namespace detail {

inline bool isWordChar(unsigned char c) { return std::isalnum(c) || c >= 0x80; }

inline bool isSpace(char c) { return std::isspace((unsigned char)c) != 0; }

}  // namespace detail

// fold, ignoring a trailing "EP" that is a whole word of its own and not the whole title.
inline std::string albumKey(const std::string& title) {
    size_t end = title.size();
    while (end > 0 && !detail::isWordChar((unsigned char)title[end - 1])) end--;
    size_t begin = end;
    while (begin > 0 && detail::isWordChar((unsigned char)title[begin - 1])) begin--;
    if (end - begin == 2 && std::tolower((unsigned char)title[begin]) == 'e' &&
        std::tolower((unsigned char)title[begin + 1]) == 'p') {
        bool otherWord = false;
        for (size_t i = 0; i < begin; i++)
            if (detail::isWordChar((unsigned char)title[i])) { otherWord = true; break; }
        if (otherWord) return fold(title.substr(0, begin));
    }
    return fold(title);
}

// Folded title with a leading track number ("01 - ", "2. ") and a leading "<artist> - " removed.
inline std::string songKey(const std::string& title, const std::string& artist) {
    std::string t = artistnames::detail::trim(title);

    size_t i = 0;
    while (i < t.size() && i < 3 && std::isdigit((unsigned char)t[i])) i++;
    if (i > 0 && i < t.size() && !std::isdigit((unsigned char)t[i])) {
        size_t j = i;
        while (j < t.size() && detail::isSpace(t[j])) j++;
        const bool dash = t.compare(j, 1, "-") == 0;
        const bool dot = t.compare(j, 1, ".") == 0;
        size_t sepLen = dash || dot ? 1 : 0;
        if (t.compare(j, 3, "\xE2\x80\x93") == 0 || t.compare(j, 3, "\xE2\x80\x94") == 0) sepLen = 3;
        if (sepLen && j + sepLen < t.size() && detail::isSpace(t[j + sepLen])) {
            std::string rest = artistnames::detail::trim(t.substr(j + sepLen));
            if (!rest.empty()) t = rest;
        }
    }

    if (!artist.empty()) {
        const std::string want = fold(artist);
        static const char* seps[] = {" - ", " \xE2\x80\x93 ", " \xE2\x80\x94 "};
        for (const char* sep : seps) {
            size_t p = t.find(sep);
            if (p == std::string::npos || p == 0) continue;
            std::string rest = artistnames::detail::trim(t.substr(p + std::char_traits<char>::length(sep)));
            if (!rest.empty() && fold(t.substr(0, p)) == want) { t = rest; break; }
        }
    }
    return fold(t);
}

namespace detail {

struct Scored {
    std::vector<int> songs;
    int matches = 0;
};

inline std::string artistOf(const Song& s, const Album& a) { return s.artist.empty() ? a.artist : s.artist; }

// Pairs remote songs with distinct local songs: by title first, then by track number and length.
inline Scored matchSongs(const Album& remote, const Album& local) {
    Scored r;
    r.songs.assign(remote.songs.size(), -1);
    std::vector<bool> used(local.songs.size(), false);

    std::vector<std::string> localKeys;
    for (const Song& s : local.songs) localKeys.push_back(songKey(s.title, artistOf(s, local)));

    for (size_t i = 0; i < remote.songs.size(); i++) {
        const Song& rs = remote.songs[i];
        const std::string key = songKey(rs.title, artistOf(rs, remote));
        int pick = -1;
        for (size_t j = 0; j < local.songs.size(); j++) {
            if (used[j] || localKeys[j] != key) continue;
            if (pick < 0) pick = (int)j;
            if (rs.number > 0 && local.songs[j].number == rs.number) { pick = (int)j; break; }
        }
        if (pick >= 0) { used[pick] = true; r.songs[i] = pick; r.matches++; }
    }

    for (size_t i = 0; i < remote.songs.size(); i++) {
        if (r.songs[i] >= 0) continue;
        const Song& rs = remote.songs[i];
        if (rs.number <= 0 || rs.duration <= 0) continue;
        for (size_t j = 0; j < local.songs.size(); j++) {
            const Song& ls = local.songs[j];
            if (used[j] || ls.number != rs.number || ls.duration <= 0) continue;
            if (std::fabs(ls.duration - rs.duration) <= 2.0) {
                used[j] = true; r.songs[i] = (int)j; r.matches++;
                break;
            }
        }
    }
    return r;
}

}  // namespace detail

// Folded album titles and artists of the local albums, computed once per run.
struct LocalKeys { std::vector<std::string> titles, artists; };

inline LocalKeys makeLocalKeys(const std::vector<Album>& locals) {
    LocalKeys k;
    k.titles.reserve(locals.size());
    k.artists.reserve(locals.size());
    for (const Album& a : locals) { k.titles.push_back(albumKey(a.title)); k.artists.push_back(fold(a.artist)); }
    return k;
}

// The best local edition of a remote album, with the local song for each remote song.
// Album titles are compared first; songs only for the albums with the same title.
// `taken[a]` (optional) excludes local albums already given to another remote album.
inline AlbumMatch matchAlbum(const Album& remote, const std::vector<Album>& locals, const LocalKeys& keys,
                             const std::vector<char>* taken = nullptr) {
    AlbumMatch best;
    best.songs.assign(remote.songs.size(), -1);
    const size_t total = remote.songs.size();
    const std::string remoteTitle = albumKey(remote.title), remoteArtist = fold(remote.artist);

    int bestMatches = 0;
    bool bestExact = false;
    for (size_t a = 0; a < locals.size(); a++) {
        if (taken && (*taken)[a]) continue;
        if (keys.titles[a] != remoteTitle) continue;
        const Album& local = locals[a];
        detail::Scored sc = detail::matchSongs(remote, local);
        if (sc.matches == 0) continue;
        const bool sameTitle = true;
        const bool exact = keys.artists[a] == remoteArtist;
        const bool halfOrMore = (size_t)sc.matches * 2 >= total;
        // Titles must agree; then same artist with one song, or any artist with half the songs.
        const bool accepted = sameTitle && (exact || halfOrMore);
        if (!accepted) continue;
        if (sc.matches > bestMatches || (sc.matches == bestMatches && exact && !bestExact)) {
            bestMatches = sc.matches;
            bestExact = exact;
            best.localAlbum = (int)a;
            best.songs = std::move(sc.songs);
        }
    }
    return best;
}

inline AlbumMatch matchAlbum(const Album& remote, const std::vector<Album>& locals) {
    return matchAlbum(remote, locals, makeLocalKeys(locals));
}

}  // namespace bcmatch
