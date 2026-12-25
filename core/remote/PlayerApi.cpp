//
//  PlayerApi.cpp
//

#include "remote/PlayerApi.h"

#include "common/Json.h"
#include "common/Text.h"
#include <cmath>
#include <cstdint>
#include <utility>

JL_COMPONENT_BEGIN(remote)

namespace {

// Two decimals is finer than any step the UI offers, and exact in the text:
// "-0.92", not "-0.92000000000000004".
Json rounded(double v) {
    return Json::decimal(std::isfinite(v) ? v : 0.0, 2);
}

Json index(std::size_t v) {
    return Json::integer(static_cast<std::int64_t>(v));
}

// -1 stands for "none".
Json indexOrNone(std::size_t v) {
    return v == kNoIndex ? Json::integer(-1) : index(v);
}

Json string(const std::string& s) {
    return Json::string(replyText(s));
}

Response jsonResponse(const Json& value) {
    Response r;
    r.contentType = "application/json; charset=utf-8";
    r.headers.push_back({"Cache-Control", "no-store"});
    r.body = writeJson(value);
    return r;
}

Response stateResponse(Player& player) {
    const bool playing = player.isPlaying();

    Json state = Json::object();
    state.set("state", Json::string(!playing ? "stopped" : player.isPaused() ? "paused" : "playing"));
    state.set("volumeDb", rounded(player.volume()));
    state.set("muted", Json::boolean(player.isMuted()));
    state.set("customVolume", Json::boolean(player.deviceControlsVolume()));

    Json track;
    if (playing) {
        const NowPlaying now = player.nowPlaying();
        track = Json::object();
        track.set("title", string(now.text.title));
        track.set("artist", string(now.text.artist));
        track.set("album", string(now.text.album));
        track.set("position", rounded(now.position));
        track.set("length", rounded(now.length));
        track.set("canSeek", Json::boolean(now.canSeek));
    }
    state.set("track", std::move(track));

    const PlaylistPosition at = player.playingItem();
    Json place;
    if (at.playlist != kNoIndex) {
        place = Json::object();
        place.set("playlist", index(at.playlist));
        place.set("item", indexOrNone(at.item));
    }
    state.set("playing", std::move(place));
    return jsonResponse(state);
}

Response playlistsResponse(Player& player) {
    Json lists = Json::array();
    const std::size_t count = player.playlistCount();
    for (std::size_t i = 0; i < count; ++i) {
        Json list = Json::object();
        list.set("name", string(player.playlistName(i)));
        list.set("count", index(player.itemCount(i)));
        lists.push(std::move(list));
    }

    Json reply = Json::object();
    reply.set("playlists", std::move(lists));
    reply.set("active", indexOrNone(player.activePlaylist()));
    reply.set("playing", indexOrNone(player.playingItem().playlist));
    return jsonResponse(reply);
}

Response playlistItemsResponse(const Request& request, Player& player) {
    const ItemsQuery q = parseItemsQuery(parseQuery(request.query));
    if (!q.valid) return textResponse(400, "playlist_items needs ?playlist=<index>");
    if (q.playlist >= player.playlistCount()) return textResponse(404, "no such playlist");

    const std::size_t total = player.itemCount(q.playlist);
    const PageRange range = pageRange(total, q.offset, q.limit);

    Json items = Json::array();
    for (std::size_t i = range.begin; i < range.end; ++i) {
        const PlaylistItem track = player.item(q.playlist, i);
        Json item = Json::object();
        item.set("title", string(track.text.title));
        item.set("artist", string(track.text.artist));
        item.set("album", string(track.text.album));
        item.set("length", rounded(track.length > 0 ? track.length : 0));
        item.set("key", Json::string(track.key ? formatItemKey(*track.key) : std::string()));
        items.push(std::move(item));
    }

    const PlaylistPosition at = player.playingItem();
    Json reply = Json::object();
    reply.set("playlist", index(q.playlist));
    reply.set("name", string(player.playlistName(q.playlist)));
    reply.set("total", index(total));
    reply.set("offset", index(range.begin));
    reply.set("items", std::move(items));
    reply.set("playingItem", at.playlist == q.playlist ? indexOrNone(at.item) : Json::integer(-1));
    return jsonResponse(reply);
}

// When the track at that position is not the one the client saw (its key
// differs), the answer is 409, never a different track.
Response playItem(const Request& request, Player& player) {
    const ItemRef ref = parseItemRef(parseQuery(request.query));
    if (!ref.valid) return textResponse(400, "play_item needs ?playlist=<index>&item=<index>&key=<key>");

    if (ref.playlist >= player.playlistCount()) return textResponse(409, "playlists changed");
    if (ref.item >= player.itemCount(ref.playlist) || player.itemKeyAt(ref.playlist, ref.item) != ref.key) {
        return textResponse(409, "playlist changed");
    }

    player.playItem(ref.playlist, ref.item);
    return stateResponse(player);
}

} // namespace

Response execute(Route route, const Request& request, Player& player) {
    switch (route) {
        case Route::State:
        case Route::Index:
            break;
        case Route::PlayPause: player.playOrPause(); break;
        case Route::Play:      player.playOrUnpause(); break;
        case Route::Pause:     player.pause(); break;
        case Route::Stop:      player.stop(); break;
        case Route::Next:      player.next(); break;
        case Route::Previous:  player.previous(); break;
        case Route::Mute:      player.toggleMute(); break;

        case Route::Playlists:     return playlistsResponse(player);
        case Route::PlaylistItems: return playlistItemsResponse(request, player);
        case Route::PlayItem:      return playItem(request, player);

        case Route::Volume: {
            const VolumeCommand cmd = parseVolumeCommand(parseQuery(request.query));
            if (!cmd.valid) return textResponse(400, "volume needs ?db= or ?delta=");
            if (player.deviceControlsVolume()) {
                // The device has units of its own: steps only.
                if (!cmd.relative) return textResponse(400, "this output device only supports volume steps");
                if (cmd.value > 0) player.volumeUp();
                else if (cmd.value < 0) player.volumeDown();
            } else {
                player.setVolume(resolveVolume(player.volume(), cmd));
            }
            break;
        }

        case Route::Seek: {
            double seconds = 0;
            if (!parseSeekPosition(parseQuery(request.query), seconds)) {
                return textResponse(400, "seek needs ?position=<seconds>");
            }
            if (player.isPlaying() && player.canSeek()) {
                player.seek(clampSeekPosition(seconds, player.length()));
            }
            break;
        }
    }

    // Commands answer with the resulting state so the UI updates without
    // waiting for its next poll.
    return stateResponse(player);
}

std::string replyText(std::string_view s) {
    std::string out(s);
    if (!text::isValidUtf8(out)) {
        out.clear();
        for (std::size_t i = 0; i < s.size();) {
            const auto lead = static_cast<unsigned char>(s[i]);
            const std::size_t length = lead < 0xC0 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
            out += lead == 0xA9 ? std::string_view("\xEF\xBF\xBD") : s.substr(i, length);
            i += length;
        }
        if (!text::isValidUtf8(out)) return {};
    }
    if (out.starts_with("\xEF\xBB\xBF")) out.erase(0, 3);
    return out;
}

JL_COMPONENT_END
