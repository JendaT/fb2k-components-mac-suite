//
//  SeekbarHost.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/fb2k/SeekbarHost.h"
#include "wave_seekbar/fb2k/BeatLoop.h"
#include "wave_seekbar/fb2k/SeekbarGuids.h"
#include "wave_seekbar/fb2k/SeekbarServices.h"

JL_COMPONENT_BEGIN(wave_seekbar)

class SeekbarHost::Ears final : public PlaybackListener {
public:
    explicit Ears(SeekbarHost &host) : _host(host) {}
    void onNewTrack(const metadb_handle_ptr &track, double duration, double bpm) override { _host.newTrack(track, duration, bpm); }
    void onStop(bool startingAnother) override {
        _host._track.release();
        _host._session.stopped(startingAnother);
    }
    void onSeek(double time) override { _host._session.seeked(time); }
    void onPause(bool paused) override { _host._session.paused(paused); }
    void onQuit() override {
        _host._quitting = true;
        _host._session.quit();
        // The panel may stay until exit(), which comes after foobar2000 and BPM Analyzer have shut down
        _host.letGoOfGrids();
        _host._track.release();
    }

private:
    SeekbarHost &_host;
};

// BPM Analyzer stored a grid. It may keep these ears a moment longer than the seekbar lives.
class SeekbarHost::GridEars : public jl_beatgrid_notify {
public:
    SeekbarHost *owner = nullptr;
    void on_ready(const metadb_handle_ptr &item) override {
        if (owner && owner->isCurrent(item)) owner->_session.gridReady();
    }
};

SeekbarHost::SeekbarHost(SeekbarScene &scene, SessionWindow &window, HostSlot slot, DesignPanel *designs)
    : _session(scene, *this, window, slot, services(), designs) {}

SeekbarHost::~SeekbarHost() {
    PlaybackEvents::instance().remove(this);
    getWaveformService().removeListener(_waveformListener);
    getWaveformService().removeDetailListener(_detailListener);
    getWaveformService().removeFeaturesListener(_featuresListener);
    letGoOfGrids();
}

void SeekbarHost::letGoOfGrids() {
    if (_gridEars.is_valid()) {
        _gridEars->owner = nullptr;
        _grids->remove_notify(_gridEars);
    }
    _gridEars.release();
    _grids.release();
}

void SeekbarHost::begin() {
    _session.begin();
    PlaybackEvents::instance().add(this, std::make_shared<Ears>(*this));
    _settings = settingsChanged().add([this](const SettingsChange &) { _session.settingsChanged(); });
    _designParams = designParamsChanged().add([this](const SettingsChange &) { _session.designParamsChanged(); });
    _waveformListener = getWaveformService().addListener(_life.guard([this](const metadb_handle_ptr &track, const WaveformData *waveform) {
        if (isCurrent(track)) _session.waveform(waveform);
    }));
    if (fb2k::std_api_try_get(_grids)) {
        _gridEars = fb2k::service_new<GridEars>();
        _gridEars->owner = this;
        _grids->add_notify(_gridEars);
    }
    _detailListener = getWaveformService().addDetailListener(
        _life.guard([this](const metadb_handle_ptr &track, std::shared_ptr<const WaveformDetail> detail) {
            if (isCurrent(track)) _session.detail(std::move(detail));
        }));
    // Gathered with the waveform or after it
    _featuresListener = getWaveformService().addFeaturesListener(_life.guard([this](const metadb_handle_ptr &track, FeaturesPtr features) {
        if (isCurrent(track)) _session.features(std::move(features));
    }));
    _session.join();
}

bool SeekbarHost::isCurrent(const metadb_handle_ptr &track) const {
    return _track.is_valid() && track.is_valid() && _track->get_location() == track->get_location();
}

void SeekbarHost::newTrack(const metadb_handle_ptr &track, double duration, double bpm) {
    if (_quitting) return;      // posted before the quit, or playback goes on: the track wouldn't be let go of any more
    _track = track;
    _session.newTrack(duration, bpm);
}

void SeekbarHost::join() {
    try {
        const auto player = playback_control::get();
        if (!player.is_valid() || !player->is_playing()) return;
        metadb_handle_ptr track;
        if (!player->get_now_playing(track) || !track.is_valid()) return;
        file_info_impl info;
        double duration = 0, bpm = 0;
        if (track->get_info_async(info)) {
            duration = info.get_length();
            bpm = extractBpmFromInfo(info);
        }
        newTrack(track, duration, bpm);
        _session.playbackTime(player->playback_get_position());
        _session.paused(player->is_paused());
    } catch (...) {
        // Then the next event tells
    }
}

GridState SeekbarHost::gridState() {
    if (!_grids.is_valid()) return GridState::None;
    switch (_grids->get_status(_track)) {
        case jl_beatgrid::ready: return GridState::Ready;
        case jl_beatgrid::not_analysed: return GridState::NotAnalysed;
        case jl_beatgrid::unavailable: return GridState::Unavailable;
        default: return GridState::Coming;      // queued or analysing: on_ready follows
    }
}

bool SeekbarHost::readGrid(PhraseGrid &grid) {
    pfc::array_t<jl_beat_region> regions;
    pfc::array_t<jl_bar_stat> bars;
    if (!_grids->get(_track, grid.summary, regions, bars)) return false;
    grid.regions.assign(regions.get_ptr(), regions.get_ptr() + regions.get_size());
    grid.bars.assign(bars.get_ptr(), bars.get_ptr() + bars.get_size());
    // Section by section, for markers that follow a new grid
    pfc::array_t<jl_grid_section> sections;
    pfc::array_t<jl_bar_stat> sectionBars;
    if (_grids->get_sections(_track, sections, sectionBars)) {
        grid.sections.assign(sections.get_ptr(), sections.get_ptr() + sections.get_size());
        grid.sectionBars.assign(sectionBars.get_ptr(), sectionBars.get_ptr() + sectionBars.get_size());
    }
    return true;
}

std::optional<double> SeekbarHost::playingAt() {
    const auto player = playback_control::get();
    if (!player.is_valid() || !player->is_playing() || player->is_paused()) return std::nullopt;
    return player->playback_get_position();
}

void SeekbarHost::setMixerAudio(bool on, int outputBufferMs) {
    beatloop::setInChain(on);
    beatloop::applyMixerBuffer(on, outputBufferMs);
}

void SeekbarHost::showPreferences() {
    try {
        const auto control = ui_control::get();
        if (control.is_valid()) control->show_preferences(guid_preferences_page);
    } catch (...) {
        services().log->error("Failed to open preferences");
    }
}

void SeekbarHost::seek(double seconds) {
    try {
        const auto player = playback_control::get();
        if (player.is_valid()) player->playback_seek(seconds);
    } catch (const std::exception &e) {
        services().log->error(std::string("Seek error: ") + e.what());
    } catch (...) {
        services().log->error("Unknown seek error");
    }
}

double SeekbarHost::playbackTime() {
    try {
        const auto player = playback_control::get();
        if (player.is_valid() && player->is_playing()) return player->playback_get_position();
    } catch (...) {
    }
    return NAN;
}

JL_COMPONENT_END
