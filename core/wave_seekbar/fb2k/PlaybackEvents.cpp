//
//  PlaybackEvents.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/fb2k/PlaybackEvents.h"
#include "wave_seekbar/fb2k/BeatLoop.h"
#include "wave_seekbar/fb2k/SeekbarServices.h"
#include "wave_seekbar/fb2k/WaveformService.h"
#include <algorithm>
#include <cstdlib>

JL_COMPONENT_BEGIN(wave_seekbar)

double extractBpmFromInfo(const file_info& info) {
    const char* bpmStr = info.meta_get("BPM", 0);
    if (!bpmStr) bpmStr = info.meta_get("bpm", 0);
    if (!bpmStr) bpmStr = info.meta_get("TBPM", 0);
    if (!bpmStr) bpmStr = info.meta_get("TEMPO", 0);
    return bpmStr ? std::atof(bpmStr) : 0.0;
}

PlaybackEvents& PlaybackEvents::instance() {
    // Never destroyed: a seekbar let go of while exit() runs still takes itself off the list
    static PlaybackEvents& events = *new PlaybackEvents;
    return events;
}

void PlaybackEvents::add(const void* owner, std::shared_ptr<PlaybackListener> listener) {
    std::lock_guard<std::mutex> lock(m_mutex);
    for (const auto& entry : m_listeners) {
        if (entry.first == owner) return;
    }
    m_listeners.emplace_back(owner, std::move(listener));
}

void PlaybackEvents::remove(const void* owner) {
    std::lock_guard<std::mutex> lock(m_mutex);
    std::erase_if(m_listeners, [owner](const auto& entry) { return entry.first == owner; });
}

template <class Event> void PlaybackEvents::tell(Event event) {
    services().executor->postMain([this, event] {
        std::lock_guard<std::mutex> lock(m_mutex);
        for (const auto& entry : m_listeners) event(*entry.second);
    });
}

void PlaybackEvents::newTrack(const metadb_handle_ptr& track) {
    // The seekbar asks for the waveform itself, so nothing is asked for twice
    double duration = 0;
    double bpm = 0;
    if (track.is_valid()) {
        file_info_impl info;
        if (track->get_info_async(info)) {
            duration = info.get_length();
            bpm = extractBpmFromInfo(info);
        }
    }
    tell([track, duration, bpm](PlaybackListener& to) { to.onNewTrack(track, duration, bpm); });
}

void PlaybackEvents::stop(bool startingAnother) {
    getWaveformService().cancelAllRequests();
    tell([startingAnother](PlaybackListener& to) { to.onStop(startingAnother); });
}

void PlaybackEvents::seek(double time) {
    tell([time](PlaybackListener& to) { to.onSeek(time); });
}

void PlaybackEvents::pause(bool paused) {
    tell([paused](PlaybackListener& to) { to.onPause(paused); });
}

void PlaybackEvents::quit() {
    std::lock_guard<std::mutex> lock(m_mutex);
    for (const auto& entry : m_listeners) entry.second->onQuit();
}

// No position: the seekbar asks for it while it draws
class waveform_play_callback : public play_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playback_new_track |
               flag_on_playback_stop |
               flag_on_playback_seek |
               flag_on_playback_pause;
    }

    void on_playback_new_track(metadb_handle_ptr p_track) override { PlaybackEvents::instance().newTrack(p_track); }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        PlaybackEvents::instance().stop(reason == play_control::stop_reason_starting_another);
    }
    void on_playback_seek(double p_time) override { PlaybackEvents::instance().seek(p_time); }
    void on_playback_pause(bool p_state) override { PlaybackEvents::instance().pause(p_state); }

    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_time(double) override {}
    void on_playback_edited(metadb_handle_ptr) override {}
    void on_playback_dynamic_info(const file_info&) override {}
    void on_playback_dynamic_info_track(const file_info&) override {}
    void on_volume_change(float) override {}
};

FB2K_SERVICE_FACTORY(waveform_play_callback);

class waveform_init : public initquit {
public:
    void on_init() override {
        getWaveformService().initialize();
        afterStart();
        console::info("[WaveSeek] Waveform Seekbar initialized");
    }

    void on_quit() override {
        beatloop::shutdown();
        PlaybackEvents::instance().quit();
        getWaveformService().shutdown();
    }
};

FB2K_SERVICE_FACTORY(waveform_init);

JL_COMPONENT_END
