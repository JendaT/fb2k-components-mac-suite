#include "album_art/fb2k/HostCovers.h"
#include "album_art/CoverUndo.h"
#include "album_art/HostGate.h"
#include "album_art/SelectedCovers.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/ArtworkEmbed.h"
#include "album_art/fb2k/HostAlbum.h"
#include "album_art/fb2k/HostArt.h"
#include "album_art/fb2k/HostExecutor.h"
#include "album_art/fb2k/HostPanel.h"
#include "album_art/fb2k/TrackInfoReader.h"
#include "common/Text.h"

#include <atomic>
#include <set>

JL_COMPONENT_BEGIN(album_art)

namespace {

class Host final : public AutoHost {
public:
    explicit Host(std::shared_ptr<Files> files) : judge_(std::move(files)) {}
    void look(const TrackInfo& track, bool coverOnly, std::function<void(AlbumLook)> done) override { judge_.look({track.location, track.subsong}, coverOnly, std::move(done)); }
    void stop() override { judge_.stop(); }
    std::string nativeFolder(const std::string& hostFolder) override { return nativeFolderOf(hostFolder); }
private:
    FolderJudge judge_;
};

// The panels that show one of these albums, and foobar2000, look again.
void artOfThemChanged(const std::vector<ShownCover>& covers) {
    if (covers.empty() || hostIsShuttingDown()) return;
    const auto composed = [](const std::string& folder) { return text::normalize(folder, text::Form::Composed); };
    std::set<std::string> folders;
    metadb_handle_list tracks;
    for (const ShownCover& c : covers) {
        folders.insert(composed(c.folder()));
        tracks.add_item(metadb::get()->handle_create(c.location.c_str(), c.subsong));
    }
    // A panel may show another track of the album.
    for (const TrackSource source : {TrackSource::SelectionFirst, TrackSource::PlayingFirst}) {
        const metadb_handle_ptr track = ArtPanels::instance().trackFor(source);
        if (track.is_valid() && folders.contains(composed(siblingOf(track->get_path(), "")))) tracks.add_item(track);
    }
    tracks.sort_by_pointer_remove_duplicates();
    ArtPanels::instance().artChanged(tracks);
}

struct Covers {
    explicit Covers(CoverPlatform platform)
        : p(std::move(platform)), log(std::make_shared<CoverLog>(p.files, path::join(p.folder, "covers.json"), executor())),
          shown(std::make_shared<CoverCache>(p.files, p.cacheFolder, p.clock)), art(makeArtHost(p.files)),
          automatic(std::make_shared<AutoCovers>(AutoParts{.host = std::make_shared<Host>(p.files), .finder = p.finder, .sources = p.sources, .online = p.online, .covers = log, .shown = shown, .writer = p.writer,
                                                           .art = art, .files = p.files, .settings = p.settings, .executor = executor(), .clock = p.clock, .calendar = p.calendar, .log = p.log, .gate = artWrites()})),
          shows(showsNow()), settings(artSettingsChanged().add([this] {
              automatic->settingsChanged();
              const bool now = showsNow();
              if (std::exchange(shows, now) != now) artOfThemChanged(shown->all());
          })) {}
    bool showsNow() const { return storedAutoMode(*p.settings) != AutoMode::Off; }
    static std::shared_ptr<Executor> executor() { return {std::shared_ptr<void>(), &hostExecutor()}; }
    const CoverPlatform p;
    const std::shared_ptr<CoverLog> log;
    const std::shared_ptr<CoverCache> shown;
    const std::shared_ptr<ArtHost> art;
    const std::shared_ptr<AutoCovers> automatic;
    bool shows;                                                    // whether foobar2000 gets the covers that are only shown
    const ObserverList<>::Token settings;
};
Covers& covers() {
    static auto* const all = new Covers(coverPlatform());
    return *all;
}
std::atomic<Covers*> started = nullptr;                            // for the other threads

void openPlaylist(const std::vector<TrackInfo>& tracks) {
    if (hostIsShuttingDown()) return;
    metadb_handle_list handles;
    for (const TrackInfo& t : tracks) handles.add_item(metadb::get()->handle_create(t.location.c_str(), t.subsong));
    const auto playlists = playlist_manager::get();
    const t_size playlist = playlists->create_playlist(kUnsurePlaylist, SIZE_MAX, SIZE_MAX);
    if (playlist == SIZE_MAX) return;
    playlists->playlist_add_items(playlist, handles, bit_array_false());
    playlists->set_active_playlist(playlist);
}

}  // namespace

