//
//  ResolverCore.h
//  Turns match results into the albums the component publishes (no SDK, no Foundation).
//
#pragma once

#include <string>
#include <vector>

#include "MatchCore.h"

namespace bcresolve {

struct LocalSong { std::string path; int subsong = 0; bcmatch::Song song; };
struct LocalAlbum { std::string title, artist, year; std::vector<LocalSong> songs; };

struct RemoteSong { std::string path, title, artist; int number = 0; double duration = 0; };
struct RemoteAlbum { std::string id, title, artist, year, genre; std::vector<RemoteSong> songs; };

struct Track { std::string path, title, artist; int number = 0; double duration = 0; bool local = false; };
struct Published { std::string id, title, artist, year, genre; bool matched = false; std::vector<Track> tracks; };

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

// Matches every remote album against the local ones and publishes the result.
inline std::vector<Published> resolve(const std::vector<RemoteAlbum>& remotes,
                                      const std::vector<LocalAlbum>& locals) {
    std::vector<bcmatch::Album> matchLocals;
    matchLocals.reserve(locals.size());
    for (const LocalAlbum& l : locals) {
        bcmatch::Album a; a.title = l.title; a.artist = l.artist;
        for (const LocalSong& s : l.songs) a.songs.push_back(s.song);
        matchLocals.push_back(std::move(a));
    }
    const bcmatch::LocalKeys keys = bcmatch::makeLocalKeys(matchLocals);

    std::vector<bcmatch::AlbumMatch> matches;
    matches.reserve(remotes.size());
    for (const RemoteAlbum& r : remotes) {
        bcmatch::Album a; a.title = r.title; a.artist = r.artist;
        for (const RemoteSong& s : r.songs) {
            bcmatch::Song ms; ms.title = s.title; ms.artist = s.artist; ms.number = s.number; ms.duration = s.duration;
            a.songs.push_back(std::move(ms));
        }
        matches.push_back(bcmatch::matchAlbum(a, matchLocals, keys));
    }
    return publish(remotes, matches, locals);
}

}  // namespace bcresolve
