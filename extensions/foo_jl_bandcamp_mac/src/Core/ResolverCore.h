//
//  ResolverCore.h
//  Turns match results into the albums the component publishes (no SDK, no Foundation).
//
#pragma once

#include <algorithm>
#include <functional>
#include <string>
#include <vector>
#include <cmath>
#include <cstdlib>

#include "MatchCore.h"

namespace bcresolve {

struct LocalSong { std::string path; int subsong = 0; bcmatch::Song song; };
struct LocalAlbum { std::string title, artist, year; std::vector<LocalSong> songs; };

struct RemoteSong { std::string path, title, artist; int number = 0; double duration = 0; };
// `artist` is the display name; `matchArtist` (when not empty) is the raw one used to match the
// library. `corrections` counts the names the cleanup changed.
struct RemoteAlbum {
    std::string id, title, artist, matchArtist, year, genre;
    std::string url, seller;   // public page and seller name, "" when unknown
    int corrections = 0;
    std::vector<RemoteSong> songs;
};

struct Track { std::string path, title, artist; int number = 0; double duration = 0; bool local = false; };
struct Published { std::string id, title, artist, year, genre, url, seller, sellerUrl; bool matched = false; std::vector<Track> tracks; };

// "https://host" of an https page URL; "" for anything else.
inline std::string sellerUrlOf(const std::string& url) {
    static const std::string scheme = "https://";
    if (url.compare(0, scheme.size(), scheme) != 0) return "";
    const size_t end = url.find_first_of("/?#:@", scheme.size());
    const std::string host = url.substr(scheme.size(), end == std::string::npos ? std::string::npos : end - scheme.size());
    return host.empty() ? "" : scheme + host;
}

// True for a plain path and for the schemes foobar2000 on macOS uses for local files
// (file://, mac-volume://). bandcamp:// and every other scheme are not local.
inline bool isLocalPath(const std::string& path) {
    const size_t p = path.find("://");
    if (p == std::string::npos) return true;
    const std::string scheme = path.substr(0, p);
    return scheme == "file" || scheme == "mac-volume";
}

// A matched album shows the local album's title, artist and year (so one album is never listed
// twice); an unmatched one keeps Bandcamp's. A matched song plays the local file, except one
// inside a container (subsong other than 0), which counts as no match.
inline std::vector<Published> publish(const std::vector<RemoteAlbum>& remotes,
                                      const std::vector<bcmatch::AlbumMatch>& matches,
                                      const std::vector<LocalAlbum>& locals) {
    std::vector<Published> out;
    out.reserve(remotes.size());
    for (size_t i = 0; i < remotes.size(); i++) {
        const RemoteAlbum& r = remotes[i];
        const bcmatch::AlbumMatch* m = i < matches.size() ? &matches[i] : nullptr;
        const bool matched = m && m->localAlbum >= 0 && (size_t)m->localAlbum < locals.size();
        const LocalAlbum* l = matched ? &locals[(size_t)m->localAlbum] : nullptr;

        Published p;
        p.id = r.id; p.genre = r.genre; p.matched = matched;
        p.url = r.url; p.seller = r.seller; p.sellerUrl = sellerUrlOf(r.url);
        p.title = l ? l->title : r.title;
        p.artist = l ? l->artist : r.artist;
        p.year = l ? l->year : r.year;
        for (size_t s = 0; s < r.songs.size(); s++) {
            const RemoteSong& rs = r.songs[s];
            Track t;
            t.path = rs.path; t.title = rs.title; t.artist = rs.artist;
            t.number = rs.number; t.duration = rs.duration;
            if (l && s < m->songs.size() && m->songs[s] >= 0 && (size_t)m->songs[s] < l->songs.size()) {
                const LocalSong& ls = l->songs[(size_t)m->songs[s]];
                if (ls.subsong == 0) { t.path = ls.path; t.local = true; }
            }
            p.tracks.push_back(std::move(t));
        }
        out.push_back(std::move(p));
    }
    return out;
}

namespace detail {

// "a:123" -> 123; ids without digits sort after, by text.
inline bool idLess(const std::string& a, const std::string& b) {
    auto num = [](const std::string& s) { const size_t p = s.find_last_of(':'); return p == std::string::npos ? -1LL : atoll(s.c_str() + p + 1); };
    const long long na = num(a), nb = num(b);
    if (na >= 0 && nb >= 0 && na != nb) return na < nb;
    return a < b;
}

inline bool sameRelease(const RemoteAlbum& a, const RemoteAlbum& b) {
    if (a.songs.empty() || a.songs.size() != b.songs.size()) return false;
    const std::string ka = artistnames::artistKey(a.artist);
    if (ka.empty() || ka != artistnames::artistKey(b.artist)) return false;
    for (size_t i = 0; i < a.songs.size(); i++)
        if (std::fabs(a.songs[i].duration - b.songs[i].duration) > 2.0) return false;
    if (a.songs.size() < 3 && bcmatch::albumKey(a.title) != bcmatch::albumKey(b.title)) return false;
    return true;
}

inline bool equalNoCase(const std::string& a, const std::string& b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++)
        if (std::tolower((unsigned char)a[i]) != std::tolower((unsigned char)b[i])) return false;
    return true;
}

inline int matchCount(const bcmatch::AlbumMatch& m) {
    int n = 0;
    for (int s : m.songs) if (s >= 0) n++;
    return n;
}

}  // namespace detail

