//
//  Player.h
//
//  What the remote reads from foobar2000 and asks it to do.
//

#pragma once

#include "common/Base.h"
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(remote)

constexpr std::size_t kNoIndex = SIZE_MAX;     // "none" for playlists and items, as in the SDK

struct PlaylistPosition {
    std::size_t playlist = kNoIndex;
    std::size_t item = kNoIndex;
};

struct TrackText {
    std::string title;                         // Falls back to the file name
    std::string artist, album;
};

struct NowPlaying {
    TrackText text;
    double position = 0, length = 0;           // Seconds
    bool canSeek = false;
};

struct PlaylistItem {
    TrackText text;
    double length = 0;                         // Seconds; 0 or less: unknown
    std::optional<std::uint64_t> key;          // itemKey() of the track; none without a track behind the row
};

// Main thread only, as the SDK's playback and playlist calls. Volumes are in dB, but in units of its own while
// an output device controls the volume.
struct Player {
    virtual ~Player() = default;

    virtual void playOrPause() = 0;            // Starts playback when stopped
    virtual void playOrUnpause() = 0;
    virtual void pause() = 0;
    virtual void stop() = 0;
    virtual void next() = 0;
    virtual void previous() = 0;
    virtual void toggleMute() = 0;
    virtual void volumeUp() = 0;
    virtual void volumeDown() = 0;
    virtual void setVolume(double db) = 0;
    virtual void seek(double seconds) = 0;
    virtual void playItem(std::size_t playlist, std::size_t item) = 0;   // As a double-click in the playlist

    virtual bool isPlaying() = 0;              // Also while paused
    virtual bool isPaused() = 0;
    virtual double volume() = 0;
    virtual bool isMuted() = 0;
    virtual bool deviceControlsVolume() = 0;
    virtual bool canSeek() = 0;
    virtual double length() = 0;               // Of the playing track
    virtual NowPlaying nowPlaying() = 0;

    virtual std::size_t playlistCount() = 0;
    virtual std::string playlistName(std::size_t playlist) = 0;
    virtual std::size_t itemCount(std::size_t playlist) = 0;
    virtual std::size_t activePlaylist() = 0;
    virtual PlaylistPosition playingItem() = 0;
    virtual PlaylistItem item(std::size_t playlist, std::size_t item) = 0;
    virtual std::optional<std::uint64_t> itemKeyAt(std::size_t playlist, std::size_t item) = 0;
};

JL_COMPONENT_END
