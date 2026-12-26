//
//  BrowserModel.h
//
//  The browser panel without its controls: searches, the user's library, the
//  way into albums, artists and playlists and back, and what the commands on
//  its rows do. The native panel shows panel(), columns() and the rows, and
//  passes on what the user does. Main thread only.
//

#pragma once

#include "common/Collections.h"
#include "common/Geometry.h"
#include "tidal/AlbumTrackStore.h"
#include "tidal/BrowserLogic.h"
#include "tidal/BrowserText.h"
#include "tidal/StreamResolver.h"
#include "tidal/SyncRunner.h"
#include <deque>

JL_COMPONENT_BEGIN(tidal)

/// All around the list. The parts of the other mode are hidden.
struct BrowserPanel {
    PanelMode mode = PanelMode::Search;
    SearchType searchType = SearchType::Tracks;
    LibrarySection section = LibrarySection::FavTracks;

    struct Trail {
        std::string parent;  // the level above, a button; empty: none
        std::string parentTip;
        std::string current;
        std::string backTip;
    };
    /// Nothing at the lowest level: the bar is hidden.
    std::optional<Trail> trail;

    std::string status;
    bool isBusy = false;
    bool canSync = true;
};

/// The native panel. Its list keeps the number of rows it was last told of.
class BrowserView {
public:
    virtual ~BrowserView() = default;

    /// panel() is another one.
    virtual void panelChanged() = 0;
    /// columns() are others, with their first widths.
    virtual void columnsChanged() = 0;
    /// Every row may be another one. The list drops its selection without a
    /// call of selectionChanged(), and stays where it is scrolled to as far as
    /// the new rows reach: a further page comes this way too.
    virtual void rowsChanged() = 0;

    virtual void scrollToTop() = 0;
    virtual Point scrollPosition() = 0;
    virtual void scrollTo(Point position) = 0;
    virtual void reveal(std::int64_t row) = 0;

    virtual IndexSet selection() = 0;
    /// In place of what was selected. Calls selectionChanged() if that differs,
    /// as a selection by the user does.
    virtual void select(const IndexSet &rows) = 0;
    /// The one selected last, or -1.
    virtual std::int64_t selectedRow() = 0;

    /// What the search field holds. It may have changed without a call of type():
    /// on the Mac its X reports nothing while the keyboard is elsewhere.
    virtual std::string searchWords() = 0;
    /// The keyboard goes to the list if the search field has it, else nowhere.
    virtual void leaveSearchField() = 0;
};

/// The host's playlists. Main thread only.
class BrowserPlaylists {
public:
    enum class Then { Nothing, Play, Queue };
    virtual ~BrowserPlaylists() = default;
    /// To the end of the active playlist, or of one named "Tidal" when that
    /// can't take them. They are there long after the call returns.
    virtual void add(const std::vector<std::string> &urls, Then then) = 0;
    /// To a new playlist, which becomes the active one.
    virtual void addAsNew(const std::string &name, const std::vector<std::string> &urls) = 0;
};

/// What the panel remembers from one time to the next. A native panel stores it.
struct SavedSearch {
    int type = 0;  // a SearchType, or anything
    std::string query;
};
struct SearchMemory {
    std::function<SavedSearch()> load;
    std::function<void(const SavedSearch &search)> save;
};

struct BrowserDeps {
    ApiClient api;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<const SearchService> search;
    StreamResolver streams;
    AlbumTrackStore albumTracks;
    SyncRunner &sync;
    std::shared_ptr<BrowserPlaylists> playlists;
    SessionCheck hasSession;
    std::function<int()> signInDisplay;  // a SignInDisplay
    std::function<void(const std::string &words)> copy;
    SearchMemory memory;
};

class BrowserModel : public std::enable_shared_from_this<BrowserModel> {
public:
    /// What is on its way keeps the model until it has come, so that an album
    /// that was added just before the panel closed still is.
    static std::shared_ptr<BrowserModel> make(BrowserDeps deps);
    BrowserModel(const BrowserModel &) = delete;
    BrowserModel &operator=(const BrowserModel &) = delete;

    /// The view is there. Searches again for what was searched last.
    void open(BrowserView &view);
    /// The view goes.
    void close();

    // MARK: To show

    const BrowserPanel &panel() const { return panel_; }
    /// For the search field, before open().
    const std::string &searchText() const { return searchText_; }
    std::span<const BrowserColumn> columns() const { return browserColumns(list()); }
    std::int64_t rowCount() const;
    /// Nothing for a row or column that the list doesn't have any more.
    std::optional<BrowserCell> cell(std::string_view columnId, std::int64_t row) const;
    /// The picture's id; empty: none. Of the kind that pictureKind() says.
    std::optional<std::string> picture(std::int64_t row) const;
    ArtKind pictureKind() const;

    // MARK: What the user does

    void choosePanel(PanelMode mode);
    void chooseSearchType(SearchType type);
    void chooseSection(LibrarySection section);
    void type(std::string words);
    /// Editing in the search field has ended, with Enter or otherwise.
    void endTyping(bool isEnter);
    void scrolled(double offset, double visibleHeight, double contentHeight);
    void selectionChanged();
    void doubleClick(std::int64_t row);
    void back();
    void goToParent();
    void sync(SyncDirection direction);

    /// Over a row, or -1.
    std::vector<MenuItem> menu(std::int64_t clickedRow) const;
    void run(BrowserCommand command, std::int64_t clickedRow);

    /// The session or the way it is shown has changed.
    void signInChanged();

    void search(const std::string &query);
    void clear();

    // MARK: Drags

