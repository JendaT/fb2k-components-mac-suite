#pragma once
#include "scrobble/LastFmReply.h"
#include "scrobble/RecentPlay.h"
#include "common/Numbers.h"
#include "common/Url.h"
// Everything the parsers read from a reply, as in fixtures/lastfm_parsed.txt: name, what was read, the values.
// "-" is none, "!" a value that no caller could use, and texts start with "'".
using Fields = std::vector<std::string>;
namespace reply_lines {
using namespace jl;
using namespace jl::scrobble;

inline std::string shown(const std::optional<std::string>& s) {
    if (!s) return "-";
    std::string out = "'";
    for (const char c : *s) out += c == '\\' ? "\\\\" : c == '\t' ? "\\t" : c == '\n' ? "\\n" : std::string(1, c);
    return out;
}
inline std::string number(std::int64_t v) { return std::to_string(v); }
// The recorded links went through NSURL.
inline std::string link(const std::string& s) { return s.empty() ? "-" : shown(url::cleanLikeNSURL(s)); }

struct Lines {
    std::string name;
    std::vector<Fields> all;
    void add(const char* what, Fields values) {
        values.insert(values.begin(), {name, what});
        all.push_back(std::move(values));
    }
};

inline void describe(Lines& out, std::string_view body) {
    using LastFmReply::Reply;
    const Reply r = LastFmReply::decode(body);
    if (r.kind == Reply::Kind::NotJson) return out.add("reply", {"not json"});
    if (r.kind == Reply::Kind::NotAnObject) return out.add("reply", {"not an object"});
    if (r.kind == Reply::Kind::ApiError) out.add("reply", {"error", number(r.errorCode), shown(r.message)});
    else out.add("reply", {"answer"});

    const Json& json = r.json;
    const auto counts = LastFmReply::scrobbleCounts(json);
    out.add("scrobble", counts ? Fields{number(counts->accepted), number(counts->ignored)} : Fields{"-"});
    out.add("nowplaying", {number(LastFmReply::confirmsNowPlaying(json))});
    out.add("token", {shown(LastFmReply::token(json))});
    out.add("username", {shown(LastFmReply::username(json))});
    out.add("userimage", {link(LastFmReply::userImageUrl(json))});
    out.add("albumimage", {link(LastFmReply::albumImageUrl(json))});
    const auto info = LastFmReply::trackInfo(json);
    out.add("trackinfo", {shown(info.albumName), link(info.imageUrl)});
    if (const auto s = LastFmReply::session(json)) {
        out.add("session", {shown(s->key), shown(s->username), number(s->isSubscriber), number(s->isValid())});
    } else {
        out.add("session", {"-"});
    }
    out.add("pages", {number(LastFmReply::totalPages(json)), number(LastFmReply::totalTracks(json))});
    const Json::Array tracks = LastFmReply::recentTracks(json);
    out.add("actual", {std::to_string(tracks.size()), number(LastFmReply::containsActualScrobbles(tracks))});
    for (const Json& track : tracks) {
        const auto t = recentPlayFrom(track);
        if (!t) {
            out.add("recent", {"-"});
            continue;
        }
        out.add("recent", {shown(t->name), shown(t->artist), shown(t->albumName), link(t->imageUrl), link(t->pageUrl),
                           t->playedAt ? num::fixed(unixSeconds(*t->playedAt), 1) : "-", number(t->isNowPlaying)});
    }
    const auto chart = [&](const char* root, const char* item, bool asArtists) {
        for (const ChartItem& a : LastFmReply::topItems(json, root, item, asArtists)) {
            out.add(root, {shown(a.name), shown(a.artist), number(a.playcount), number(a.rank), link(a.imageUrl),
                           link(a.pageUrl), shown(a.musicBrainzId), shown(a.albumName)});
        }
    };
    chart("topalbums", "album", false);
    chart("topartists", "artist", true);
    chart("toptracks", "track", false);
}

// A recorded "!" stands for the field and, where nothing follows it, for the rest of the line.
inline bool same(const Fields& expected, const Fields& got) {
    if (expected.size() == 3 && expected[2] == "!") return got.size() > 2 && got[0] == expected[0] && got[1] == expected[1];
    if (expected.size() != got.size()) return false;
    for (std::size_t i = 0; i < got.size(); i++) {
        if (expected[i] != "!" && expected[i] != got[i]) return false;
    }
    return true;
}
}