std::shared_ptr<CoverLog> coverLog() { return covers().log; }
std::shared_ptr<CoverCache> coverCache() { return covers().shown; }
AutoCovers& autoCovers() { return *covers().automatic; }

void startCovers() {
    // A cover that can't be told from one that was undone isn't shown.
    artWrites().post([log = coverLog(), shown = coverCache()](WriteGate::Turn& turn) {
        if (!turn.begin() || !log->load()) return;
        shown->load();
        // Who asked before now was told that there are none.
        hostExecutor().postMain([] { if (covers().showsNow()) artOfThemChanged(coverCache()->all()); });
    });
    started = &covers();
}

void clearShownCovers() {
    if (hostIsShuttingDown()) return;
    artWrites().post([](WriteGate::Turn& turn) {
        if (!turn.begin()) return;
        hostExecutor().postMain([gone = started.load()->shown->clear()] {
            artOfThemChanged(gone);
            coverLog()->changed().notify();
        });
    });
}

std::optional<ShownCover> shownCoverOf(const metadb_handle_ptr& track) {
    const Covers* const c = started;
    if (!c || hostIsShuttingDown()) return std::nullopt;
    const auto info = trackInfoOf(track);
    return info ? coverToShow(*info, *c->shown, *c->log, *c->p.settings) : std::nullopt;
}

std::optional<Bytes> readShownCover(const ShownCover& cover) {
    const Covers* const c = started;
    return c && !hostIsShuttingDown() ? c->shown->read(cover) : std::nullopt;
}

void findCoversOf(metadb_handle_list_cref tracks) {
    if (hostIsShuttingDown()) return;
    findSelected(selectedAlbums(tracks.get_count(), [&](std::size_t i) { return std::string(tracks[i]->get_path()); }, [&](std::size_t i) { return trackInfoOf(tracks[i]); }),
                 {.automatic = covers().automatic, .prompts = covers().p.prompts, .openPlaylist = openPlaylist});
}

AlbumNote albumNote(const metadb_handle_ptr& track) {
    const std::string folder = siblingOf(track->get_path(), "");
    AlbumNote note{.line = autoCovers().line(folder), .undo = {}};
    if (const auto saved = coverLog()->latestIn(folder)) {
        note.undo = saved->file;
        note.undoIsFront = saved->type == RemoteType::Front;
    }
    return note;
}

void undoSavedCover(const metadb_handle_ptr& track) {
    if (const auto saved = coverLog()->latestIn(siblingOf(track->get_path(), ""))) undoSavedCover(saved->id);
}

void undoSavedCover(const std::string& id) {
    const auto saved = coverLog()->find(id);
    if (!saved || hostIsShuttingDown()) return;
    Covers& c = covers();
    undoSaved(*saved, nativeFolderOf(saved->folder()),
              {.covers = c.log, .writer = c.p.writer, .art = c.art, .files = c.p.files, .prompts = c.p.prompts, .executor = Covers::executor(), .log = c.p.log, .gate = artWrites()});
}

std::optional<std::string> fileOf(const SavedCover& cover) {
    const std::string folder = nativeFolderOf(cover.folder());
    return folder.empty() ? std::nullopt : std::optional(path::join(folder, cover.file));
}

std::string hostFolderOf(const std::string& native) {
    pfc::string8 host;
    filesystem::g_get_canonical_path(native.c_str(), host);
    return host.c_str();
}

std::string nativeFolderOf(const std::string& host) {
    pfc::string8 native;
    if (filesystem::g_get_native_path(host.c_str(), native) && path::isAbsolute(native.c_str())) return native.c_str();
    return localFile(host).value_or("");
}

JL_COMPONENT_END
