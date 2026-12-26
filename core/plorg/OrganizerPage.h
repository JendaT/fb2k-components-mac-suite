//
//  OrganizerPage.h
//  foo_plorg
//
//  The preferences page: its rows, where they go, what they show and what they
//  do. Two columns of cards, in points with y down.
//

#pragma once

#include "common/Files.h"
#include "common/Geometry.h"
#include "common/Input.h"
#include "common/Log.h"
#include "common/Path.h"
#include "common/Settings.h"
#include "plorg/MirrorController.h"
#include "plorg/PlaylistTree.h"

#include <cstddef>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

namespace page {

// Ids of the rows that are more than a switch for their setting.
inline constexpr const char *kEncodedNames = "encodedNames";
inline constexpr const char *kNodeFormat = "nodeFormat";
inline constexpr const char *kCheckNow = "checkNow";
inline constexpr const char *kTraktorEnabled = "traktorEnabled";
inline constexpr const char *kTraktorCollection = "traktorCollection";
inline constexpr const char *kTraktorChoose = "traktorChoose";
inline constexpr const char *kTraktorStatus = "traktorStatus";
inline constexpr const char *kTraktorWrite = "traktorWrite";
inline constexpr const char *kTraktorSuggest = "traktorSuggest";
inline constexpr const char *kTraktorFolders = "traktorFolders";
// These two switches and the folder are shared with other components, see common/LinkPaths.h.
inline constexpr const char *kLinkPathsEnabled = "linkPathsEnabled";
inline constexpr const char *kLinkPathsFolder = "linkPathsFolder";
inline constexpr const char *kLinkPathsStatus = "linkPathsStatus";
inline constexpr const char *kLinkPathsSync = "linkPathsSync";
inline constexpr const char *kMirrorEnabled = "mirrorEnabled";
inline constexpr const char *kMirrorDisk = "mirrorDisk";
inline constexpr const char *kMirrorSubfolder = "mirrorSubfolder";
inline constexpr const char *kMirrorChoose = "mirrorChoose";
inline constexpr const char *kMirrorShareFolder = "mirrorShareFolder";
inline constexpr const char *kMirrorStatus = "mirrorStatus";  // its help is the number of tracks
inline constexpr const char *kMirrorRescan = "mirrorRescan";

inline constexpr const char *kTitle = "Playlist Organizer Settings";
inline constexpr const char *kReset = "Reset to Defaults";
inline constexpr const char *kChoose = "Choose";
inline constexpr const char *kChooseCollection = "Choose Traktor's collection.nml.";

} // namespace page

struct PageRow {
    // A heading begins a card. A button on the same line stands at the right end of the field before it. A note without a
    // label is filled in later; one with a label looks like a help text.
    SettingRow row;
    std::string shownBy;     // the id of the switch it is there with; empty: always
    std::string spokenHelp;  // for a screen reader, where that isn't the help below the row
};
// On Windows without what volume UUIDs and links to a share need.
std::vector<PageRow> organizerPageRows(path::Style platform = path::kNative);

// --- Layout --------------------------------------------------------------------

struct PageMeasure {
    std::function<double(size_t row, double width)> label, help;  // heights of wrapped texts: a note's, and the one below a row
    std::function<double(size_t row)> title;                      // height of a heading
    std::function<double(size_t row)> field;                      // height of a text field
    std::function<Size(size_t row)> button;                       // what is seen of it
    Size reset;                                                   // of that button
    double resetOverhang = 0;                                     // how far its control reaches below what is seen
};
struct RowBoxes {
    bool shown = true;
    Rect label;    // above a field or a choice. Of a heading: it goes as wide as it is
    Rect control;  // of a heading: the card
    Rect help;
};
struct PageLayout {
    Point title;
    std::vector<RowBoxes> rows;
    Rect reset;
    Size size;
};
PageLayout layoutPage(std::span<const PageRow> rows, const std::function<bool(const std::string &id)> &ticked, const PageMeasure &measure);

// --- What it does ----------------------------------------------------------------

// Main thread only.
class OrganizerPage {
public:
    struct Services {
        std::shared_ptr<SettingsStore> settings;
        PlaylistTree &tree;
        std::shared_ptr<Files> files;
        std::shared_ptr<Prompts> prompts;
        std::shared_ptr<Log> log;
        std::function<std::vector<MirrorVolume>()> disks;  // those that are there
        std::string home;
        path::Style style = path::kNative;
    };
    struct View {
        std::function<void()> refresh;          // the switches and the node format are others
        std::function<void()> settingsChanged;  // to be told to the panels
        std::function<void()> mirrorChanged;    // to MirrorController, and to the links, which use its folders
        std::function<void()> traktorChanged;   // to the links
    };
    OrganizerPage(Services services, View view);

    void load();  // what is stored
    bool ticked(const std::string &id) const;
    void setTicked(const std::string &id, bool on);
    const std::string &nodeFormat() const { return nodeFormat_; }
    void typeNodeFormat(const std::string &format) { nodeFormat_ = format; }  // stored with the next change; an empty one never
    void save();                                                              // now
    // The switches for the tree and the panel. Adding files, Mirror SSD and Traktor are setup, not taste: they stay.
    void reset();

    // A path as it was typed, or chosen.
    struct Entry {
        std::string text;                    // for the field
        std::optional<std::string> refusal;  // in place of the help text
        bool stored = false;                 // it is another one now
    };
    std::string text(const std::string &id) const;  // what is stored for the field
    Entry enterSubfolder(const std::string &typed);
    Entry enterShareFolder(const std::string &typed);
    Entry enterCollection(const std::string &typed);
    // Stores nothing. saved: the folder now.
    Entry enterLinkFolder(const std::string &typed, const std::string &saved) const;

    struct DiskChoices {
        std::vector<std::pair<std::string, MirrorVolume>> choices;  // the first is none; one that isn't connected has no path
        size_t selected = 0;
        bool connected = false;                                     // the selected one: it has folders to choose from
    };
    DiskChoices disks();
    bool chooseDisk(const MirrorVolume &disk);  // false: it was that one

    struct FolderQuestion {
        MirrorVolume disk;
        std::string message, start;  // start: the folder to begin at
    };
    std::optional<FolderQuestion> askSubfolder(const MirrorVolume &disk);  // nothing: it has no folders now
    Entry takeSubfolder(const MirrorVolume &asked, const std::string &chosen);  // chosen: without links

private:
    void setEncodedNames(bool on);
    void leaveEncodedNames();
    Entry enterPath(const std::string &id, const std::string &typed, const char *refusal, const std::function<void()> &changed);
    Entry storeSubfolder(const std::string &value);

    Services services_;
    View view_;
    std::map<std::string, bool> ticks_;
    std::string nodeFormat_;
    LifeToken life_;
};

std::string mirrorCountText(const std::string &number);

JL_COMPONENT_END
