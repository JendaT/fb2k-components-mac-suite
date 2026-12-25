//
//  PlaylistTree.h
//  foo_plorg
//
//  The organizer's tree: kept in a file, and in step with foobar2000's
//  playlists. All panels share one. Main thread only.
//

#pragma once

#include "common/Executor.h"
#include "common/Log.h"
#include "common/Settings.h"
#include "plorg/PlaylistNode.h"

#include <cstddef>
#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(plorg)

// foobar2000's playlists. What it throws goes through the tree to the caller,
// except in the migrations and the repair, which log it.
struct PlaylistHost {
    virtual ~PlaylistHost() = default;
    virtual size_t count() = 0;
    virtual std::string name(size_t index) = 0;
    virtual std::optional<size_t> find(const std::string &name) = 0;
    virtual bool rename(size_t index, const std::string &name) = 0;
};

struct TreeFile {
    virtual ~TreeFile() = default;
    virtual std::string path() = 0;  // for the log
    // The bytes as they are, nothing if the file can't be read. The tree decodes
    // them: a byte order mark is dropped, a file that isn't UTF-8 is unusable.
    virtual std::optional<std::string> load() = 0;
    virtual void save(const std::string &text) = 0;  // logs a failure itself
};

struct TreeChange {
    enum class Kind { Reload, Insert, Remove, Update, Move };
    Kind kind = Kind::Reload;
    NodePtr node;
    int64_t index = -1;  // -1: not known
};

class PlaylistTree {
public:
    struct Services {
        std::shared_ptr<PlaylistHost> playlists;
        std::shared_ptr<TreeFile> file;
        std::shared_ptr<SettingsStore> settings;
        std::shared_ptr<Log> log;
        std::shared_ptr<Executor> executor;
        MakeNode make = makeNode;
    };
    explicit PlaylistTree(Services services);

    // Told on the main thread, after the call that made the change.
    ObserverList<const TreeChange &> changed;

    std::string nodeFormat;  // title format pattern
    // Goes up with each batch of renames, also with those of a panel.
    uint64_t migrationGeneration = 0;

    const Nodes &roots() const { return roots_; }

    // Each saves the tree and tells the change.
    void addRoot(const NodePtr &node);
    void insertRoot(const NodePtr &node, int64_t index);  // corrects the index
    void removeRoot(const NodePtr &node);
    void move(const NodePtr &node, const NodePtr &newParent, int64_t index);  // no parent: to the top
    // Neither saves nor tells: for a caller that adds many and then does.
    void appendRoot(const NodePtr &node);

    NodePtr findPlaylistNamed(std::string_view name) const;
    NodePtr findFolder(std::span<const std::string> components) const;
    NodePtr findFolderAtPath(std::string_view path) const;  // "Folder/Subfolder"

    // The foobar2000 name of a playlist: path-encoded if that setting is on.
    // Nothing for a folder.
    std::optional<std::string> foobarName(const PlaylistNode &node) const;
    // A name with a path is always looked up by it: playlists may still have
    // one from the time when the setting was on.
    NodePtr findPlaylistForFoobarName(std::string_view foobarName) const;

    // Rename foobar2000's playlists after the setting was changed.
    void migrateToEncodedNames();
    void migrateFromEncodedNames();
    // How many playlists would share a name with another one without paths.
    int64_t countCollisions() const;
    // Once per setup: names that an old version encoded twice.
    void repairCorruptedNames();

    // Every rename by the organizer goes through here, so that the callback for
    // renamed playlists can tell it from others. False if refused.
    bool renamePlaylist(size_t index, const std::string &name);
    bool ownRenameInProgress() const { return ownRenames_ > 0; }

    // What happened to foobar2000's playlists outside the organizer.
    void playlistCreated(const std::string &name);  // neither saves nor tells
    void playlistRenamed(const std::string &oldName, const std::string &newName);
    void playlistDeleted(const std::string &name);
    void sync();  // adds the playlists that are missing

    void load();  // the file, else the tree of an old version, else foobar2000's playlists
    void save();
    std::string text() const;

private:
    bool encodingEnabled() const;
    bool parse(std::string_view text);
    bool loadOld();
    void createDefault();
    bool isTracked(const std::string &foobarName) const;
    void addPlaylist(const std::string &foobarName);
    void relocateEncodedNodes();
    std::optional<std::string> playlistName(size_t index) const;
    std::string uniqueName(const std::string &name) const;
    void migrateTo(Nodes nodes);
    void migrateFrom(Nodes nodes);
    int64_t repair(Nodes nodes);
    void tell(TreeChange change);
    void log(const std::string &line) const { services_.log->line(line); }

    Services services_;
    Nodes roots_;
    int ownRenames_ = 0;
    bool repairTried_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
