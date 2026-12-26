//
//  DriveScan.h
//  foo_plorg
//
//  Before playlists of foobar2000 on Windows are imported: the drives and
//  shares their tracks are on, each to be given a folder here.
//

#pragma once

#include "common/Executor.h"
#include "common/Files.h"
#include "common/Geometry.h"
#include "common/Path.h"
#include "plorg/OldOrganizer.h"

#include <cstddef>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// "A:", "\\server\share" or "//server/share" of a line in a .fplite file. Nothing for other locations.
std::optional<std::string> driveOf(std::string_view line);
// The folder offered for a drive, and the one for the rest, see FolderMapping. Empty on Windows: tracks stay on the drive
// they are on.
std::string suggestedFolder(const std::string &drive, path::Style style = path::kNative);
std::string defaultMusicFolder(path::Style style = path::kNative);

namespace drive_window {

inline constexpr Size kSize = {500, 400};
inline constexpr const char *kTitle = "Import Path Mapping";
inline constexpr const char *kHeading = "Scanning playlists for path mappings...";
inline constexpr const char *kDrives = "Drive Mappings:";
inline constexpr const char *kChoose = "...";
inline constexpr const char *kStop = "Stop Scan", *kRescan = "Rescan", *kCancel = "Cancel", *kImport = "Import";
std::string driveLabel(const std::string &drive);
std::string chooseMessage(const std::string &drive);
const char *folderPrompt(path::Style style = path::kNative);   // in an empty field
const char *defaultLabel(path::Style style = path::kNative);

} // namespace drive_window

// Main thread only.
class DriveScan {
public:
    struct Services {
        std::shared_ptr<Files> files;
        std::shared_ptr<Executor> executor;
        path::Style style = path::kNative;  // of the folders here
    };
    struct View {
        std::function<void(const std::string &drive, const std::string &folder)> found;  // once each
        std::function<void()> changed;  // the state
    };
    DriveScan(Services services, View view) : services_(std::move(services)), view_(std::move(view)) {}
    ~DriveScan() { cancel_.cancel(); }

    void start(const std::string &folder);  // with the .fplite files; not while it runs. The drives found before stay
    void stop();

    struct State {
        bool running = false, stopping = false;
        size_t scanned = 0, total = 0;
        std::string text = "Preparing...";
    };
    const State &state() const { return state_; }

    void setFolder(const std::string &drive, const std::string &folder) { folders_[drive] = folder; }
    // For the import: without the drives that were given none.
    FolderMapping mapping(const std::string &fallback) const;

private:
    Services services_;
    View view_;
    State state_;
    std::map<std::string, std::string> folders_;
    CancelToken cancel_;
    LifeToken life_;
};

JL_COMPONENT_END
