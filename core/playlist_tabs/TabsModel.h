#pragma once
#include "common/Executor.h"
#include "common/Input.h"
#include "playlist_tabs/TabsDrop.h"
JL_COMPONENT_BEGIN(playlist_tabs)

struct Tab {
    std::string id;             // the playlist's GUID: it doesn't change when the playlist is moved or renamed
    std::string name;
    // Another component can lock a playlist against any of these. foobar2000 locks autoplaylists against new tracks.
    bool canRename = true;
    bool canDelete = true;
    bool canAdd = true;
    bool hasProperties = false;                // an autoplaylist with a settings dialog
};
struct TabList {
    std::vector<Tab> tabs;
    std::string active;         // id of the active playlist, empty if there is none
    std::string playing;        // id of the playlist that is playing, empty if there is none
};

struct DeletedPlaylist {
    std::uint32_t id = 0;       // given by foobar2000, valid until it quits
    std::string name;
};

struct AutoplaylistSpec {
    std::string name;
    std::string query;
    std::string sort;           // a title format, empty for no sorting
};

std::string tabText(const Tab& tab, const TabList& list);          // the name, with "▶" in front if it is playing

// foobar2000's playlists. A call with the id of a deleted playlist does nothing.
struct Playlists {
    virtual ~Playlists() = default;
    virtual std::optional<TabList> list() = 0;                     // nullopt while foobar2000 is quitting
    virtual std::optional<std::size_t> trackCount(const std::string& id) = 0;   // nullopt if the playlist was deleted
    virtual void activate(const std::string& id) = 0;
    virtual void createAndActivate() = 0;
    virtual void rename(const std::string& id, const std::string& name) = 0;
    virtual void duplicate(const std::string& id, const std::string& name) = 0;   // the copy goes after the original and becomes active
    // These add to the end of the playlist and return false if nothing was added.
    virtual bool addRows(const std::string& id, const DroppedRows& rows) = 0;
    virtual bool addTracks(const std::string& id, const std::vector<DroppedTrack>& tracks) = 0;
    virtual bool addPlaces(const std::string& id, const std::vector<std::string>& places) = 0;   // returns at once and adds them later
    virtual void reorder(const std::vector<std::size_t>& order) = 0;   // order[new index] = old index
    virtual void remove(const std::string& id) = 0;                // if it was active, another one becomes active
    virtual Status createAutoplaylist(const AutoplaylistSpec& spec) = 0;   // and activates it. On error no playlist is left
    virtual void showProperties(const std::string& id) = 0;
    // These two open foobar2000's own file dialogs.
    virtual void load() = 0;
    virtual void save(const std::string& id) = 0;
    virtual std::vector<DeletedPlaylist> deleted() = 0;
    virtual void restore(std::uint32_t id) = 0;
};

struct TabsDisplay {
    virtual ~TabsDisplay() = default;
    virtual void show(const TabList& list) = 0;
    // These ask the user. The callback is not called if the user cancels.
    virtual void askName(const std::string& current, std::function<void(std::string)> named) = 0;
    virtual void askAutoplaylist(const AutoplaylistSpec& start, std::function<void(AutoplaylistSpec)> made) = 0;
};

enum MenuCommand {
    MenuNew = 1,
    MenuRename,
    MenuDelete,
    MenuDuplicate,
    MenuNewAutoplaylist,
    MenuProperties,
    MenuLoad,
    MenuSave,
    MenuRestore = 1000,         // the first deleted playlist; the others are 1001, 1002...
};

// The logic of one panel. Main thread only.
class TabsModel {
public:
    TabsModel(std::shared_ptr<Playlists> playlists, std::shared_ptr<Executor> executor, std::shared_ptr<Prompts> prompts, TabsDisplay& display)
        : playlists_(std::move(playlists)), executor_(std::move(executor)), prompts_(std::move(prompts)), display_(display) {}

    void refresh();
    // Call it from foobar2000's callbacks. It refreshes once, later, however many times it was called: deleting several
    // playlists sends one callback for each.
    void playlistsChanged();

    void click(const std::string& id, int clicks);                 // 1 click activates, 2 rename
    // Moves the tab in front of the one at index `before`, or to the end if `before` is the number of tabs.
    void move(const std::string& id, std::size_t before);
    bool canDrop(const std::string& id) const;
    bool drop(const std::string& id, const Drop& what);            // false if nothing was added
    void middleClick(const std::string& id) { remove(id); }
    std::vector<MenuItem> menu(const std::string& id);             // empty id: a click outside the tabs
    void choose(int command, const std::string& id);

private:
    const Tab* find(const std::string& id) const;
    void rename(const std::string& id);
    void newAutoplaylist(const AutoplaylistSpec& start);
    void remove(const std::string& id);

    std::shared_ptr<Playlists> playlists_;
    std::shared_ptr<Executor> executor_;
    std::shared_ptr<Prompts> prompts_;
    TabsDisplay& display_;
    TabList shown_;
    std::vector<DeletedPlaylist> offered_;                         // in the last menu shown
    bool pending_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
