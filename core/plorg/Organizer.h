//
//  Organizer.h
//  foo_plorg
//
//  What the organizer's panel works with: the shared tree, foobar2000's
//  playlists and their tracks, and the platform. Main thread only.
//

#pragma once

#include "common/DateTime.h"
#include "common/Files.h"
#include "common/Input.h"
#include "common/Log.h"
#include "common/Path.h"
#include "plorg/PlaylistTree.h"

#include <cstddef>
#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct TrackPlace {
    std::string location;  // foobar2000's: a path, or "file://" and a path
    uint32_t subsong = 0;
};

// Indexes are those of foobar2000's playlists. What it throws goes through.
struct OrganizerHost : PlaylistHost {
    virtual std::optional<size_t> create(const std::string &name) = 0;  // at the end; nothing: refused
    virtual void remove(size_t index) = 0;
    virtual std::optional<size_t> active() = 0;
    virtual std::optional<size_t> playing() = 0;  // nothing while stopped
    virtual void activate(size_t index) = 0;
    virtual size_t trackCount(size_t index) = 0;

    // Each path as it is stored: through the link when that option is on.
    virtual std::vector<std::string> stored(const std::vector<std::string> &paths) = 0;
    // As they are, without a look at the files. How many were added.
    virtual size_t addTracks(size_t index, size_t position, const std::vector<TrackPlace> &tracks, bool select) = 0;
    // Through foobar2000's import, which goes on after this has returned, to the start of the playlist. No filter.
    virtual void importTracks(size_t index, const std::string &name, const std::vector<std::string> &paths) = 0;
    // The same with the user's filter, to the end of the playlist that then has the name. False: nothing to import.
    virtual bool importDropped(const std::string &name, const std::vector<std::string> &paths) = 0;
    // Copies tracks to the end, and selects them. How many.
    virtual size_t copyTracks(size_t from, const std::vector<size_t> &rows, size_t to) = 0;
};

struct Organizer {
    PlaylistTree &tree;
    std::shared_ptr<OrganizerHost> playlists;
    std::shared_ptr<SettingsStore> settings;
    std::shared_ptr<Files> files;
    std::shared_ptr<Log> log;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<LocalCalendar> calendar;
    std::shared_ptr<Prompts> prompts;
    MakeNode make = makeNode;  // the tree's
    std::string profile;  // foobar2000's folder
    path::Style style = path::kNative;

    bool encodingEnabled() const;
    std::optional<size_t> find(const NodePtr &playlist) const;  // the playlist of a node
    std::string in(const std::string &folder, std::string_view name) const { return path::join(folder, name, style); }
    // UTF-8 without the byte order mark at its start; an error also if it is something else.
    Result<std::string> text(const std::string &path) const;
    bool exists(const std::string &path) const { return static_cast<bool>(files->stat(path)); }
    Status save(const std::string &path, std::string_view text) const;
    void note(const std::string &line) const { log->line(line); }
};

// The name to show and to edit. One that still has its path in it, from an old
// import, shows without; doubled guillemets stay doubled.
std::string leafName(const PlaylistNode &node);

// Outermost first.
std::vector<PlaylistNode *> foldersAbove(const PlaylistNode &node);

JL_COMPONENT_END
