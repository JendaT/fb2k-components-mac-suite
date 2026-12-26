//
//  SeekbarHost.h
//  foo_wave_seekbar_mac
//
//  One seekbar in foobar2000: its session with the player, the waveform
//  service and BPM Analyzer's beat grids. Main thread only.
//

#pragma once

#include "wave_seekbar/SeekbarSession.h"
#include "wave_seekbar/fb2k/PlaybackEvents.h"
#include "wave_seekbar/fb2k/WaveformService.h"
#include "../../../shared/jl_beatgrid_api.h"

JL_COMPONENT_BEGIN(wave_seekbar)

class SeekbarHost final : private SessionSource {
public:
    // The scene, the window and the designs have to outlive it
    SeekbarHost(SeekbarScene &scene, SessionWindow &window, HostSlot slot, DesignPanel *designs = nullptr);
    ~SeekbarHost() override;

    SeekbarSession &session() { return _session; }
    // Once the panel can be sized: listens, and joins what plays already
    void begin();

    // The player, for the scene
    void seek(double seconds);
    double playbackTime() override;     // NAN when not known

private:
    class Ears;
    class GridEars;

    void join() override;
    bool hasTrack() override { return _track.is_valid(); }
    void requestWaveform() override { getWaveformService().requestWaveform(_track, nullptr); }
    void requestDetail() override { getWaveformService().requestDetail(_track); }
    bool scanning() override { return getWaveformService().isScanning(_track); }
    GridState gridState() override;
    bool readGrid(PhraseGrid &grid) override;
    void requestGrid() override { _grids->request(_track, true); }      // urgent: it is playing
    void wantFeatures(bool wanted) override { WaveformService::featuresWanted(wanted); }
    void requestFeatures() override { getWaveformService().requestFeatures(_track); }
    std::optional<double> playingAt() override;
    void setMixerAudio(bool on, int outputBufferMs) override;
    void showPreferences() override;

    void newTrack(const metadb_handle_ptr &track, double duration, double bpm);
    void letGoOfGrids();
    bool isCurrent(const metadb_handle_ptr &track) const;

    metadb_handle_ptr _track;
    bool _quitting = false;
    jl_beatgrid::ptr _grids;            // null without BPM Analyzer
    service_ptr_t<GridEars> _gridEars;
    ListenerId _waveformListener = InvalidListenerId, _detailListener = InvalidListenerId, _featuresListener = InvalidListenerId;
    SettingsChanged::Token _settings, _designParams;
    SeekbarSession _session;
    LifeToken _life;                    // the service tells a copy of its list
};

JL_COMPONENT_END
