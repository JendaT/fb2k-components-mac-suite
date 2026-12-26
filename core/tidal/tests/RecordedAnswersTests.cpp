// Answers, manifests and what SimPlaylist's source gets against the results recorded from the component's Objective-C code.
#include "tidal/AnswerParser.h"
#include "tidal/JsonValues.h"
#include "tidal/ManifestParser.h"
#include "tidal/SearchResults.h"
#include "tidal/TidalRelated.h"
#include "tidal/TidalSourceMapping.h"
#include "tidal/tests/Recorded.h"
#include "common/Codec.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include <cmath>
#include <map>
#include <stdexcept>

using namespace jl;
using namespace jl::tidal;
using recorded::Value;
using Args = std::vector<Value>;

namespace {

const WallTime now = fromUnixSeconds(1778307200);

// Recorded through C strings, which end at a NUL.
std::string show(const std::string& s) { return s.substr(0, s.find('\0')); }
std::string show(const OptionalText& s) { return s ? show(*s) : "~"; }
std::string show(const std::vector<std::string>& list) { return "[" + text::join(list, "|") + "]"; }
std::string show(const std::optional<std::vector<std::string>>& list) { return list ? show(*list) : "~"; }
std::string show(std::int64_t v) { return std::to_string(v); }
std::string show(bool v) { return v ? "yes" : "no"; }
std::string show(double v) { return num::significant(v, 17); }
std::string show(const std::optional<WallTime>& date) { return date ? show(unixSeconds(*date)) : "~"; }
template <class... T> Value row(const T&... v) { return recorded::listed({show(v)...}); }

std::int64_t integer(const Value& v) { return v ? std::stoll(*v) : 0; }
std::int64_t units(const OptionalText& s) { return s ? static_cast<std::int64_t>(text::utf16Length(*s)) : 0; }

// The answer; none when it is missing or no JSON.
struct Answer {
    explicit Answer(const Value& v) {
        if (!v) return;
        auto parsed = parseJson(*v, {.allowFragment = true});
        if (parsed) json = std::move(parsed.value());
    }
    const Json* get() const { return json ? &*json : nullptr; }
    const Json& operator*() const { static const Json none; return json ? *json : none; }
    std::optional<Json> json;
};

Value track(const std::optional<Track>& t) {
    if (!t) return std::nullopt;
    return row(t->id, t->title, t->artist, t->artistId, t->album, t->albumId, t->albumArtist, t->duration, t->trackNumber,
               t->discNumber, t->albumArtUrl, t->coverId, t->isExplicit, t->allowStreaming, t->streamReady, t->version,
               t->displayTitle(), t->allArtists.empty() ? std::nullopt : std::optional(t->allArtists), t->hasReplayGain,
               t->replayGain, t->peakAmplitude, t->audioQuality, t->mediaTags, t->isrc, t->bpm, t->key, t->keyScale,
               t->copyright, t->releaseDate, t->totalTracks);
}

Value session(const std::optional<Session>& s) {
    if (!s) return std::nullopt;
    return row(s->accessToken, s->refreshToken, s->userId, s->username, s->email, s->countryCode,
               static_cast<std::int64_t>(s->clientKind),
               static_cast<std::int64_t>(std::llround(unixSeconds(s->expiry) - unixSeconds(now) + 0.25)));
}

Session current(OptionalText userId, OptionalText country) {
    return {.accessToken = "old", .refreshToken = "old-refresh", .expiry = expiryAfter(50, now), .userId = std::move(userId),
            .username = "name", .email = "name@example.org", .countryCode = std::move(country), .clientKind = ClientKind::Pkce};
}

// The entries' own ids and names, one item an entry.
std::string entry(const Track& t) { return t.id + " " + t.title; }
std::string entry(const Album& a) { return a.id + " " + a.title; }
std::string entry(const Artist& a) { return a.id + " " + a.name; }
std::string entry(const Playlist& p) { return p.uuid + " " + p.title; }
std::string entry(const PlaylistFolder& f) { return f.id + " " + f.name; }
template <class Model> void append(std::vector<std::string>& out, const ListOf<Model>& list) {
    for (const auto& model : list) out.push_back(entry(*model));
}
template <class Model> Value entries(const ListOf<Model>& list) {
    std::vector<std::string> out;
    append(out, list);
    return recorded::listed(out);
}
template <class Model> Value page(const std::optional<ListingPage<Model>>& p) {
    if (!p) return std::nullopt;
    std::vector<std::string> out = {show(p->itemCount), show(p->total)};
    append(out, p->entries);
    return recorded::listed(out);
}

Value view(const TidalEntityView& v) {
    return row(static_cast<std::int64_t>(v.kind), v.id, v.location, static_cast<std::int64_t>(v.subsong), v.title, v.subtitle,
               v.detail, v.duration, v.isrc, v.badge, v.badgeNote, v.artwork, v.isExplicit, v.isUnavailable);
}

Value manifest(const Manifest& m) {
    return row(m.streamUrl, m.drmProtected, m.dashMediaTemplate, m.dashSegmentCount, m.dashTotalDuration, m.dashTimescale,
               m.codec, units(m.rawDashManifest));
}

Value seconds(const std::optional<WallTime>& date) { return date ? Value(show(unixSeconds(*date))) : std::nullopt; }

const std::map<std::string, Value (*)(const Args&)> functions = {
    // Models
    {"track", [](const Args& a) { return track(readTrack(*Answer(a[0]))); }},
    {"album", [](const Args& a) -> Value {
         const auto m = readAlbum(*Answer(a[0]));
         if (!m) return std::nullopt;
         return row(m->id, m->title, m->artist, m->coverId, m->numberOfTracks, m->duration, m->audioQuality, m->releaseDate);
     }},
    {"artist", [](const Args& a) -> Value {
         const auto m = readArtist(*Answer(a[0]));
         return m ? row(m->id, m->name, m->pictureId) : std::nullopt;
     }},
    {"playlist", [](const Args& a) -> Value {
         const auto m = readPlaylist(*Answer(a[0]));
         if (!m) return std::nullopt;
         return row(m->uuid, m->title, m->description, m->numberOfTracks, m->duration, m->coverId, m->lastUpdated,
                    std::string("~"));
     }},
    {"playback", [](const Args& a) {
         const PlaybackInfo p = readPlaybackInfo(*Answer(a[0]), "7", static_cast<Quality>(integer(a[1])));
         return row(p.trackId, p.streamUrl, p.manifestMimeType, p.manifest, static_cast<std::int64_t>(p.quality), p.bitDepth,
                    p.sampleRate, p.codec, p.drmProtected, p.hasReplayGain, p.trackReplayGain, p.trackPeakAmplitude,
                    p.hasAlbumReplayGain, p.albumReplayGain, p.albumPeakAmplitude, p.previewOnly, p.previewReason,
                    p.dashMediaTemplate, p.dashSegmentCount, p.dashTotalDuration, p.dashTimescale, units(p.rawDashManifest),
                    p.qualityDescription());
     }},
    // Sessions
    {"newSession", [](const Args& a) {
         return session(readTokenAnswer(*Answer(a[0]), static_cast<ClientKind>(integer(a[1])), now));
     }},
    {"refreshed", [](const Args& a) {
         return session(readRefreshAnswer(*Answer(a[0]), current("1", "CZ"), static_cast<ClientKind>(integer(a[1])), now));
     }},
    {"filled", [](const Args& a) {
         const Session before = current(a[1], a[2]);
         return session(readSessionsAnswer(Answer(a[0]).get(), before).value_or(before));
     }},
    // Lists
    {"tracks", [](const Args& a) { return entries(readTracks(Answer(a[0]).get())); }},
    {"albums", [](const Args& a) { return entries(readAlbums(Answer(a[0]).get())); }},
    {"artists", [](const Args& a) { return entries(readArtists(Answer(a[0]).get())); }},
    {"playlists", [](const Args& a) { return entries(readPlaylists(Answer(a[0]).get())); }},
    {"wrappedTracks", [](const Args& a) { return entries(readWrappedTracks(Answer(a[0]).get())); }},
    {"wrappedAlbums", [](const Args& a) { return entries(readWrappedAlbums(Answer(a[0]).get())); }},
    {"trackPage", [](const Args& a) { return page(readTrackPage(Answer(a[0]).get(), integer(a[1]) != 0)); }},
    {"albumPage", [](const Args& a) { return page(readAlbumPage(Answer(a[0]).get(), integer(a[1]) != 0)); }},
    {"playlistPage", [](const Args& a) { return page(readPlaylistPage(Answer(a[0]).get(), integer(a[1]) != 0)); }},
    {"folderPage", [](const Args& a) -> Value {
         const auto l = readFolderListing(Answer(a[0]).get());
         if (!l) return std::nullopt;
         std::vector<std::string> out = {show(l->cursor), show(l->malformedItemCount), show(l->playlistUuids)};
         for (const PlaylistFolder& f : l->folders) out.push_back(entry(f));
         return recorded::listed(out);
     }},
    {"isrcMatches", [](const Args& a) { return entries(readTracksWithIsrc(Answer(a[0]).get(), a[1].value_or(""))); }},
    {"dataIds", [](const Args& a) -> Value { return show(readDataIds(Answer(a[0]).get())); }},
    {"search", [](const Args& a) -> Value {
         const SearchResults r = readSearchResults(Answer(a[0]).get(), static_cast<SearchKinds>(integer(a[1])));
         std::vector<std::string> out = {show(std::int64_t(r.requested)), show(std::int64_t(r.present)), show(r.tracks.total),
                                         show(r.albums.total), show(r.artists.total), show(r.playlists.total)};
         out.push_back("-");
         append(out, r.tracks.items);
         out.push_back("-");
         append(out, r.albums.items);
         out.push_back("-");
         append(out, r.artists.items);
         out.push_back("-");
         append(out, r.playlists.items);
         return recorded::listed(out);
     }},
    {"searchUrl", [](const Args& a) -> Value {
         return searchUrl("https://example.org", a[0].value_or(""), static_cast<SearchKinds>(integer(a[1])), integer(a[2]), integer(a[3]));
     }},
    // Manifests
    {"manifest", [](const Args& a) {
         const ByteView data(reinterpret_cast<const std::uint8_t*>(a[0]->data()), a[0]->size());
         return manifest(parseManifest(base64(data), a[1]));
     }},
    {"encodedManifest", [](const Args& a) { return manifest(parseManifest(*a[0], a[1])); }},
    // SimPlaylist's source
    {"trackView", [](const Args& a) { return view(entityViewForTrack(readTrack(*Answer(a[0])).value_or(Track{}))); }},
    {"albumView", [](const Args& a) { return view(entityViewForAlbum(readAlbum(*Answer(a[0])).value_or(Album{}))); }},
    {"artistView", [](const Args& a) { return view(entityViewForArtist(readArtist(*Answer(a[0])).value_or(Artist{}))); }},
    {"playlistView", [](const Args& a) { return view(entityViewForPlaylist(readPlaylist(*Answer(a[0])).value_or(Playlist{}))); }},
    {"artwork", [](const Args& a) -> Value { return artworkUrl(a[0]); }},
    {"status", [](const Args& a) {
         Failure failure{.message = "Words", .timedOut = integer(a[2]) != 0};
         if (integer(a[0])) failure.code = static_cast<ErrorCode>(integer(a[1]));
         const auto s = sourceStatus(failure, integer(a[3]) != 0, static_cast<TidalRefresh>(integer(a[4])));
         return row(static_cast<std::int64_t>(s.status), s.message, s.shown);
     }},
    {"state", [](const Args& a) -> Value {
         return show(std::int64_t(sourceState(integer(a[0]) != 0, static_cast<TidalRefresh>(integer(a[1])))));
     }},
    {"total", [](const Args& a) -> Value {
         return show(std::int64_t(sourceTotal(integer(a[0]), static_cast<std::size_t>(integer(a[1])))));
     }},
    {"resolveMessage", [](const Args& a) -> Value { return resolveMessage(static_cast<ts_status>(integer(a[0]))); }},
    {"related", [](const Args& a) -> Value {
         std::string asked = "~";
         const auto ref = relatedRef(static_cast<ts_relation>(integer(a[0])), *a[1], [&](const std::string& id) -> Shared<Track> {
             asked = id;
             auto known = readTrack(*Answer(a[2]));
             return known ? std::make_shared<const Track>(*known) : nullptr;
         });
         return ref ? row(static_cast<std::int64_t>(ref->kind), ref->id, asked) : std::nullopt;
     }},
    {"relatedIds", [](const Args& a) {
         const std::string id = a[0].value_or("");
         return row(isNumericId(id), trackIdOfRadioId(id), isOfTrackId(id), trackIdOfOfTrackId(id));
     }},
    // Ids, counts and dates
    {"jsonId", [](const Args& a) -> Value {
         const Answer value(a[0]);
         if (!value.get()) return "(not JSON)";
         const std::string id = idOf(value.get());
         return id.empty() ? std::nullopt : Value(id);
     }},
    {"jsonCount", [](const Args& a) -> Value {
         const Answer value(a[0]);
         return value.get() ? show(countOf(value.get())) : "(not JSON)";
     }},
    {"updatedDate", [](const Args& a) {
         Json json = Json::object();
         json.set("uuid", Json::string("u"));
         if (a[0]) json.set("lastUpdated", Json::string(*a[0]));
         return seconds(readPlaylist(json)->lastUpdated);
     }},
    {"trackDateFrom", [](const Args& a) {
         Json album = Json::object(), json = Json::object();
         album.set("releaseDate", *Answer(a[0]));
         json.set("id", Json::integer(1));
         json.set("album", album);
         if (a[1]) json.set("releaseDate", *Answer(a[1]));
         if (a[2]) json.set("streamStartDate", *Answer(a[2]));
         return seconds(readTrack(json)->releaseDate);
     }},
};

std::string result(const recorded::Call& call) {
    try {
        return recorded::escaped(functions.at(call.function)(call.args));
    } catch (const std::invalid_argument&) {
        return "(raises NSInvalidArgumentException)";
    }
}

// Compares the calls whose function is above; the others are RecordedTextTests'.
void compare(const std::string& name, std::size_t count) {
    std::size_t compared = 0;
    for (const auto& call : recorded::read(std::string(JL_FIXTURES "/") + name + ".tsv")) {
        if (!functions.contains(call.function)) continue;
        ++compared;
        const std::string now = result(call);
        if (now != call.result) {
            std::printf("%s.tsv:%d %s\n  got      %s\n  recorded %s\n", name.c_str(), call.line, call.function.c_str(),
                        now.c_str(), call.result.c_str());
        }
        CHECK(now == call.result);
    }
    CHECK_EQ(compared, count);
}

}

TEST(answers) { compare("answers", 1349); }
TEST(manifests) { compare("manifests", 211); }
TEST(sourceViews) { compare("mapping", 203); }
TEST(idsAndCounts) { compare("numbers", 55); }
TEST(dates) { compare("dates", 60); }
