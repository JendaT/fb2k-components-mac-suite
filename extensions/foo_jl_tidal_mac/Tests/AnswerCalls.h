//
//  AnswerCalls.h
//  foo_jl_tidal_mac
//
//  TIDAL's answers read into models, for the calls in
//  core/tidal/tests/fixtures/answers.tsv. The answers are invented.
//

#pragma once

#import "../src/API/TidalSession.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Core/TidalSearchResults.h"
#include "tidal/AnswerParser.h"
#include "tidal/tests/Recorded.h"
#include <cmath>
#include <functional>
#include <map>

namespace answers {

using jl::tidal::recorded::Value;
using Args = std::vector<Value>;
namespace recorded = jl::tidal::recorded;

inline std::string text(NSString *s) {
    if (!s) return "~";
    if (![s isKindOfClass:[NSString class]]) return "(not text)";
    return std::string(s.UTF8String);
}
inline std::string text(NSURL *url) { return text(url.absoluteString); }
inline std::string text(NSArray<NSString *> *list) { return list ? "[" + text([list componentsJoinedByString:@"|"]) + "]" : "~"; }
inline std::string text(NSInteger v) { return std::to_string(v); }
inline std::string text(BOOL v) { return v ? "yes" : "no"; }
inline std::string text(double v) { return text([NSString stringWithFormat:@"%.17g", v]); }
inline std::string text(NSDate *date) { return date ? text(date.timeIntervalSince1970) : "~"; }

inline id json(const Value &v) {
    if (!v) return nil;
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:v->data() length:v->size()]
                                           options:NSJSONReadingFragmentsAllowed error:nil];
}

/// `read` applied to an answer that went through Foundation.
template <class Read> auto answer(const Value &v, Read read) {
    return jl::tidal::raising([&] {
        const jl::Json value = jl::tidal::jsonFrom(json(v));
        return read(&value);
    });
}

inline Value track(JLTidalTrack *t) {
    if (!t) return std::nullopt;
    return recorded::listed({text(t.trackID), text(t.title), text(t.artist), text(t.artistID), text(t.album), text(t.albumID),
                             text(t.albumArtist), text(t.duration), text(t.trackNumber), text(t.discNumber),
                             text(t.albumArtURL), text(t.coverID), text(t.isExplicit), text(t.allowStreaming),
                             text(t.streamReady), text(t.version), text(t.displayTitle), text(t.allArtists),
                             text(t.hasReplayGain), text(t.replayGain), text(t.peakAmplitude), text(t.audioQuality),
                             text(t.mediaTags), text(t.isrc), text(t.bpm), text(t.key), text(t.keyScale), text(t.copyright),
                             text(t.releaseDate), text(t.totalTracks)});
}
inline Value album(JLTidalAlbum *a) {
    if (!a) return std::nullopt;
    return recorded::listed({text(a.albumID), text(a.title), text(a.artist), text(a.coverID), text(a.numberOfTracks),
                             text(a.duration), text(a.audioQuality), text(a.releaseDate)});
}
inline Value artist(JLTidalArtist *a) {
    if (!a) return std::nullopt;
    return recorded::listed({text(a.artistID), text(a.name), text(a.pictureID)});
}
inline Value playlist(JLTidalPlaylist *p) {
    if (!p) return std::nullopt;
    return recorded::listed({text(p.playlistUUID), text(p.title), text(p.playlistDescription), text(p.numberOfTracks),
                             text(p.duration), text(p.coverID), text(p.lastUpdated), text(p.etag)});
}
inline Value playback(JLTidalPlaybackInfo *p) {
    return recorded::listed({text(p.trackID), text(p.streamURL), text(p.manifestMimeType), text(p.manifest),
                             text((NSInteger)p.quality), text(p.bitDepth), text(p.sampleRate), text(p.codec),
                             text(p.isDRMProtected), text(p.hasReplayGain), text(p.trackReplayGain),
                             text(p.trackPeakAmplitude), text(p.hasAlbumReplayGain), text(p.albumReplayGain),
                             text(p.albumPeakAmplitude), text(p.isPreviewOnly), text(p.previewReason),
                             text(p.dashMediaTemplate), text(p.dashSegmentCount), text((NSInteger)p.dashTotalDuration),
                             text(p.dashTimescale), text((NSInteger)p.rawDASHManifest.length), text(p.qualityDescription)});
}
// The expiry counts from now, in whole seconds; the quarter covers the time the call took.
inline Value session(JLTidalSession *s) {
    if (!s) return std::nullopt;
    return recorded::listed({text(s.accessToken), text(s.refreshToken), text(s.userId), text(s.username), text(s.email),
                             text(s.countryCode), text((NSInteger)s.clientKind),
                             text((NSInteger)std::llround(s.expiryDate.timeIntervalSinceNow + 0.25))});
}
inline Value session(std::optional<jl::tidal::Session> s) {
    return s ? session([[JLTidalSession alloc] initWithCore:*std::move(s)]) : std::nullopt;
}
inline JLTidalSession *current(NSString *userId, NSString *country) {
    return [[JLTidalSession alloc] initWithAccessToken:@"old" refreshToken:@"old-refresh" expiresIn:50 userId:userId
                                              username:@"name" email:@"name@example.org" countryCode:country
                                            clientKind:JLTidalClientKindPKCE];
}