// True when remote album `a` has a better claim than `b` on the local album both propose.
// Ties go to the lower index (catalogue order).
inline bool beats(const std::vector<RemoteAlbum>& remotes, const std::vector<bcmatch::AlbumMatch>& proposal,
                  const std::vector<LocalAlbum>& locals, int a, int b) {
    const std::string& local = locals[(size_t)proposal[(size_t)a].localAlbum].title;
    const bool ea = detail::equalNoCase(remotes[(size_t)a].title, local);
    const bool eb = detail::equalNoCase(remotes[(size_t)b].title, local);
    if (ea != eb) return ea;
    const int ca = detail::matchCount(proposal[(size_t)a]), cb = detail::matchCount(proposal[(size_t)b]);
    if (ca != cb) return ca > cb;
    return a < b;
}

// The same release bought twice (equal cleaned album artist, same song count, lengths within 2 s;
// under 3 songs the titles must agree too) is shown once: the copy whose names needed fewer
// corrections, then the lower album id. The winner keeps the first copy's position.
inline std::vector<RemoteAlbum> mergeDuplicates(const std::vector<RemoteAlbum>& remotes) {
    std::vector<RemoteAlbum> kept;
    for (const RemoteAlbum& r : remotes) {
        bool merged = false;
        for (RemoteAlbum& k : kept) {
            if (!detail::sameRelease(k, r)) continue;
            const bool better = r.corrections != k.corrections ? r.corrections < k.corrections
                                                               : detail::idLess(r.id, k.id);
            const std::string url = better ? (r.url.empty() ? k.url : r.url) : (k.url.empty() ? r.url : k.url);
            const std::string seller = better ? (r.seller.empty() ? k.seller : r.seller) : (k.seller.empty() ? r.seller : k.seller);
            if (better) k = r;
            k.url = url; k.seller = seller;
            merged = true;
            break;
        }
        if (!merged) kept.push_back(r);
    }
    return kept;
}

// Matches every remote album against the local ones and publishes the result. Returns nothing
// as soon as `cancelled` says so.
inline std::vector<Published> resolve(const std::vector<RemoteAlbum>& remotes,
                                      const std::vector<LocalAlbum>& unsortedLocals,
                                      const std::function<bool()>& cancelled = nullptr) {
    // A fixed order, so the library's listing order never decides a tie: songs by path then
    // subsong, albums by first song's path, title, year. Displayed values stay the album's own.
    std::vector<LocalAlbum> locals = unsortedLocals;
    for (LocalAlbum& l : locals)
        std::stable_sort(l.songs.begin(), l.songs.end(), [](const LocalSong& a, const LocalSong& b) {
            return a.path != b.path ? a.path < b.path : a.subsong < b.subsong;
        });
    std::stable_sort(locals.begin(), locals.end(), [](const LocalAlbum& a, const LocalAlbum& b) {
        const std::string pa = a.songs.empty() ? std::string() : a.songs[0].path;
        const std::string pb = b.songs.empty() ? std::string() : b.songs[0].path;
        if (pa != pb) return pa < pb;
        return a.title != b.title ? a.title < b.title : a.year < b.year;
    });
    std::vector<bcmatch::Album> matchLocals;
    matchLocals.reserve(locals.size());
    for (const LocalAlbum& l : locals) {
        bcmatch::Album a; a.title = l.title; a.artist = l.artist;
        for (const LocalSong& s : l.songs) a.songs.push_back(s.song);
        matchLocals.push_back(std::move(a));
    }
    const bcmatch::LocalKeys keys = bcmatch::makeLocalKeys(matchLocals);

    std::vector<bcmatch::Album> matchRemotes;
    matchRemotes.reserve(remotes.size());
    for (const RemoteAlbum& r : remotes) {
        bcmatch::Album a; a.title = r.title; a.artist = r.matchArtist.empty() ? r.artist : r.matchArtist;
        for (const RemoteSong& s : r.songs) {
            bcmatch::Song ms; ms.title = s.title; ms.artist = s.artist; ms.number = s.number; ms.duration = s.duration;
            a.songs.push_back(std::move(ms));
        }
        matchRemotes.push_back(std::move(a));
    }

    // A local album belongs to at most one remote album. Every pending remote album proposes its
    // best free local album; of the proposals for one local album the winner has the same title
    // (ignoring case), then the most matching songs, then the lowest catalogue position. Losers
    // propose again among the albums still free; the rest stay unmatched.
    std::vector<bcmatch::AlbumMatch> matches(remotes.size());
    for (size_t i = 0; i < remotes.size(); i++) matches[i].songs.assign(remotes[i].songs.size(), -1);
    std::vector<char> taken(locals.size(), 0), pending(remotes.size(), 1);
    for (;;) {
        std::vector<int> winner(locals.size(), -1);
        std::vector<bcmatch::AlbumMatch> proposal(remotes.size());
        bool any = false;
        for (size_t i = 0; i < remotes.size(); i++) {
            if (!pending[i]) continue;
            if (cancelled && cancelled()) return {};
            proposal[i] = bcmatch::matchAlbum(matchRemotes[i], matchLocals, keys, &taken);
            const int l = proposal[i].localAlbum;
            if (l < 0) { pending[i] = 0; continue; }
            any = true;
            if (winner[l] < 0 || beats(remotes, proposal, locals, (int)i, winner[l])) winner[l] = (int)i;
        }
        if (!any) break;
        for (size_t l = 0; l < locals.size(); l++) {
            if (winner[l] < 0) continue;
            matches[winner[l]] = std::move(proposal[winner[l]]);
            taken[l] = 1;
            pending[winner[l]] = 0;
        }
    }
    return publish(remotes, matches, locals);
}

}  // namespace bcresolve
