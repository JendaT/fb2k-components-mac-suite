#pragma once
#include "common/Executor.h"
#include "common/Input.h"
#include "playlist_tabs/TabsDrop.h"
JL_COMPONENT_BEGIN(playlist_tabs)

struct Tab {
    std::string id;             // stays with the playlist when it is moved or renamed
    std::string name;
    bool canRename = true, canDelete = true;   // not when another component has locked the playlist
    bool hasProperties = false;                // an autoplaylist with a dialog of its own
    bool canAdd = true;                        // tracks; not to an autoplaylist
    bool operator==(const Tab&) const = default;
};
struct TabList {
    std::vector<Tab> tabs;
    std::string active;         // an id; empty: none
    std::string playing;        // the same: the playlist that plays
    bool operator==(const TabList&) const = default;
};

struct DeletedPlaylist {
    std::uint32_t id = 0;       // foobar2000's, for this session
    std::string name;
};

struct AutoplaylistSpec {
    std::string name, query, sort;             // sort: a title format, empty for none
};

std::string tabText(const Tab& tab, const TabList& list);          // the name, with a sign if it plays

// foobar2000's playlists. A call with the id of a playlist that is gone does nothing.
struct Playlists {
    virtual ~Playlists() = default;
    virtual std::optional<TabList> list() = 0;                     // nothing while foobar2000 quits
    virtual std::optional<std::size_t> trackCount(const std::string& id) = 0;   // nothing: the playlist is gone
    virtual void activate(const std::string& id) = 0;
    virtual void createAndActivate() = 0;
    virtual void rename(const std::string& id, const std::string& name) = 0;
    virtual void duplicate(const std::string& id, const std::string& name) = 0;   // next to it, and activates the copy
    // At the end of the playlist. False: there was nothing to add.
    virtual bool addRows(const std::string& id, const DroppedRows& rows) = 0;
    virtual bool addTracks(const std::string& id, const std::vector<DroppedTrack>& tracks) = 0;
    virtual bool addPlaces(const std::string& id, const std::vector<std::string>& places) = 0;   // when they have been read
    virtual void reorder(const std::vector<std::size_t>& order) = 0;   // order[new index] = old index
    virtual void remove(const std::string& id) = 0;                // switches to another one if it was active
    virtual Status createAutoplaylist(const AutoplaylistSpec& spec) = 0;   // and activates it. An error leaves no playlist behind
    virtual void showProperties(const std::string& id) = 0;
    virtual void load() = 0;                                       // foobar2000's own dialogs
    virtual void save(const std::string& id) = 0;
    virtual std::vector<DeletedPlaylist> deleted() = 0;
    virtual void restore(std::uint32_t id) = 0;
};

struct TabsDisplay {
    virtual ~TabsDisplay() = default;
    virtual void show(const TabList& list) = 0;
    virtual void askName(const std::string& current, std::function<void(std::string)> named) = 0;   // not called when cancelled
    virtual void askAutoplaylist(const AutoplaylistSpec& start, std::function<void(AutoplaylistSpec)> made) = 0;   // the same
};

enum MenuCommand { MenuNew = 1, MenuRename, MenuDelete, MenuDuplicate, MenuNewAutoplaylist, MenuProperties, MenuLoad, MenuSave, MenuRestore = 1000 };   // MenuRestore: and up, one per deleted playlist

// One panel. Main thread.
class TabsModel {
public:
    TabsModel(std::shared_ptr<Playlists> playlists, std::shared_ptr<Executor> executor, std::shared_ptr<Prompts> prompts, TabsDisplay& display)
        : playlists_(std::move(playlists)), executor_(std::move(executor)), prompts_(std::move(prompts)), display_(display) {}

    void refresh();
    // foobar2000 doesn't let a playlist callback change playlists, and a load or a multiple delete calls once for each
    // playlist: all of them make one refresh, after the callback.
    void playlistsChanged();

    void click(const std::string& id, int clicks);                 // one switches, two rename
    void move(const std::string& id, std::size_t before);          // in front of the tab of this index, as shown; the number of tabs: to the end
    bool canDrop(const std::string& id) const;
    bool drop(const std::string& id, const Drop& what);            // copies the tracks to the end of the playlist
    void middleClick(const std::string& id) { remove(id); }
    std::vector<MenuItem> menu(const std::string& id);             // empty id: beside the tabs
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
    std::vector<DeletedPlaylist> offered_;                         // by the last menu
    bool pending_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
