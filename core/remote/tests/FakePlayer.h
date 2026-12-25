#pragma once

#include "common/Json.h"
#include "common/Numbers.h"
#include "remote/Player.h"
#include "remote/RemoteApi.h"
#include <cmath>
#include <vector>

JL_COMPONENT_BEGIN(remote)

// A player described by the "player" object of fixtures/replies.json. Strings that start with "hex:" are bytes, since
// JSON can't hold invalid UTF-8; "nan", "inf" and "-inf" are numbers.
class FakePlayer final : public Player {
public:
    explicit FakePlayer(Json scene) : scene_(std::move(scene)) {}

    std::vector<std::string> calls;

    void playOrPause() override {
        calls.push_back("playOrPause");
        if (!isPlaying()) set("playing", true);
        else set("paused", !isPaused());
    }
    void playOrUnpause() override { calls.push_back("playOrUnpause"); set("playing", true); set("paused", false); }
    void pause() override { calls.push_back("pause"); if (isPlaying()) set("paused", true); }
    void stop() override { calls.push_back("stop"); set("playing", false); set("paused", false); }
    void next() override { calls.push_back("next"); }
    void previous() override { calls.push_back("previous"); }
    void toggleMute() override { calls.push_back("toggleMute"); set("muted", !isMuted()); }
    void volumeUp() override { calls.push_back("volumeUp"); scene_.set("volume", Json::number(volume() + 1)); }
    void volumeDown() override { calls.push_back("volumeDown"); scene_.set("volume", Json::number(volume() - 1)); }
    void setVolume(double db) override {
        const float given = static_cast<float>(db);   // As the SDK takes it
        calls.push_back("setVolume " + num::fixed(given, 6));
        scene_.set("volume", Json::number(given));
    }
    void seek(double seconds) override {
        calls.push_back("seek " + num::fixed(seconds, 6));
        scene_.set("position", Json::number(seconds));
    }
    void playItem(std::size_t playlist, std::size_t item) override {
        calls.push_back("playItem " + std::to_string(playlist) + " " + std::to_string(item));
        set("playing", true);
        scene_.set("playingPlaylist", Json::integer(static_cast<std::int64_t>(playlist)));
        scene_.set("playingItem", Json::integer(static_cast<std::int64_t>(item)));
    }

    bool isPlaying() override { return flag(scene_, "playing"); }
    bool isPaused() override { return flag(scene_, "paused"); }
    double volume() override { return static_cast<float>(number(scene_, "volume")); }   // As the SDK gives it
    bool isMuted() override { return flag(scene_, "muted"); }
    bool deviceControlsVolume() override { return flag(scene_, "deviceVolume"); }
    bool canSeek() override { return flag(scene_, "canSeek"); }
    double length() override { return number(scene_, "length"); }
    NowPlaying nowPlaying() override { return {text(scene_), number(scene_, "position"), length(), canSeek()}; }

    std::size_t playlistCount() override { return lists().size(); }
    std::string playlistName(std::size_t playlist) override { return bytes(lists().at(playlist), "name"); }
    std::size_t itemCount(std::size_t playlist) override { return items(playlist).size(); }
    std::size_t activePlaylist() override { return index("active"); }
    PlaylistPosition playingItem() override {
        PlaylistPosition at{index("playingPlaylist"), index("playingItem")};
        return at.playlist == kNoIndex ? PlaylistPosition{} : at;
    }
    PlaylistItem item(std::size_t playlist, std::size_t item) override {
        const Json& row = items(playlist).at(item);
        return {text(row), hasTrack(playlist, item) ? number(row, "length") : 0, itemKeyAt(playlist, item)};
    }
    std::optional<std::uint64_t> itemKeyAt(std::size_t playlist, std::size_t item) override {
        if (!hasTrack(playlist, item)) return std::nullopt;
        return itemKey(path(playlist, item), subsong(playlist, item));
    }

    bool hasTrack(std::size_t playlist, std::size_t item) {
        return playlist < playlistCount() && item < itemCount(playlist) && items(playlist)[item].find("path");
    }
    std::string path(std::size_t playlist, std::size_t item) { return bytes(items(playlist).at(item), "path"); }
    std::uint32_t subsong(std::size_t playlist, std::size_t item) {
        return static_cast<std::uint32_t>(items(playlist).at(item).intOr("subsong", 0));
    }

private:
    static TrackText text(const Json& from) { return {bytes(from, "title"), bytes(from, "artist"), bytes(from, "album")}; }
    static bool flag(const Json& from, const char* key) {
        const Json* v = from.find(key);
        return v && v->asBool().value_or(false);
    }
    static double number(const Json& from, const char* key) {
        const Json* v = from.find(key);
        if (!v) return 0;
        if (const std::string* word = v->asString()) return *word == "nan" ? NAN : *word == "inf" ? INFINITY : -INFINITY;
        return v->asDouble().value_or(0);
    }
    static std::string bytes(const Json& from, const char* key) {
        const std::string s = from.stringOr(key);
        if (!s.starts_with("hex:")) return s;
        std::string out;
        for (std::size_t i = 4; i + 1 < s.size(); i += 2) out += static_cast<char>(digit(s[i]) * 16 + digit(s[i + 1]));
        return out;
    }
    static int digit(char c) { return c <= '9' ? c - '0' : c - 'a' + 10; }
    std::size_t index(const char* key) {
        const std::int64_t v = scene_.intOr(key, -1);
        return v < 0 ? kNoIndex : static_cast<std::size_t>(v);
    }
    const Json::Array& lists() { return arrayOf(scene_, "playlists"); }
    const Json::Array& items(std::size_t playlist) { return arrayOf(lists().at(playlist), "items"); }
    static const Json::Array& arrayOf(const Json& from, const char* key) {
        static const Json::Array none;
        const Json* v = from.find(key);
        return v && v->asArray() ? *v->asArray() : none;
    }
    void set(const char* key, bool v) { scene_.set(key, Json::boolean(v)); }

    Json scene_;
};

JL_COMPONENT_END
