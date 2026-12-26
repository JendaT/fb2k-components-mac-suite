//
//  BrowserModel.cpp
//

#include "tidal/BrowserModel.h"

#include "common/Text.h"
#include "tidal/TidalLog.h"
#include "tidal/URLUtils.h"

JL_COMPONENT_BEGIN(tidal)

using Then = BrowserPlaylists::Then;

static constexpr std::int64_t kPageSize = 50;
static constexpr std::int64_t kArtistLimit = 50;
static constexpr Millis kTypingPause{400};
/// TIDAL needs a moment before a removed favourite is gone from the list.
static constexpr Millis kFavoritesPause{500};
/// Lists are fetched from the moment a row is selected, so a drop seldom waits.
static constexpr Millis kDropWait{10'000};
static constexpr std::int64_t kMaxPrefetchedAlbums = 25;

namespace {

/// Before the native panel is there and after it has gone.
struct NoView final : BrowserView {
    void panelChanged() override {}
    void columnsChanged() override {}
    void rowsChanged() override {}
    void scrollToTop() override {}
    Point scrollPosition() override { return {}; }
    void scrollTo(Point) override {}
    void reveal(std::int64_t) override {}
    IndexSet selection() override { return {}; }
    void select(const IndexSet &) override {}
    std::int64_t selectedRow() override { return -1; }
    std::string searchWords() override { return {}; }
    void leaveSearchField() override {}
};
/// Never destroyed: an answer may come while the program ends.
BrowserView &noView() {
    static NoView &view = *new NoView;
    return view;
}

template <class Model> const Shared<Model> *at(const ListOf<Model> &rows, std::int64_t row) {
    return row >= 0 && row < std::ssize(rows) ? &rows[static_cast<std::size_t>(row)] : nullptr;
}

template <class Do> void forEachRow(const IndexSet &rows, Do action) {
    for (const auto &range : rows.ranges()) {
        for (std::int64_t row = range.begin; row < range.end; ++row) action(row);
    }
}

IndexSet only(std::int64_t row) {
    IndexSet rows;
    rows.add({row, row + 1});
    return rows;
}

std::string quoted(const std::string &words) { return "\"" + words + "\""; }

std::vector<std::string> urlsOf(const ListOf<Track> &tracks, std::optional<Quality> quality = std::nullopt) {
    std::vector<std::string> urls;
    for (const Shared<Track> &track : tracks) urls.push_back(trackUrl(track->id, quality));
    return urls;
}

}

// MARK: Life

std::shared_ptr<BrowserModel> BrowserModel::make(BrowserDeps deps) {
    // The last answer may come on any thread, and the model goes with it.
    const std::shared_ptr<Executor> executor = deps.executor;
    return std::shared_ptr<BrowserModel>(new BrowserModel(std::move(deps)), [executor](BrowserModel *model) {
        if (executor->onMain()) delete model;
        else executor->postMain([model] { delete model; });
    });
}

BrowserModel::BrowserModel(BrowserDeps deps) : deps_(std::move(deps)), view_(&noView()) {
    const SavedSearch saved = deps_.memory.load();
    const bool isType = saved.type >= static_cast<int>(SearchType::Tracks) && saved.type <= static_cast<int>(SearchType::Artists);
    panel_.searchType = isType ? static_cast<SearchType>(saved.type) : SearchType::Tracks;
    searchText_ = query_ = saved.query;
    syncEvents_ = deps_.sync.events.add([this](const SyncEvent &event) { syncPosted(event); });
}

void BrowserModel::open(BrowserView &view) {
    view_ = &view;
    // A sync may be running, from the menu or another panel.
    panel_.canSync = !deps_.sync.isRunning();
    setColumns();
    if (query_.empty()) showSignIn();
    else search(query_);
}

void BrowserModel::close() { view_ = &noView(); }

// MARK: To show

BrowserList BrowserModel::list() const {
    if (showsTracks()) return mode_ == BrowseMode::AlbumTracks ? BrowserList::AlbumTracks : BrowserList::Tracks;
    if (showsAlbums()) return BrowserList::Albums;
    return showsArtists() ? BrowserList::Artists : BrowserList::Playlists;
}

std::int64_t BrowserModel::rowCount() const {
    switch (list()) {
        case BrowserList::Tracks:
        case BrowserList::AlbumTracks: return std::ssize(rows_.tracks);
        case BrowserList::Albums: return std::ssize(rows_.albums);
        case BrowserList::Artists: return std::ssize(rows_.artists);
        case BrowserList::Playlists: return std::ssize(rows_.playlists);
    }
    return 0;
}

std::optional<BrowserCell> BrowserModel::cell(std::string_view columnId, std::int64_t row) const {
    for (const BrowserColumn &column : columns()) {
        if (column.id != columnId) continue;
        const auto from = [&](const auto &rows) -> std::optional<BrowserCell> {
            const auto *const model = at(rows, row);
            return model ? std::optional(browserCell(**model, column.field)) : std::nullopt;
        };
        switch (list()) {
            case BrowserList::Tracks:
            case BrowserList::AlbumTracks: return from(rows_.tracks);
            case BrowserList::Albums: return from(rows_.albums);
            case BrowserList::Artists: return from(rows_.artists);
            case BrowserList::Playlists: return from(rows_.playlists);
        }
    }
    return std::nullopt;
}

std::optional<std::string> BrowserModel::picture(std::int64_t row) const {
    const auto from = [row](const auto &rows, auto id) -> std::optional<std::string> {
        const auto *const model = at(rows, row);
        return model ? std::optional(((**model).*id).value_or("")) : std::nullopt;
    };
    switch (list()) {
        case BrowserList::Tracks:
        case BrowserList::AlbumTracks: return from(rows_.tracks, &Track::coverId);
        case BrowserList::Albums: return from(rows_.albums, &Album::coverId);
        case BrowserList::Artists: return from(rows_.artists, &Artist::pictureId);
        case BrowserList::Playlists: return from(rows_.playlists, &Playlist::coverId);
    }
    return std::nullopt;
}

ArtKind BrowserModel::pictureKind() const {
    switch (list()) {
        case BrowserList::Artists: return ArtKind::Artist;
        case BrowserList::Playlists: return ArtKind::Playlist;
        default: return ArtKind::Album;
    }
}

void BrowserModel::setStatus(std::string status) {
    panel_.status = std::move(status);
    view_->panelChanged();
}

void BrowserModel::setBusy(bool isBusy) {
    panel_.isBusy = isBusy;
    view_->panelChanged();
}

void BrowserModel::showSignIn() {
    setStatus(deps_.hasSession() ? signedInText(deps_.signInDisplay(), deps_.api.session().get()) : browser::kSignedOut);
}

void BrowserModel::showCount() {
    const std::int64_t count = rowCount();
    const auto show = [&](std::string_view noun) { setStatus(count == 0 ? "" : countText(static_cast<std::size_t>(count), noun)); };
    if (showsTracks()) show("track");
    else if (showsAlbums()) show("album");
    else if (showsArtists()) show("artist");
}

void BrowserModel::beginLoading() {
    isSearching_ = true;
    setBusy(true);
}

void BrowserModel::finishLoading() {
    isSearching_ = false;
    setBusy(false);
}

void BrowserModel::signInChanged() {
    showSignIn();
    if (!deps_.hasSession()) clear();
}

// MARK: Answers

template <class Answer, class Do> Done<Answer> BrowserModel::onMain(Do action) {
    return [self = shared_from_this(), action = std::move(action)](const Answer *answer, const std::optional<Failure> &failure) {
        self->deps_.executor->postMain(
            [self, action, answer = answer ? std::make_shared<const Answer>(*answer) : nullptr, failure] { action(answer.get(), failure); });
    };
}

template <class Answer, class Do> Done<Answer> BrowserModel::whenCurrent(Do action) {
    return onMain<Answer>([this, generation = generation_, action = std::move(action)](const Answer *answer, const std::optional<Failure> &failure) {
        if (generation == generation_) action(answer, failure);
    });
}

template <> ListOf<Track> &BrowserModel::rows() { return rows_.tracks; }
template <> ListOf<Album> &BrowserModel::rows() { return rows_.albums; }
template <> ListOf<Artist> &BrowserModel::rows() { return rows_.artists; }

template <class Model> static void append(ListOf<Model> &rows, const ListOf<Model> &page) { rows.insert(rows.end(), page.begin(), page.end()); }

// MARK: Search or library

void BrowserModel::choosePanel(PanelMode mode) {
    if (mode == panel_.mode) return;
    panel_.mode = mode;
    view_->panelChanged();
    leaveAll();
    if (mode == PanelMode::Library) return loadSection();
    mode_ = BrowseMode::SearchResults;
    setColumns();
    setRows();
    showCount();
}

void BrowserModel::chooseSection(LibrarySection section) {
    if (isLibrarySectionChangeNoOp(panel_.section, section, mode_)) return;
    panel_.section = section;
    view_->panelChanged();
    leaveAll();
    loadSection();
}

template <class Model> Done<ListOf<Model>> BrowserModel::sectionPage(std::string_view noun, bool isFirst) {
    return whenCurrent<ListOf<Model>>([this, noun, isFirst](const ListOf<Model> *page, const std::optional<Failure> &failure) {
        if (isFirst) finishLoading();
        isLoadingMore_ = false;
        if (failure && isFirst) return setStatus("Failed: " + failure->message);
        if (failure || (!page && !isFirst)) return;
        const std::int64_t count = page ? std::ssize(*page) : 0;
        if (page) {
            if constexpr (std::is_same_v<Model, Track>) seed(*page);
            append(rows<Model>(), *page);
        }
        offset_ += count;
        hasMore_ = hasMorePages(count, kPageSize);
        setRows();
        setStatus(countText(rows<Model>().size(), noun, hasMore_));
    });
}

void BrowserModel::loadSection() {
    if (!deps_.hasSession()) return setStatus(browser::kSignedOut);

    mode_ = BrowseMode::LibraryList;
    levels_.clear();
    offset_ = 0;
    hasMore_ = false;
    beginLoading();
    ++generation_;
    // A further page still on its way is dropped, so nothing else ends this.
    isLoadingMore_ = false;
    setColumns();

    switch (panel_.section) {
        case LibrarySection::FavTracks:
            setStatus("Loading favorites...");
            rows_.tracks.clear();
            deps_.api.favoriteTracks(kPageSize, 0, sectionPage<Track>("favorite track", true));
            break;
        case LibrarySection::FavAlbums:
            setStatus("Loading favorite albums...");
            rows_.albums.clear();
            deps_.api.favoriteAlbums(kPageSize, 0, sectionPage<Album>("favorite album", true));
            break;
        case LibrarySection::Playlists:
            setStatus("Loading playlists...");
            rows_.playlists.clear();
            deps_.api.userPlaylists(whenCurrent<ListOf<Playlist>>([this](const ListOf<Playlist> *playlists, const std::optional<Failure> &failure) {
                finishLoading();
                if (failure) return setStatus("Failed: " + failure->message);
                if (playlists) append(rows_.playlists, *playlists);
                hasMore_ = false;  // they come all at once
                setRows();
                setStatus(countText(rows_.playlists.size(), "playlist"));
            }));
            break;
    }
}

void BrowserModel::chooseSearchType(SearchType type) {
    if (isSearchTypeChangeNoOp(panel_.searchType, type, mode_)) return;
    panel_.searchType = type;
    view_->panelChanged();
    leaveAll();
    setColumns();
    setRows();
    if (!query_.empty()) search(query_);
}

// MARK: The search field

std::string BrowserModel::readSearchField() {
    // Without a panel, what was typed last counts.
    if (view_ != &noView()) searchText_ = view_->searchWords();
    return std::string(text::trim(searchText_));
}

void BrowserModel::type(std::string words) {
    searchText_ = std::move(words);
    searchTimer_.reset();
    if (text::trim(searchText_).empty()) return clear();
    // Not under an open menu or a drag.
    searchTimer_ = deps_.executor->after(
        kTypingPause,
        [self = shared_from_this()] {
            const std::shared_ptr<BrowserModel> me = self;  // the task goes with its token
            me->searchTimer_.reset();
            const std::string query = me->readSearchField();
            if (query.empty()) return;
            me->leaveAll();
            me->search(query);
        },
        WhileTracking::Wait);
}

void BrowserModel::endTyping(bool isEnter) {
    if (isLeavingField_ || !searchesAtEndOfEditing(isEnter, static_cast<bool>(searchTimer_))) return;
    searchTimer_.reset();
    const std::string query = readSearchField();
    leaveAll();
    if (!query.empty()) search(query);
}

void BrowserModel::search(const std::string &query) {
    if (query.empty()) return clear();
    if (!deps_.hasSession()) return setStatus(browser::kSignedOut);

    query_ = query;
    levels_.clear();
    offset_ = 0;
    hasMore_ = false;
    isSearching_ = true;
    ++generation_;
    deps_.memory.save({static_cast<int>(panel_.searchType), query});

    if (const auto link = pastedLink(query)) return openLink(*link);

    setBusy(true);
    setStatus("Searching for " + quoted(query) + "...");
    logDebug("Searching Tidal for: " + query + " (type=" + std::to_string(static_cast<int>(panel_.searchType)) + ")");
    // The list goes on showing what it has until the answer.
    switch (panel_.searchType) {
        case SearchType::Tracks: rows_.tracks.clear(); break;
        case SearchType::Albums: rows_.albums.clear(); break;
        case SearchType::Artists: rows_.artists.clear(); break;
    }
    searchPage(query, 0);
}

template <class Model>
void BrowserModel::addSearchPage(const ListOf<Model> &page, std::string_view noun, const std::string &query, std::int64_t offset) {
    ListOf<Model> &all = rows<Model>();
    append(all, page);
    offset_ = offsetAfterSearchPage(offset, std::ssize(page));
    hasMore_ = hasMorePages(std::ssize(page), kPageSize);
    setRows();
    setStatus(all.empty() ? "No " + std::string(noun) + "s for " + quoted(query) : countText(all.size(), noun, hasMore_));
}

void BrowserModel::searchPage(const std::string &query, std::int64_t offset) {
    const SearchType type = panel_.searchType;
    const SearchKinds kind = type == SearchType::Tracks ? SearchTracks : type == SearchType::Albums ? SearchAlbums : SearchArtists;
    deps_.search->search({.text = query, .kinds = kind, .limit = kPageSize, .offset = offset},
                         [self = shared_from_this(), generation = generation_, query, offset, type](const Shared<SearchResults> &results,
                                                                                                   const std::optional<Failure> &failure) {
                             if (generation != self->generation_) return;
                             self->finishLoading();
                             self->isLoadingMore_ = false;
                             if (failure) return self->fail("Search for " + quoted(query) + " failed: " + failure->message);
                             const SearchResults &all = *results;
                             switch (type) {
                                 case SearchType::Tracks: return self->addSearchPage(all.tracks.items, "track", query, offset);
                                 case SearchType::Albums: return self->addSearchPage(all.albums.items, "album", query, offset);
                                 case SearchType::Artists: return self->addSearchPage(all.artists.items, "artist", query, offset);
                             }
                         });
}

void BrowserModel::fail(const std::string &message) {
    logError(message.c_str());
    setStatus(message);
}

void BrowserModel::clear() {
    rows_ = {};
    offset_ = 0;
    hasMore_ = false;
    isLoadingMore_ = false;
    leaveAll();
    setRows();
    showSignIn();
}

// MARK: Pages

void BrowserModel::scrolled(double offset, double visibleHeight, double contentHeight) {
    if (shouldLoadMore({.hasMore = hasMore_,
                        .isLoadingMore = isLoadingMore_,
                        .isSearching = isSearching_,
                        .offset = offset,
                        .visibleHeight = visibleHeight,
                        .contentHeight = contentHeight})) {
        loadMore();
    }
}

void BrowserModel::loadMore() {
    // Only the lowest level has pages. The others are complete, and hasMore_ is
    // still that of the list they were opened from.
    const bool isSearch = mode_ == BrowseMode::SearchResults && !query_.empty();
    if (!isSearch && mode_ != BrowseMode::LibraryList) return;

    isLoadingMore_ = true;
    setStatus("Loading more...");
    if (isSearch) return searchPage(query_, offset_);
    switch (panel_.section) {
        case LibrarySection::FavTracks: return deps_.api.favoriteTracks(kPageSize, offset_, sectionPage<Track>("favorite track", false));
        case LibrarySection::FavAlbums: return deps_.api.favoriteAlbums(kPageSize, offset_, sectionPage<Album>("favorite album", false));
        case LibrarySection::Playlists:
            isLoadingMore_ = false;
            hasMore_ = false;
            return;
    }
}

// MARK: In and out

void BrowserModel::enter(BrowseMode mode, const std::string &parent, const std::string &current) {
    mode_ = mode;
    panel_.trail = BrowserPanel::Trail{.parent = parent, .parentTip = browser::kBackTo + parent, .current = current, .backTip = {}};
    setColumns();
    updateBackTip();
    // A level that is gone back to is scrolled to its own place after this.
    view_->scrollToTop();
}

void BrowserModel::updateBackTip() {
    if (!panel_.trail) return;
    panel_.trail->backTip = browser::kBackTo + (!levels_.empty() ? levels_.back().label : panel_.mode == PanelMode::Library ? "library" : "search results");
    view_->panelChanged();
}

void BrowserModel::leaveAll() {
    levels_.clear();
    if (!isInside()) return;
    mode_ = rootMode(panel_.mode);
    artist_ = nullptr;
    panel_.trail.reset();
    view_->panelChanged();
    setColumns();
    setRows();
    showCount();
}

void BrowserModel::back() {
    if (levels_.empty() || !isInside()) return leaveAll();
    Level level = std::move(levels_.back());
    levels_.pop_back();
    restore(std::move(level));
}

void BrowserModel::goToParent() {
    // Only an artist's albums are ever named as the level above.
    if (!levels_.empty() && levels_.back().mode == BrowseMode::ArtistAlbums) back();
}

static const char *sectionLabel(LibrarySection section) {
    switch (section) {
        case LibrarySection::FavTracks: return "favorite tracks";
        case LibrarySection::FavAlbums: return "favorite albums";
        case LibrarySection::Playlists: return "playlists";
    }
    return "library";
}

BrowserModel::Level BrowserModel::currentLevel() {
    const BrowserPanel::Trail trail = isInside() ? panel_.trail.value_or(BrowserPanel::Trail{}) : BrowserPanel::Trail{};
    std::string label;
    if (isInside()) label = trail.current.empty() ? "previous list" : trail.current;
    else label = panel_.mode == PanelMode::Library ? sectionLabel(panel_.section) : "search results";
    return {.mode = mode_,
            .rows = rows_,
            .offset = offset_,
            .hasMore = hasMore_,
            .artist = artist_,
            .parent = trail.parent,
            .current = trail.current,
            .position = view_->scrollPosition(),
            .status = panel_.status,
            .selection = view_->selection(),
            .label = std::move(label)};
}

void BrowserModel::restore(Level level) {
    // What is on its way for the level that is left is dropped.
    ++generation_;
    finishLoading();
    isLoadingMore_ = false;

    if (isDrillDown(level.mode)) {
        enter(level.mode, level.parent, level.current);
    } else {
        mode_ = level.mode;
        panel_.trail.reset();
        view_->panelChanged();
        setColumns();
    }
    artist_ = std::move(level.artist);
    rows_ = std::move(level.rows);
    offset_ = level.offset;
    hasMore_ = level.hasMore;
    setRows();

    level.selection.remove({rowCount(), INT64_MAX});
    view_->select(level.selection);
    view_->scrollTo(level.position);
    setStatus(std::move(level.status));
}

void BrowserModel::doubleClick(std::int64_t row) {
    if (showsTracks()) {
        const Shared<Track> *const track = at(rows_.tracks, row);
        if (!track) return;
        const std::string url = trackUrl((*track)->id);
        logDebug("Double-clicked track: " + url);
        deps_.playlists->add({url}, Then::Play);
        setStatus("Adding track to playlist...");
    } else if (showsAlbums()) {
        const Shared<Album> *const found = at(rows_.albums, row);
        if (!found) return;
        const Shared<Album> album = *found;  // the lists change below
        logDebug("Double-clicked album: " + album->id);
        levels_.push_back(currentLevel());
        openAlbum(*album);
    } else if (showsArtists()) {
        const Shared<Artist> *const found = at(rows_.artists, row);
        if (!found) return;
        const Shared<Artist> artist = *found;
        logDebug("Double-clicked artist: " + artist->id);
        levels_.push_back(currentLevel());
        openArtist(artist);
    } else {
        const Shared<Playlist> *const found = at(rows_.playlists, row);
        if (!found) return;
        const Shared<Playlist> playlist = *found;
        logDebug("Double-clicked playlist: " + playlist->uuid);
        levels_.push_back(currentLevel());
        openPlaylist(playlist);
    }
}

void BrowserModel::openAlbum(const Album &album, const std::string &trackToShow) {
    // Below an artist, who is then the level above; opened from anywhere else
    // there is none, and the artist is part of the title.
    if (artist_) enter(BrowseMode::AlbumTracks, artist_->name, album.title);
    else enter(BrowseMode::AlbumTracks, "", album.artist.value_or("") + " - " + album.title);
    rows_.tracks.clear();
    setRows();
    beginLoading();
    setStatus("Loading album tracks...");
    ++generation_;
    deps_.api.allAlbumTracks(album.id, false, whenCurrent<ListOf<Track>>([this, id = album.id, trackToShow](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
        finishLoading();
        if (failure) return setStatus("Failed to load album: " + failure->message);
        rows_.tracks.clear();
        if (tracks) {
            seed(*tracks);
            deps_.albumTracks.setTracks(id, *tracks);
            rows_.tracks = *tracks;
        }
        setRows();
        setStatus(countText(rows_.tracks.size(), "track"));
        if (!trackToShow.empty()) showTrack(trackToShow);
    }));
}

void BrowserModel::openArtist(const Shared<Artist> &artist) {
    artist_ = artist;
    enter(BrowseMode::ArtistAlbums, "", artist->name);
    rows_.albums.clear();
    setRows();
    beginLoading();
    setStatus("Loading artist...");
    ++generation_;
    deps_.api.artistAlbums(artist->id, kArtistLimit, whenCurrent<ListOf<Album>>([this, artist](const ListOf<Album> *albums, const std::optional<Failure> &failure) {
        // A failure says nothing about the artist's albums: only an empty
        // answer leads to the top tracks.
        if (failure) {
            finishLoading();
            return setStatus("Failed to load albums: " + failure->message);
        }
        if (!albums || albums->empty()) {
            // Common for those who only appear on others' tracks.
            logDebug("No albums for artist " + artist->id + ", trying top tracks");
            return openTopTracks(*artist);
        }
        finishLoading();
        rows_.albums = *albums;
        setRows();
        setStatus(countText(rows_.albums.size(), "album"));
    }));
}

void BrowserModel::openTopTracks(const Artist &artist) {
    // There is no level with albums to go back to, so the trail has no parent.
    artist_ = nullptr;
    enter(BrowseMode::ArtistTopTracks, "", artist.name + " " + browser::kTrailSeparator + " Top tracks");
    rows_.tracks.clear();
    setRows();
    deps_.api.artistTopTracks(artist.id, kArtistLimit, whenCurrent<ListOf<Track>>([this](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
        finishLoading();
        if (failure) return setStatus("Failed: " + failure->message);
        rows_.tracks = tracks ? *tracks : ListOf<Track>{};
        seed(rows_.tracks);
        setRows();
        setStatus(countText(rows_.tracks.size(), "top track"));
    }));
}

void BrowserModel::openPlaylist(const Shared<Playlist> &playlist) {
    enter(BrowseMode::PlaylistTracks, "", playlist->title);
    rows_.tracks.clear();
    setRows();
    beginLoading();
    setStatus("Loading playlist tracks...");
    ++generation_;
    deps_.api.allPlaylistTracks(playlist->uuid, false, whenCurrent<ListOf<Track>>([this, playlist](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
        finishLoading();
        if (failure) return setStatus("Failed to load playlist: " + failure->message);
        rows_.tracks = tracks ? *tracks : ListOf<Track>{};
        seed(rows_.tracks);
        setRows();
        setStatus(rows_.tracks.empty() ? emptyPlaylist(*playlist) : countText(rows_.tracks.size(), "track"));
    }));
}

// MARK: Pasted links

void BrowserModel::openLink(const PastedLink &link) {
    // Emptied, so that Back from the album leads to an empty search and not to
    // the results of another one.
    rows_.tracks.clear();
    rows_.albums.clear();
    rows_.artists.clear();
    isLoadingMore_ = false;
    setRows();
    if (link.kind == PastedLinkKind::Unsupported) {
        finishLoading();
        return setStatus("Only track and album links can be opened here");
    }

    setBusy(true);
    setStatus("Opening TIDAL link...");
    const auto shown = [](const std::string &id) { return id.empty() ? "-" : id; };
    logDebug("Opening pasted link: track=" + shown(link.trackId) + " album=" + shown(link.albumId));
    if (!link.albumId.empty()) return openLinkedAlbum(link.albumId, link.trackId);

    // A link to a track doesn't name its album.
    deps_.api.trackMetadata(link.trackId, whenCurrent<Json>([this, id = link.trackId](const Json *json, const std::optional<Failure> &failure) {
        std::string albumId;
        try {
            const auto track = json ? readTrack(*json) : std::nullopt;
            if (track) albumId = track->albumId.value_or("");
        } catch (const std::invalid_argument &) {
            // No track, then.
        }
        if (!failure && !albumId.empty()) return openLinkedAlbum(albumId, id);
        finishLoading();
        failLink(failure ? failure->message : "the track has no album");
    }));
}

void BrowserModel::openLinkedAlbum(const std::string &albumId, const std::string &trackToShow) {
    // Asked for, because the album in a track's record names no artist.
    deps_.api.album(albumId, whenCurrent<Album>([this, trackToShow](const Album *album, const std::optional<Failure> &failure) {
        finishLoading();
        if (!album) return failLink(failure ? failure->message : "the album was not found");
        Level level = currentLevel();
        level.status.clear();
        level.selection.clear();
        levels_.push_back(std::move(level));
        artist_ = nullptr;
        openAlbum(*album, trackToShow);
    }));
}

void BrowserModel::failLink(const std::string &reason) { fail("Failed to open TIDAL link: " + reason); }

void BrowserModel::showTrack(const std::string &trackId) {
    const auto found = std::ranges::find(rows_.tracks, trackId, [](const Shared<Track> &track) { return track->id; });
    if (found == rows_.tracks.end()) return;
    const std::int64_t row = found - rows_.tracks.begin();
    view_->select(only(row));
    view_->reveal(row);
    // The link is open already: the end of its typing doesn't open it again.
    isLeavingField_ = true;
    view_->leaveSearchField();
    isLeavingField_ = false;
}

// MARK: Menu

std::vector<std::int64_t> BrowserModel::contextRows(std::int64_t clickedRow) const {
    std::vector<std::int64_t> selection;
    forEachRow(view_->selection(), [&](std::int64_t row) { selection.push_back(row); });
    return contextMenuRows(clickedRow, selection);
}

template <class Model> Shared<Model> BrowserModel::contextRow(const ListOf<Model> &rows, std::int64_t clickedRow) const {
    const Shared<Model> *const found = at(rows, contextMenuRow(clickedRow, view_->selectedRow()));
    return found ? *found : nullptr;
}

ListOf<Track> BrowserModel::contextTracks(std::int64_t clickedRow) const {
    ListOf<Track> tracks;
    if (!showsTracks()) return tracks;
    for (const std::int64_t row : contextRows(clickedRow)) {
        if (const Shared<Track> *const track = at(rows_.tracks, row)) tracks.push_back(*track);
    }
    return tracks;
}

bool BrowserModel::canGoToAlbum(std::int64_t clickedRow) const {
    if (!showsTracks() || mode_ == BrowseMode::AlbumTracks) return false;
    const Shared<Track> track = contextRow(rows_.tracks, clickedRow);
    return track && !track->albumId.value_or("").empty();
}

std::vector<MenuItem> BrowserModel::menu(std::int64_t clickedRow) const {
    const auto shown = contextRows(clickedRow).empty() ? std::nullopt : std::optional(list());
    return browserMenu(shown, canGoToAlbum(clickedRow));
}

void BrowserModel::run(BrowserCommand command, std::int64_t clickedRow) {
    switch (command) {
        case BrowserCommand::Play: return add(clickedRow, Then::Play, {});
        case BrowserCommand::Add:
        case BrowserCommand::AddHiResLossless:
        case BrowserCommand::AddLossless:
        case BrowserCommand::AddHigh:
        case BrowserCommand::AddLow: return add(clickedRow, Then::Nothing, pinnedQuality(command));
        case BrowserCommand::Queue: return add(clickedRow, Then::Queue, {});
        case BrowserCommand::ImportAsPlaylist: return import(clickedRow);
        case BrowserCommand::GoToAlbum: return goToAlbum(clickedRow);
        case BrowserCommand::AddFavorite: return changeFavorites(clickedRow, true);
        case BrowserCommand::RemoveFavorite: return changeFavorites(clickedRow, false);
        case BrowserCommand::CopyUrl: return copyLinks(clickedRow, false);
        case BrowserCommand::CopyShareLink: return copyLinks(clickedRow, true);
    }
}

void BrowserModel::add(std::int64_t clickedRow, Then then, std::optional<Quality> quality) {
    if (showsAlbums()) {
        if (const auto album = contextRow(rows_.albums, clickedRow)) addAlbum(album, then, quality);
        return;
    }
    if (!showsTracks()) {
        const auto playlist = showsArtists() ? nullptr : contextRow(rows_.playlists, clickedRow);
        if (playlist) addPlaylist(playlist, then, quality);
        return;
    }
    const ListOf<Track> tracks = contextTracks(clickedRow);
    if (tracks.empty()) return;
    switch (then) {
        case Then::Play:
            deps_.playlists->add({trackUrl(tracks.front()->id)}, then);
            return setStatus("Adding track to playlist...");
        case Then::Queue: return queue(tracks);
        case Then::Nothing:
            deps_.playlists->add(urlsOf(tracks, quality), then);
            return setStatus("Adding " + plural(tracks.size(), "track") + " to playlist...");
    }
}

void BrowserModel::queue(const ListOf<Track> &tracks) {
    deps_.playlists->add(urlsOf(tracks), Then::Queue);
    setStatus("Queueing " + plural(tracks.size(), "track") + "...");
}

void BrowserModel::addAll(const std::string &title, const ListOf<Track> &tracks, Then then, std::optional<Quality> quality) {
    if (then == Then::Queue) return queue(tracks);
    deps_.playlists->add(urlsOf(tracks, quality), then);
    setStatus("Adding " + std::to_string(tracks.size()) + " tracks from " + quoted(title) + "...");
}

void BrowserModel::addAlbum(const Shared<Album> &album, Then then, std::optional<Quality> quality) {
    setStatus(then == Then::Queue ? "Loading album tracks for queue..." : "Loading album tracks...");
    deps_.api.allAlbumTracks(album->id, false, onMain<ListOf<Track>>([this, album, then, quality](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
        if (failure || !tracks || tracks->empty()) return setStatus("Failed to load album tracks");
        addAll(album->title, *tracks, then, quality);
    }));
}

void BrowserModel::addPlaylist(const Shared<Playlist> &playlist, Then then, std::optional<Quality> quality) {
    setStatus("Loading " + quoted(playlist->title) + "...");
    deps_.api.allPlaylistTracks(playlist->uuid, false, onMain<ListOf<Track>>([this, playlist, then, quality](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
        if (failure) return setStatus("Failed to load playlist: " + failure->message);
        if (!tracks || tracks->empty()) return setStatus(emptyPlaylist(*playlist));
        seed(*tracks);
        addAll(playlist->title, *tracks, then, quality);
    }));
}

std::string BrowserModel::emptyPlaylist(const Playlist &playlist) {
    if (playlist.numberOfTracks <= 0) return "Playlist is empty";
    // Not the same as an empty one, and a lead on what went wrong.
    const std::string count = std::to_string(playlist.numberOfTracks);
    logError(("Playlist " + playlist.uuid + " (" + quoted(playlist.title) + ") lists " + count + " tracks but TIDAL returned none").c_str());
    return "TIDAL returned no tracks (the playlist lists " + count + ")";
}

void BrowserModel::import(std::int64_t clickedRow) {
    const auto arrived = [this](std::string name, std::function<std::string()> emptyText) {
        return onMain<ListOf<Track>>([this, name = std::move(name), emptyText = std::move(emptyText)](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
            if (failure) return setStatus("Failed: " + failure->message);
            if (!tracks || tracks->empty()) return setStatus(emptyText());
            deps_.playlists->addAsNew(name, urlsOf(*tracks));
            setStatus("Created playlist " + quoted(name) + " with " + std::to_string(tracks->size()) + " tracks");
        });
    };
    if (showsAlbums()) {
        const Shared<Album> album = contextRow(rows_.albums, clickedRow);
        if (!album) return;
        setStatus("Importing " + quoted(album->title) + "...");
        deps_.api.allAlbumTracks(album->id, false, arrived(album->artist.value_or("Unknown") + " - " + album->title, [] { return std::string("Album has no tracks"); }));
    } else if (!showsTracks() && !showsArtists()) {
        const Shared<Playlist> playlist = contextRow(rows_.playlists, clickedRow);
        if (!playlist) return;
        setStatus("Importing " + quoted(playlist->title) + "...");
        deps_.api.allPlaylistTracks(playlist->uuid, false, arrived(playlist->title, [playlist] { return emptyPlaylist(*playlist); }));
    }
}

void BrowserModel::goToAlbum(std::int64_t clickedRow) {
    if (!canGoToAlbum(clickedRow)) return;
    const std::int64_t row = contextMenuRow(clickedRow, view_->selectedRow());
    const Shared<Track> track = rows_.tracks[static_cast<std::size_t>(row)];
    const auto orElse = [](const OptionalText &words, std::string other) { return words.value_or("").empty() ? other : *words; };
    Album album;
    album.id = *track->albumId;
    album.title = orElse(track->album, "Album");
    album.artist = orElse(track->albumArtist, track->artist.value_or(""));

    // Back leads to this track, selected or not.
    Level level = currentLevel();
    level.selection = only(row);
    levels_.push_back(std::move(level));
    artist_ = nullptr;
    openAlbum(album);
}

void BrowserModel::changeFavorites(std::int64_t clickedRow, bool isAdding) {
    const ListOf<Track> tracks = contextTracks(clickedRow);
    if (tracks.empty()) return;
    for (const Shared<Track> &track : tracks) {
        const auto done = [isAdding](const std::optional<Failure> &failure) {
            if (failure) logError(((isAdding ? "Failed to add favorite: " : "Failed to remove favorite: ") + failure->message).c_str());
        };
        if (isAdding) deps_.api.addFavoriteTrack(track->id, done);
        else deps_.api.removeFavoriteTrack(track->id, done);
    }
    setStatus((isAdding ? "Added " : "Removed ") + plural(tracks.size(), "track") + (isAdding ? " to favorites" : " from favorites"));
    if (isAdding || panel_.mode != PanelMode::Library || panel_.section != LibrarySection::FavTracks) return;
    reloadTimers_.push_back(deps_.executor->after(kFavoritesPause, [self = shared_from_this()] {
        const std::shared_ptr<BrowserModel> me = self;  // the task goes with its token
        me->reloadTimers_.pop_front();
        me->loadSection();
    }));
}

void BrowserModel::copyLinks(std::int64_t clickedRow, bool isShared) {
    const ListOf<Track> tracks = contextTracks(clickedRow);
    if (tracks.empty()) return;
    std::vector<std::string> links;
    for (const Shared<Track> &track : tracks) links.push_back(isShared ? trackShareUrl(track->id) : trackUrl(track->id));
    deps_.copy(text::join(links, "\n"));
    setStatus("Copied " + plural(tracks.size(), isShared ? "share link" : "URL") + " to clipboard");
}

// MARK: Drags

std::optional<BrowserModel::TrackDrag> BrowserModel::dragTrack(std::int64_t row) const {
    if (isDebugLoggingCached()) {
        logDebug("Drag: pasteboardWriterForRow:" + std::to_string(row) + " called (showingTracks=" + (showsTracks() ? "1" : "0") +
                 ", trackCount=" + std::to_string(rows_.tracks.size()) + ")");
    }
    if (dragsAlbums()) return std::nullopt;
    if (!showsTracks()) {
        logDebug("Drag: rejected - not showing tracks or albums");
        return std::nullopt;
    }
    const Shared<Track> *const track = at(rows_.tracks, row);
    if (!track) {
        logDebug("Drag: rejected - row out of bounds");
        return std::nullopt;
    }
    TrackDrag drag{.url = trackUrl((*track)->id), .urls = {}};
    const IndexSet selection = view_->selection();
    forEachRow(selection.contains(row) ? selection : only(row), [&](std::int64_t one) {
        if (const Shared<Track> *const dragged = at(rows_.tracks, one)) drag.urls.push_back(trackUrl((*dragged)->id));
    });
    return drag;
}

void BrowserModel::logTrackDrag(std::int64_t row, const TrackDrag &drag, bool hasArchive) {
    logDebug("Drag: row " + std::to_string(row) + " -> " + drag.url + " (archive=" + (hasArchive ? "ok" : "FAIL") + ", urlSet=yes)");
}

std::optional<std::string> BrowserModel::dragAlbum(std::int64_t row) const {
    const Shared<Album> *const album = dragsAlbums() ? at(rows_.albums, row) : nullptr;
    if (!album || (*album)->id.empty()) return std::nullopt;
    deps_.albumTracks.prefetch((*album)->id);
    return (*album)->id;
}

void BrowserModel::beginDrag(const IndexSet &rows) {
    draggedUrls_.reset();
    dragged_.clear();
    if (!dragsAlbums()) return;
    forEachRow(rows, [this](std::int64_t row) {
        if (const Shared<Album> *const album = at(rows_.albums, row)) dragged_.push_back(*album);
    });
}

const std::vector<std::string> &BrowserModel::draggedUrls() {
    if (draggedUrls_) return *draggedUrls_;
    std::vector<std::string> ids;
    for (const Shared<Album> &album : dragged_) ids.push_back(album->id);
    // The main thread waits: that is where a drop reads what was dragged.
    const std::map<std::string, TrackList> lists = deps_.albumTracks.waitForAlbums(ids, kDropWait);

    std::vector<std::string> urls;
    std::size_t missing = 0;
    for (const std::string &id : ids) {
        const auto found = lists.find(id);
        if (found == lists.end() || !found->second) {
            ++missing;
            continue;
        }
        for (std::string &url : urlsOf(*found->second)) urls.push_back(std::move(url));
    }
    if (missing > 0) fail(std::to_string(missing) + " of " + std::to_string(ids.size()) + " dragged album(s) could not be loaded from TIDAL");
    logDebug("Drag: " + std::to_string(ids.size()) + " album(s) -> " + std::to_string(urls.size()) + " track(s)");
    return draggedUrls_.emplace(std::move(urls));
}

std::string BrowserModel::draggedAlbumLinks() const {
    std::vector<std::string> links;
    for (const Shared<Album> &album : dragged_) links.push_back(albumLink(album->id));
    return text::join(links, "\n");
}

void BrowserModel::selectionChanged() {
    if (!showsAlbums()) return;
    // So that a drag of them has nothing to wait for.
    std::int64_t count = 0;
    forEachRow(view_->selection(), [&](std::int64_t row) {
        const Shared<Album> *const album = at(rows_.albums, row);
        if (album && count++ < kMaxPrefetchedAlbums) deps_.albumTracks.prefetch((*album)->id);
    });
}

// MARK: Sync

void BrowserModel::sync(SyncDirection direction) {
    if (auto refusal = deps_.sync.start(direction, origin_)) setStatus(std::move(*refusal));
}

void BrowserModel::syncPosted(const SyncEvent &event) {
    // Every panel's buttons are off while any sync runs; only the panel that
    // started it shows how it goes.
    if (event.kind != SyncEvent::Kind::Status) {
        panel_.canSync = !deps_.sync.isRunning();
        view_->panelChanged();
    }
    if (event.origin != origin_.get() || event.kind == SyncEvent::Kind::Started) return;
    panel_.isBusy = event.isBusy;
    setStatus(event.message);
}

JL_COMPONENT_END
