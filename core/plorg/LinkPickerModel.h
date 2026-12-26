//
//  LinkPickerModel.h
//  foo_plorg
//
//  The sheet with Traktor's folders and playlists: a playlist is linked to one
//  of them or to a new one, or one of them is imported.
//

#pragma once

#include "common/Executor.h"
#include "plorg/LinkModel.h"
#include "plorg/PlaylistRoles.h"

#include <cstddef>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct PickerItem {
    std::string name;
    bool isFolder = false;
    const RemoteNode *node = nullptr;                   // null: new
    PickerItem *parent = nullptr;
    std::vector<std::unique_ptr<PickerItem>> children;
    std::vector<PickerItem *> shown;                    // the children that match the search
    bool expanded = false;                              // while nothing is searched
    std::optional<std::string> problem;                 // why it can't be picked
    std::optional<std::string> linkedTo;                // the playlist it is linked to
    std::optional<std::string> deadLink;                // id of its link, when that playlist is gone

    std::vector<std::string> inside() const;            // of a folder: the path of what is in it
};

namespace picker_sheet {

inline constexpr Size kSize = {440, 520}, kMinSize = {360, 380};
inline constexpr const char *kSearch = "Search";
inline constexpr const char *kList = "Traktor playlists";  // for a screen reader, as kNameField
inline constexpr const char *kNewFolder = "New Folder...", *kNewPlaylist = "New Playlist...";
inline constexpr const char *kStartWith = "Start with:";
struct Start {
    LinkStart start;
    const char *title;
};
inline constexpr Start kStarts[] = {{LinkStart::Both, "Both sides' tracks"}, {LinkStart::Remote, "Traktor's tracks"}, {LinkStart::Foobar, "foobar2000's tracks"}};
inline constexpr const char *kKeepLinked = "Keep linked", *kKeepLinkedTip = "The new playlist and Traktor's are kept in step.";
inline constexpr const char *kCancel = "Cancel", *kClose = "Close";  // kClose: once it is finished
// The question for a name
inline constexpr const char *kNameField = "Name", *kAdd = "Add";

} // namespace picker_sheet

// Main thread only.
class LinkPickerModel {
public:
    struct Services {
        PlaylistLinks &links;
        std::shared_ptr<PlaylistIds> ids;
        std::function<std::string(size_t)> number;      // in the user's format
    };
    struct Purpose {
        // To link. The playlist by foobar2000's name, and the name people see.
        std::optional<std::string> playlistName;        // nothing: to import
        std::string title;
        std::optional<std::string> relinking;           // the link that gets another playlist
        // To import, into a folder of the tree; empty: at the top.
        std::vector<std::string> folder;
        std::function<void(const std::string &newName)> imported;
    };
    struct View {
        std::function<void()> loaded;                   // the rows, the status and the buttons are others
        std::function<void()> refresh;                  // the message and the buttons are
        std::function<void()> close;
    };
    LinkPickerModel(Services services, Purpose purpose, View view)
        : services_(std::move(services)), purpose_(std::move(purpose)), view_(std::move(view)) {}

    bool importing() const { return !purpose_.playlistName; }
    std::string heading() const;                        // for a sheet that opens
    std::string pickTitle() const { return importing() ? "Import" : "Link"; }

    void load();
    struct Status {
        std::string text;
        bool busy = false;
    };
    const std::optional<Status> &status() const { return status_; }  // in the middle of the list

    // The rows. Items stay until the model goes. Which ones are open and which one is selected is the control's to
    // keep; it says so here.
    const std::vector<PickerItem *> &top() const;
    void expansionChanged(PickerItem &item, bool expanded);
    void select(PickerItem *item);                      // null: none
    struct Row {
        std::string name, note;
        std::optional<std::string> toolTip;
        bool usable = true, isNew = false;
    };
    Row row(const PickerItem &item) const;

    struct Found {
        bool all = true;                                // nothing is searched: open what the user had open, else everything
        PickerItem *select = nullptr;                   // if its row is there; null: none
    };
    std::optional<Found> search(const std::string &text);  // nothing: not loaded yet
    bool searching() const { return searching_; }
    // Where the down arrow goes from the search field when no row is selected. rows: as the control shows them now.
    static PickerItem *firstPick(std::span<PickerItem *const> rows);

    struct Buttons {
        bool pick = false, start = false, create = false, list = true, keepLinked = true;
        bool finished = false;                          // imported, only the message is left to read
        bool busy = false;
    };
    Buttons buttons() const;
    const std::string &message() const { return message_; }
    void setKeepLinked(bool on);

    // A new folder or playlist of the remote, in the selected folder or that of the selected playlist.
    struct NameQuestion {
        std::string title, place, suggestion;
        PickerItem *folder = nullptr;
        bool isFolder = false;
    };
    NameQuestion newFolder() const { return question(true); }
    NameQuestion newPlaylist() const { return question(false); }
    std::optional<std::string> whyNotName(const std::string &name) const;
    struct Added {
        PickerItem &item;                               // to show and select
        bool isNew = true;                              // it ended a search: search for "" then. Else a folder that had that name already
    };
    Added add(const NameQuestion &question, const std::string &name);

    bool pick(LinkStart start);                         // false: refused, see message

private:
    void loaded(std::shared_ptr<const RemoteNode> root, const std::optional<std::string> &problem);
    void addChildren(const std::vector<RemoteNode> &nodes, PickerItem &parent, const std::vector<LinkInfo> &links);
    bool isGone(const LinkInfo &link) const;
    NameQuestion question(bool isFolder) const;
    void selectionChanged();
    std::optional<std::string> linkTo(PickerItem &item, LinkStart start);
    void import(PickerItem &item);
    void imported(const std::optional<std::string> &newName, const std::string &message);

    Services services_;
    Purpose purpose_;
    View view_;
    std::shared_ptr<const RemoteNode> remote_;
    std::unique_ptr<PickerItem> root_;                  // null until loaded
    std::vector<PickerItem *> top_;
    PickerItem *selected_ = nullptr;
    std::optional<Status> status_;
    std::string message_;
    bool searching_ = false, keepLinked_ = false, busy_ = false, finished_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
