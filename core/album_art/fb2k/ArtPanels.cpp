#include "album_art/fb2k/ArtPanels.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/HostCovers.h"
#include "album_art/fb2k/HostExecutor.h"
#include "album_art/fb2k/TrackInfoReader.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

// The first selected item of the active playlist.
metadb_handle_ptr selectedTrack() {
    try {
        auto playlists = playlist_manager::get();
        if (!playlists.is_valid()) return {};
        const t_size active = playlists->get_active_playlist();
        if (active == pfc::infinite_size) return {};
        metadb_handle_list selected;
        playlists->playlist_get_selected_items(active, selected);
        if (selected.get_count() > 0) return selected[0];
    } catch (...) {
    }
    return {};
}

}  // namespace

ArtPanels& ArtPanels::instance() {
    static ArtPanels& panels = *new ArtPanels;                     // never destroyed: a panel let go of during exit() removes itself here
    return panels;
}

void ArtPanels::add(const std::shared_ptr<ArtPanel>& panel) {
    std::lock_guard lock(mutex_);
    std::erase_if(panels_, [&](const auto& weak) { return weak.expired() || weak.lock() == panel; });
    panels_.push_back(panel);
}

void ArtPanels::remove(const ArtPanel* panel) {
    std::lock_guard lock(mutex_);
    std::erase_if(panels_, [&](const auto& weak) { return weak.expired() || weak.lock().get() == panel; });
}

// Copied out, so the lock is free while they run: a panel that goes away in the loop takes it to remove itself.
std::vector<std::shared_ptr<ArtPanel>> ArtPanels::live() const {
    std::vector<std::shared_ptr<ArtPanel>> live;
    std::lock_guard lock(mutex_);
    for (const auto& weak : panels_) {
        if (auto panel = weak.lock()) live.push_back(std::move(panel));
    }
    return live;
}

void ArtPanels::setPlaying(metadb_handle_ptr track) {
    std::lock_guard lock(mutex_);
    playing_ = std::move(track);
}

metadb_handle_ptr ArtPanels::playing() const {
    std::lock_guard lock(mutex_);
    return playing_;
}

metadb_handle_ptr ArtPanels::trackFor(TrackSource source) const {
    struct Track {                                                 // the SDK's pointer has no bool test of its own
        metadb_handle_ptr handle;
        explicit operator bool() const { return handle.is_valid(); }
    };
    return album_art::trackFor(source, [&] { return Track{playing()}; }, [] { return Track{selectedTrack()}; }).handle;
}

void ArtPanels::postChanged() {
    if (hostIsShuttingDown()) return;
    hostExecutor().postMain([] {
        if (hostIsShuttingDown()) return;
        for (const auto& panel : instance().live()) panel->trackSourceChanged();
    });
}

void ArtPanels::playingTrack(metadb_handle_ptr track) {
    if (hostIsShuttingDown()) return;                              // one stored after the quit would be released at exit
    setPlaying(track);
    postChanged();
    autoCovers().playing(trackInfoOf(track));
}

void ArtPanels::stopped(play_control::t_stop_reason reason) {
    // The next track replaces this one: telling the panels now would show the selection for a moment
    if (reason == play_control::stop_reason_starting_another) return;
    setPlaying({});
    if (reason == play_control::stop_reason_shutting_down) return;
    postChanged();
    autoCovers().playing(std::nullopt);
}

void ArtPanels::selectionChanged() { postChanged(); }

void ArtPanels::playingTrackInfoChanged() {
    if (hostIsShuttingDown()) return;
    for (const auto& panel : live()) panel->playingTrackInfoChanged();
}

void ArtPanels::tracksChanged(metadb_handle_list_cref tracks) {
    if (hostIsShuttingDown()) return;
    for (const auto& panel : live()) panel->tracksChanged(tracks);
}

void ArtPanels::artChanged(metadb_handle_list_cref tracks) {
    if (hostIsShuttingDown()) return;
    metadb_handle_list sorted(tracks);
    sorted.sort_by_pointer();
    for (const auto& panel : live()) panel->artChanged(sorted);
    metadb_io::get()->dispatch_refresh(sorted);
}

void ArtPanels::drivesChanged() {
    if (hostIsShuttingDown()) return;
    for (const auto& panel : live()) panel->drivesChanged();
}

void ArtPanels::shutdownForQuit() {
    setPlaying({});
    for (const auto& panel : live()) panel->releaseTracksForQuit();
}

JL_COMPONENT_END
