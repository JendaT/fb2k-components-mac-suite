//
//  StrawberryPreview.h
//  foo_plorg
//
//  The sheet with Strawberry's playlists in their folders, before the ticked
//  ones are imported.
//

#pragma once

#include "common/Files.h"
#include "common/Geometry.h"
#include "plorg/PlayerDatabases.h"
#include "plorg/PlaylistTree.h"

#include <cstdint>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

namespace strawberry_sheet {

inline constexpr Size kSize = {500, 450}, kMinSize = {400, 350};
// In a window of kSize, from its top left. The list grows with the window, what is below it stays at the bottom, and
// the last two at the right.
inline constexpr Rect kToggleFrame = {20, 16, 100, 24}, kListFrame = {20, 50, 460, 340}, kStatusFrame = {20, 400, 300, 20};
inline constexpr Rect kCancelFrame = {310, 403, 90, 32}, kImportFrame = {405, 403, 90, 32};
inline constexpr const char *kTitle = "Import from Strawberry";
inline constexpr const char *kSelectAll = "Select All", *kDeselectAll = "Deselect All";
inline constexpr const char *kCancel = "Cancel", *kImport = "Import";
inline constexpr const char *kFolder = "Folder", *kPlaylist = "Playlist";  // of the icons, for a screen reader
// The list: a tick, the name in the tree, the number of tracks
inline constexpr double kTickWidth = 24, kCountWidth = 50, kCountMaxWidth = 80, kIndent = 16, kRowHeight = 20;
inline constexpr double kIconSize = 16, kIconGap = 4;  // before the name

} // namespace strawberry_sheet

struct StrawberryItem {
    enum class Tick { Off, Some, On };

    std::string name;
    bool isFolder = false;
    std::vector<std::unique_ptr<StrawberryItem>> children;  // of a folder, which has at least one
    FoundPlaylist playlist;                                 // the other kind
    bool ticked = true;

    Tick tick() const;
    std::string count() const;  // of the tracks in it, empty for none
    int64_t tracks() const;
    void setTicked(bool on);    // all that is in it
};

// Main thread only.
class StrawberryPreview {
public:
    struct Services {
        std::shared_ptr<PlaylistHost> playlists;
        std::shared_ptr<Files> files;
        std::shared_ptr<Log> log;
        path::Style style = path::kNative;
    };
    explicit StrawberryPreview(Services services) : services_(std::move(services)) {}

    // Once, when the sheet is open. All playlists that foobar2000 lacks are ticked then.
    void load(const std::string &file);
    void read(Database &db);  // the same, from one that is open

    // All folders are open at first. The items stay until this goes.
    const std::vector<std::unique_ptr<StrawberryItem>> &top() const { return top_; }
    const std::string &status() const { return status_; }
    bool canImport() const { return canImport_; }
    const char *toggleTitle() const { return toggleTitle_; }

    void click(StrawberryItem &item);  // its tick. A folder with only some ticked gets all
    void toggleAll();
    std::vector<FoundPlaylist> chosen() const;
    void cancelled() const;

private:
    std::set<std::string> existing() const;
    void add(FoundPlaylist playlist, std::map<std::string, StrawberryItem *> &folders);
    bool allTicked() const;
    void changed();
    void failed(const char *status);

    Services services_;
    std::vector<std::unique_ptr<StrawberryItem>> top_;
    std::vector<StrawberryItem *> playlists_;  // in Strawberry's order
    std::string status_ = "Loading...";
    bool canImport_ = true;
    const char *toggleTitle_ = strawberry_sheet::kSelectAll;
};

JL_COMPONENT_END
