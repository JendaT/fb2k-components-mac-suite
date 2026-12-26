#include "album_art/fb2k/HostPanel.h"
#include "album_art/HostGate.h"
#include "album_art/HostText.h"
#include "album_art/fb2k/ArtFetch.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/HostCover.h"
#include "album_art/fb2k/HostCovers.h"
#include "album_art/fb2k/HostExecutor.h"
#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

PanelTrack panelTrack(metadb_handle_ptr track) {
    if (!track.is_valid()) return nullptr;
    const auto holder = std::make_shared<metadb_handle_ptr>(std::move(track));
    return PanelTrack(holder, holder->get_ptr());
}

metadb_handle_ptr handleOf(const PanelTrack& track) { return metadb_handle_ptr(static_cast<metadb_handle*>(const_cast<void*>(track.get()))); }

struct Fetch final : PanelFetch {
    explicit Fetch(ArtTickets::Ticket t) : ticket(std::move(t)) {}
    ArtFetchWork& work() { return ticket->value(); }
    bool over() const override { return ticket->value().abort.is_aborting() || hostIsShuttingDown(); }
    ClassicArt classic(ArtworkType type) override { return fetchClassicArt(work().track, type, work().abort); }
    void hero(ArtworkType start, int keepType, const OnHeroImage& onImage) override { fetchHeroArt(work().track, start, keepType, true, work().abort, onImage); }
    bool driveThere() override { return album_art::driveThere(work().track, work().abort); }
    const ArtTickets::Ticket ticket;
};

class Host final : public PanelHost {
public:
    PanelTrack trackFor(TrackSource source) override { return panelTrack(ArtPanels::instance().trackFor(source)); }
    // The title is the file's name if there is no tag. Through the playback control, which knows a radio stream's title.
    HeroText text(const PanelTrack& track) override {
        HeroText text;
        try {
            const auto playback = playback_control::get();
            const auto format = [&](const titleformat_object::ptr& script) -> std::string {
                pfc::string8 out;
                if (!script.is_valid()) return {};
                playback->playback_format_title_ex(handleOf(track), nullptr, out, script, nullptr, playback_control::display_level_all);
                return hostText(out.c_str()).value_or("");
            };
            if (!compiled_) {
                const auto compiler = titleformat_compiler::get();
                compiler->compile_safe(title_, "%title%");
                compiler->compile_safe(artist_, "[%artist%]");
                compiler->compile_safe(album_, "[%album%]");
                compiled_ = true;
            }
            text.title = format(title_);
            text.artist = format(artist_);
            text.album = format(album_);
        } catch (...) {                                            // what there is by now; the view leaves an empty line out
        }
        return text;
    }
    std::shared_ptr<PanelFetch> fetch(const PanelTrack& track) override {
        ArtTickets::Ticket ticket = artTickets().make(handleOf(track));
        if (!*ticket) return nullptr;
        return std::make_shared<Fetch>(std::move(ticket));
    }
    void stop(std::shared_ptr<PanelFetch> fetch) override { artTickets().stop({static_cast<Fetch&>(*fetch).ticket}); }
    void run(Task task) override { postFetch(std::move(task)); }
    AlbumNote note(const PanelTrack& track) override { return albumNote(handleOf(track)); }
    void undoSaved(const PanelTrack& track) override { undoSavedCover(handleOf(track)); }
    std::string selectedCovers() const override { return autoCovers().selected(); }
    void stopSelectedCovers() override { autoCovers().stopSelected(); }
private:
    bool compiled_ = false;
    titleformat_object::ptr title_, artist_, album_;
};

template <class T> std::shared_ptr<T> unowned(T& object) { return {std::shared_ptr<void>(), &object}; }

}  // namespace

ObserverList<>& artSettingsChanged() {
    static auto* const changed = new ObserverList<>;
    return *changed;
}

// Host and store are for all panels and never destroyed: a panel may outlast the static destructors.
std::shared_ptr<PanelModel> makePanel(PanelOptions options, std::shared_ptr<PanelView> view, std::shared_ptr<PanelPictures> pictures) {
    static auto* const host = new Host;
    static auto* const settings = new std::shared_ptr<SettingsStore>(fb2kx::makeSettingsStore());
    return PanelModel::create({unowned<PanelHost>(*host), std::move(pictures), std::move(view), unowned(hostExecutor()), *settings, hostShutdownGate(), artSettingsChanged()},
                              std::move(options));
}

metadb_handle_ptr trackOf(const PanelModel& panel) { return handleOf(panel.track()); }

class PanelLink final : public ArtPanel {
public:
    explicit PanelLink(std::weak_ptr<PanelModel> panel) : panel_(std::move(panel)) {}
    void trackSourceChanged() override { if (const auto panel = panel_.lock()) panel->trackSourceChanged(); }
    void playingTrackInfoChanged() override { if (const auto panel = panel_.lock()) panel->playingTrackInfoChanged(); }
    void tracksChanged(metadb_handle_list_cref tracks) override {
        const auto panel = panel_.lock();
        if (!panel || !panel->showsTrackArt()) return;
        if (metadb_handle_list_helper::bsearch_by_pointer(tracks, trackOf(*panel)) < tracks.get_count()) panel->playingTrackInfoChanged();
    }
    void artChanged(metadb_handle_list_cref tracks) override {
        const auto panel = panel_.lock();
        if (panel && panel->track() && metadb_handle_list_helper::bsearch_by_pointer(tracks, trackOf(*panel)) < tracks.get_count()) panel->refresh();
    }
    void drivesChanged() override { if (const auto panel = panel_.lock()) panel->drivesChanged(); }
    void releaseTracksForQuit() override { if (const auto panel = panel_.lock()) panel->releaseTracks(); }
private:
    std::weak_ptr<PanelModel> panel_;
};

PanelConnection::PanelConnection(const std::shared_ptr<PanelModel>& panel) : link_(std::make_shared<PanelLink>(panel)) { ArtPanels::instance().add(link_); }
PanelConnection::~PanelConnection() { ArtPanels::instance().remove(link_.get()); }

JL_COMPONENT_END
