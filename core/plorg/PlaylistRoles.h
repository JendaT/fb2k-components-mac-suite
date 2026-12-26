//
//  PlaylistRoles.h
//  foo_plorg
//
//  The two playlists SimPlaylist's Browsing owns, Browser and Now Playing (the
//  play router's owner keys, common/PlayRouterCore.h). The tree marks them with
//  a badge. Only while Browsing is on (jl.browsing.enabled = 1): with it off
//  they are ordinary playlists. Main thread only.
//

#pragma once

#include "common/Codec.h"
#include "common/Executor.h"
#include "common/Log.h"
#include "common/Settings.h"
#include "plorg/PlaylistTree.h"
#include "plorg/TreeRow.h"

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// Playlists by what stays the same when they move or get another name. A
// foobar2000 that has no ids gives none.
struct PlaylistIds {
    virtual ~PlaylistIds() = default;
    virtual bool available() = 0;
    virtual std::optional<Uuid> at(size_t index) = 0;
    virtual std::optional<size_t> find(const Uuid &id) = 0;
};

class PlaylistRoles {
public:
    struct Services {
        PlaylistTree &tree;
        std::shared_ptr<PlaylistHost> playlists;
        std::shared_ptr<PlaylistIds> ids;
        std::shared_ptr<SettingsStore> settings;
        std::shared_ptr<Log> log;
        std::shared_ptr<Executor> executor;
    };
    explicit PlaylistRoles(Services services) : services_(std::move(services)) {}

    // To be called, on any thread, when one of keys() has changed.
    static std::vector<std::string> keys();
    Task keyChanged();
    void stop() { life_.renew(); }  // a change that was told before does nothing any more

    ObserverList<> changed;  // the mode or an owner

    // foobar2000's name of the playlist -> its role.
    std::map<std::string, PlaylistRole> byName();

    // Puts Browser, then Now Playing, at the top of the tree the first time the
    // organizer sees each playlist while it sits at the root; from then on it
    // stays where the user puts it. To be called at the start and when the tree
    // gains a playlist.
    void place();

private:
    bool browsing();
    std::optional<std::string> owned(const std::string &key, std::optional<Uuid> &id);
    void placeAll();

    Services services_;
    LifeToken life_;
};

JL_COMPONENT_END
