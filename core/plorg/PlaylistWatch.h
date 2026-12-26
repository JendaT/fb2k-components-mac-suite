//
//  PlaylistWatch.h
//  foo_plorg
//
//  What foobar2000 tells about its playlists and the player, for the tree and
//  its panels. Main thread only.
//

#pragma once

#include "plorg/PlaylistRoles.h"

#include <cstddef>
#include <map>
#include <memory>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(plorg)

struct PlaylistPlayer {
    virtual ~PlaylistPlayer() = default;
    virtual bool isPlaying() = 0;
    virtual std::optional<size_t> playlist() = 0;  // foobar2000 remembers it while stopped
};

class PlaylistWatch {
public:
    struct Services {
        PlaylistTree &tree;
        PlaylistRoles &roles;
        std::shared_ptr<PlaylistHost> playlists;
        std::shared_ptr<PlaylistIds> ids;
        std::shared_ptr<PlaylistPlayer> player;
        std::shared_ptr<Log> log;
        std::shared_ptr<Executor> executor;
    };
    explicit PlaylistWatch(Services services) : services_(std::move(services)) {}

    // Reads the names. To be called at the start: inside renamed() foobar2000
    // has the new name already, so the old one would be lost.
    void start();

    // Each is called by foobar2000's callback, while its change is made. What
    // it changes in the tree or tells comes in a later turn of the main thread:
    // foobar2000 forbids changing playlists inside of a callback.
    void playlistActivated(size_t index);
    void playlistCreated(size_t index, const std::string &name);
    void playlistRenamed(size_t index, const std::string &name);
    void playlistsRemoved(size_t before, size_t after);
    void trackStarted() { tellPlaying(true); }
    void playbackStopped() { tellPlaying(false); }  // not between two tracks, nor when foobar2000 quits

    // The active playlist, whatever activated it. The index can be out of date.
    ObserverList<size_t> activeChanged;
    // foobar2000's name of the playlist that is played, nothing if none is.
    ObserverList<const std::optional<std::string> &> playingChanged;

private:
    void tellPlaying(bool playing);
    void later(Task task);

    Services services_;
    std::map<Uuid, std::string> names_;
    LifeToken life_;
};

JL_COMPONENT_END