// The entries' own ids and names, one item an entry.
inline std::string entry(JLTidalTrack *t) { return text(t.trackID) + " " + text(t.title); }
inline std::string entry(JLTidalAlbum *a) { return text(a.albumID) + " " + text(a.title); }
inline std::string entry(JLTidalArtist *a) { return text(a.artistID) + " " + text(a.name); }
inline std::string entry(JLTidalPlaylist *p) { return text(p.playlistUUID) + " " + text(p.title); }
template <class Model> std::vector<std::string> entries(NSArray<Model *> *list) {
    std::vector<std::string> out;
    for (Model *m in list) out.push_back(entry(m));
    return out;
}
template <class Model, class Page, class Wrap> Value page(const std::optional<Page> &p, Wrap wrap) {
    if (!p) return std::nullopt;
    std::vector<std::string> out = {text((NSInteger)p->itemCount), text((NSInteger)p->total)};
    for (Model *m in wrap(p->entries)) out.push_back(entry(m));
    return recorded::listed(out);
}
inline Value folders(id answer) {
    const jl::Json value = jl::tidal::jsonFrom(answer);
    const auto l = jl::tidal::readFolderListing(&value);
    if (!l) return std::nullopt;
    std::vector<std::string> out = {text(jl::tidal::nsOrNil(l->cursor)), text((NSInteger)l->malformedItemCount),
                                    text(jl::ns(std::span<const std::string>(l->playlistUuids)))};
    for (const auto &f : l->folders) out.push_back(f.id + " " + f.name);
    return recorded::listed(out);
}
inline Value search(JLTidalSearchResults *r) {
    std::vector<std::string> out = {text((NSInteger)r.requestedKinds), text((NSInteger)r.presentKinds), text(r.totalTracks),
                                    text(r.totalAlbums), text(r.totalArtists), text(r.totalPlaylists)};
    for (auto &&list : {entries<JLTidalTrack>(r.tracks), entries<JLTidalAlbum>(r.albums),
                        entries<JLTidalArtist>(r.artists), entries<JLTidalPlaylist>(r.playlists)}) {
        out.push_back("-");
        out.insert(out.end(), list.begin(), list.end());
    }
    return recorded::listed(out);
}

inline NSInteger number(const Value &v) { return v ? (NSInteger)std::stoll(*v) : 0; }
inline NSString *string(const Value &v) { return v ? @(v->c_str()) : nil; }