    struct TrackDrag {
        std::string url;                // of this row
        std::vector<std::string> urls;  // of all dragged rows, this one's too
    };
    /// Whether rows drag as albums, whose tracks may still be on their way.
    bool dragsAlbums() const { return showsAlbums(); }
    std::optional<TrackDrag> dragTrack(std::int64_t row) const;
    static void logTrackDrag(std::int64_t row, const TrackDrag &drag, bool hasArchive);
    /// The album's id. Its tracks are fetched from now on.
    std::optional<std::string> dragAlbum(std::int64_t row) const;
    void beginDrag(const IndexSet &rows);
    /// Of all dragged albums, in the order of the rows. Waits for what is still
    /// on its way, 10 seconds at most.
    const std::vector<std::string> &draggedUrls();
    /// Links to the albums, a line each. Never waits.
    std::string draggedAlbumLinks() const;
    static std::string albumLink(const std::string &albumId) { return "tidal://album/" + albumId; }

private:
    struct Lists {
        ListOf<Track> tracks;
        ListOf<Album> albums;
        ListOf<Artist> artists;
        ListOf<Playlist> playlists;
    };
    /// A level as it was left. Every way in keeps the one it leaves, so that
    /// going back never asks TIDAL again and never lands at the top.
    struct Level {
        BrowseMode mode;
        Lists rows;
        std::int64_t offset;
        bool hasMore;
        Shared<Artist> artist;
        std::string parent, current;
        Point position;
        std::string status;
        IndexSet selection;
        std::string label;
    };

    explicit BrowserModel(BrowserDeps deps);

    bool showsTracks() const { return isShowingTracks(mode_, panel_.searchType, panel_.section); }
    bool showsAlbums() const { return isShowingAlbums(mode_, panel_.searchType, panel_.section); }
    bool showsArtists() const { return isShowingArtists(mode_, panel_.searchType); }
    bool isInside() const { return isDrillDown(mode_); }
    BrowserList list() const;

    /// What is in the search field now, trimmed.
    std::string readSearchField();
    void setStatus(std::string status);
    void setBusy(bool isBusy);
    void showSignIn();
    void showCount();
    void beginLoading();
    void finishLoading();
    void fail(const std::string &message);
    void setColumns() { view_->columnsChanged(); }
    void setRows() { view_->rowsChanged(); }

    template <class Answer, class Do> Done<Answer> onMain(Do action);
    /// Dropped when something else has been asked for since.
    template <class Answer, class Do> Done<Answer> whenCurrent(Do action);

    void loadSection();
    template <class Model> Done<ListOf<Model>> sectionPage(std::string_view noun, bool isFirst);
    void loadMore();
    void searchPage(const std::string &query, std::int64_t offset);
    template <class Model>
    void addSearchPage(const ListOf<Model> &page, std::string_view noun, const std::string &query, std::int64_t offset);
    template <class Model> ListOf<Model> &rows();
    void seed(const ListOf<Track> &tracks) const { deps_.streams.seedTracks(tracks); }

    void enter(BrowseMode mode, const std::string &parent, const std::string &current);
    /// To the lowest level.
    void leaveAll();
    void updateBackTip();
    Level currentLevel();
    void restore(Level level);
    void openAlbum(const Album &album, const std::string &trackToShow = {});
    void openArtist(const Shared<Artist> &artist);
    void openTopTracks(const Artist &artist);
    void openPlaylist(const Shared<Playlist> &playlist);
    void openLink(const PastedLink &link);
    void openLinkedAlbum(const std::string &albumId, const std::string &trackToShow);
    void failLink(const std::string &reason);
    void showTrack(const std::string &trackId);

    std::vector<std::int64_t> contextRows(std::int64_t clickedRow) const;
    template <class Model> Shared<Model> contextRow(const ListOf<Model> &rows, std::int64_t clickedRow) const;
    ListOf<Track> contextTracks(std::int64_t clickedRow) const;
    bool canGoToAlbum(std::int64_t clickedRow) const;
    void add(std::int64_t clickedRow, BrowserPlaylists::Then then, std::optional<Quality> quality);
    void addAlbum(const Shared<Album> &album, BrowserPlaylists::Then then, std::optional<Quality> quality);
    void addPlaylist(const Shared<Playlist> &playlist, BrowserPlaylists::Then then, std::optional<Quality> quality);
    void addAll(const std::string &title, const ListOf<Track> &tracks, BrowserPlaylists::Then then, std::optional<Quality> quality);
    void queue(const ListOf<Track> &tracks);
    void import(std::int64_t clickedRow);
    void goToAlbum(std::int64_t clickedRow);
    void changeFavorites(std::int64_t clickedRow, bool isAdding);
    void copyLinks(std::int64_t clickedRow, bool isShared);
    static std::string emptyPlaylist(const Playlist &playlist);
    void syncPosted(const SyncEvent &event);

    const BrowserDeps deps_;
    BrowserView *view_;
    BrowserPanel panel_;
    std::string searchText_, query_;  // in the field; searched last
    BrowseMode mode_ = BrowseMode::SearchResults;
    std::uint64_t generation_ = 0;    // of what is asked for
    bool isSearching_ = false, isLoadingMore_ = false, hasMore_ = false;
    bool isLeavingField_ = false;     // the end of that editing searches nothing
    std::int64_t offset_ = 0;
    Lists rows_;
    Shared<Artist> artist_;           // whose albums these are, or whose album this is
    std::vector<Level> levels_;       // below this one, the last left at the end
    ListOf<Album> dragged_;
    std::optional<std::vector<std::string>> draggedUrls_;
    TimerToken searchTimer_;
    std::deque<TimerToken> reloadTimers_;
    const std::shared_ptr<const void> origin_ = std::make_shared<char>();  // of the syncs this panel starts
    ObserverList<const SyncEvent &>::Token syncEvents_;
};

JL_COMPONENT_END
