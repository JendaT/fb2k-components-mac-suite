#include "album_art/fb2k/HostCovers.h"
#include "album_art/CoverUndo.h"
#include "album_art/HostGate.h"
#include "album_art/SelectedCovers.h"
#include "album_art/fb2k/ArtworkEmbed.h"
#include "album_art/fb2k/HostAlbum.h"
#include "album_art/fb2k/HostArt.h"
#include "album_art/fb2k/HostExecutor.h"
#include "album_art/fb2k/HostPanel.h"
#include "album_art/fb2k/TrackInfoReader.h"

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

struct Covers {
    explicit Covers(CoverPlatform platform)
        : p(std::move(platform)), log(std::make_shared<CoverLog>(p.files, path::join(p.folder, "covers.json"), executor())), art(makeArtHost(p.files)),
          automatic(std::make_shared<AutoCovers>(AutoParts{.host = std::make_shared<Host>(p.files), .finder = p.finder, .sources = p.sources, .online = p.online, .covers = log, .writer = p.writer,
                                                           .art = art, .files = p.files, .settings = p.settings, .executor = executor(), .clock = p.clock, .calendar = p.calendar, .log = p.log, .gate = artWrites()})),
          settings(artSettingsChanged().add([this] { automatic->settingsChanged(); })) {}
    static std::shared_ptr<Executor> executor() { return {std::shared_ptr<void>(), &hostExecutor()}; }
    const CoverPlatform p;
    const std::shared_ptr<CoverLog> log;
    const std::shared_ptr<ArtHost> art;
    const std::shared_ptr<AutoCovers> automatic;
    const ObserverList<>::Token settings;
};
Covers& covers() {
    static auto* const all = new Covers(coverPlatform());
    return *all;
}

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
AutoCovers& autoCovers() { return *covers().automatic; }

void startCovers() {
    artWrites().post([log = coverLog()](WriteGate::Turn& turn) { if (turn.begin()) (void)log->load(); });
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