inline const std::map<std::string, std::function<Value(const Args &)>> &functions() {
    using jl::Json;
    using jl::tidal::ClientKind;
    static const std::map<std::string, std::function<Value(const Args &)>> table = {
        {"track", [](const Args &a) { return track([[JLTidalTrack alloc] initWithDictionary:json(a[0])]); }},
        {"album", [](const Args &a) { return album([[JLTidalAlbum alloc] initWithDictionary:json(a[0])]); }},
        {"artist", [](const Args &a) { return artist([[JLTidalArtist alloc] initWithDictionary:json(a[0])]); }},
        {"playlist", [](const Args &a) { return playlist([[JLTidalPlaylist alloc] initWithDictionary:json(a[0])]); }},
        {"playback", [](const Args &a) {
             return playback([[JLTidalPlaybackInfo alloc] initWithDictionary:json(a[0]) trackID:@"7"
                                                            requestedQuality:(JLTidalQuality)number(a[1])]);
         }},
        {"newSession", [](const Args &a) {
             return session(answer(a[0], [&](const Json *v) { return jl::tidal::readTokenAnswer(*v, (ClientKind)number(a[1]), jl::tidal::wallNow()); }));
         }},
        {"refreshed", [](const Args &a) {
             return session(answer(a[0], [&](const Json *v) {
                 return jl::tidal::readRefreshAnswer(*v, current(@"1", @"CZ").core, (ClientKind)number(a[1]), jl::tidal::wallNow());
             }));
         }},
        {"filled", [](const Args &a) {
             return session(answer(a[0], [&](const Json *v) {
                 const jl::tidal::Session old = current(string(a[1]), string(a[2])).core;
                 return std::optional(jl::tidal::readSessionsAnswer(v, old).value_or(old));
             }));
         }},
        {"tracks", [](const Args &a) -> Value { return recorded::listed(entries<JLTidalTrack>(JLTidalTracks(answer(a[0], jl::tidal::readTracks)))); }},
        {"albums", [](const Args &a) -> Value { return recorded::listed(entries<JLTidalAlbum>(JLTidalAlbums(answer(a[0], jl::tidal::readAlbums)))); }},
        {"trackPage", [](const Args &a) { return page<JLTidalTrack>(answer(a[0], [&](const Json *v) { return jl::tidal::readTrackPage(v, number(a[1]) != 0); }), JLTidalTracks); }},
        {"albumPage", [](const Args &a) { return page<JLTidalAlbum>(answer(a[0], [&](const Json *v) { return jl::tidal::readAlbumPage(v, number(a[1]) != 0); }), JLTidalAlbums); }},
        {"playlistPage", [](const Args &a) { return page<JLTidalPlaylist>(answer(a[0], [&](const Json *v) { return jl::tidal::readPlaylistPage(v, number(a[1]) != 0); }), JLTidalPlaylists); }},
        {"folderPage", [](const Args &a) { return folders(json(a[0])); }},
        {"isrcMatches", [](const Args &a) -> Value {
             return recorded::listed(entries<JLTidalTrack>(JLTidalTracks(answer(a[0], [&](const Json *v) { return jl::tidal::readTracksWithIsrc(v, a[1].value_or("")); }))));
         }},
        {"dataIds", [](const Args &a) -> Value { return text(jl::ns(std::span<const std::string>(answer(a[0], jl::tidal::readDataIds)))); }},
        {"search", [](const Args &a) { return search([[JLTidalSearchResults alloc] initWithCore:answer(a[0], [&](const Json *v) {
                 return jl::tidal::readSearchResults(v, (jl::tidal::SearchKinds)number(a[1]));
             })]); }},
        {"searchUrl", [](const Args &a) -> Value {
             return jl::tidal::searchUrl("https://example.org", a[0].value_or(""), (jl::tidal::SearchKinds)number(a[1]), number(a[2]), number(a[3]));
         }},
    };
    return table;
}

} // namespace answers
