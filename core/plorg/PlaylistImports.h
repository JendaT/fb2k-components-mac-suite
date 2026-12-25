//
//  PlaylistImports.h
//  foo_plorg
//
//  Playlists from elsewhere, put into the tree and made in foobar2000: an
//  exported tree, other players, the old foo_plorg, and foobar2000's own ones
//  that the tree lacks. While one runs the view must not read the tree, and it
//  shows it again afterwards. Each saves the tree.
//

#pragma once

#include "plorg/OldOrganizer.h"
#include "plorg/Organizer.h"
#include "plorg/PlayerDatabases.h"

#include <cstdint>
#include <functional>
#include <map>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

class PlaylistImports {
public:
    explicit PlaylistImports(Organizer &o) : o_(o) {}

    // Where they go, null for the top of the tree. Those of an exported tree, DeaDBeeF and Vox: into the selected
    // folder, or the one that the selected playlist is in.
    static PlaylistNode *folderFor(const NodePtr &selected);
    // Those of Strawberry and the old foo_plorg: only into a folder that is selected itself.
    static NodePtr selectedFolder(const NodePtr &selected);

    // Into the selected folder, behind the selected playlist, or at the end. The
    // tracks aren't in the file. False: nothing changed.
    bool importTree(const std::string &file, const NodePtr &selected);

    // foobar2000's playlists that the tree lacks, at its end.
    void addMissing();

    // False: there is no such file, and the user is told.
    bool hasStrawberry(const std::string &database) const;
    void importStrawberry(const std::vector<FoundPlaylist> &found, PlaylistNode *folder);

    // folder: DeaDBeeF's. shown: the same as the user knows it. False: it isn't there, and the user is told.
    bool importDeadbeef(const std::string &folder, const std::string &shown, PlaylistNode *into);

    // False: nothing was imported. That the file isn't there is told to the user, other reasons only to the log.
    bool importVox(const std::string &database, PlaylistNode *into);

    // The folder with the playlists of a theme file that the user chose.
    std::string oldPlaylists(const std::string &theme) const;
    // playlists: that folder. The user is told at the end how many tracks were missing.
    void importOldOrganizer(const std::string &theme, const std::string &playlists, const FolderMapping &mapping, PlaylistNode *folder);
    void oldOrganizerCancelled() const;  // in the window for the folders

private:
    struct Summary {
        int64_t playlists = 0, added = 0, found = 0, missing = 0;
        std::map<std::string, int64_t> missingIn;
        std::string text() const;
    };
    // One of a player that has no folders. Left out if foobar2000 has one of the
    // name. The tracks are only asked for when they are needed.
    struct Count {
        int64_t playlists = 0, tracks = 0;
    };
    void addPlain(const std::string &name, const std::function<std::vector<std::string>()> &tracks, PlaylistNode *folder, Count &count);
    void add(const NodePtr &node, PlaylistNode *folder);
    void warn(const std::string &title, const std::string &message) const;
    PlaylistNode *folderAt(std::string_view path, PlaylistNode *base);
    std::string uniqueName(const std::string &name) const;
    std::map<std::string, std::string> idsByName(const std::string &playlists) const;
    int64_t importOldTree(ByteView theme, const std::string &playlists, const FolderMapping &mapping, PlaylistNode *folder, Summary &summary);
    int64_t addOldTracks(const std::string &file, size_t index, const std::string &name, const FolderMapping &mapping, Summary &summary);
    void tell(const Summary &summary) const;

    Organizer &o_;
};

JL_COMPONENT_END
