//
//  BeatLoop.cpp
//  foo_wave_seekbar_mac
//
//  The "Beat loop" DSP and its bridge to the main thread (see BeatLoop.h).
//  Between blocks the DSP takes the view's requests; after each block it
//  publishes its status. A seek flushes it: an arm made just before is the
//  view's own seek and gives it the track time.
//

#include <SDK/foobar2000.h>
#include "wave_seekbar/fb2k/BeatLoop.h"
#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/fb2k/SeekbarGuids.h"
#include "wave_seekbar/fb2k/SeekbarServices.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

using Engine = LoopEngine<audio_sample>;

// Never destroyed: the playback thread may still use it while exit() runs
LoopDeck &deck() {
    static LoopDeck &shared = *new LoopDeck;
    return shared;
}

// Runs on while the computer sleeps
MonoTime now() { return services().clock->continuous(); }

std::atomic<int> g_instances{ 0 };

class dsp_beat_loop : public dsp_impl_base {
public:
    dsp_beat_loop() { g_instances++; }
    ~dsp_beat_loop() { g_instances--; }

    static GUID g_get_guid() { return guid_beat_loop_dsp; }
    static void g_get_name(pfc::string_base &out) { out = "Beat loop (Waveform Seekbar)"; }

    bool on_chunk(audio_chunk *chunk, abort_callback &) override {
        takeRequests();
        // A gapless change to another track: its frame 0 is here
        dsp_track_t file;
        get_cur_file(file);
        const bool newTrack = m_sawFile && file.is_valid() && file != m_file;
        if (file.is_valid()) {
            m_file = file;
            m_sawFile = true;
        }
        const double block = chunk->get_sample_rate() ? static_cast<double>(chunk->get_sample_count()) / chunk->get_sample_rate() : 0.0;
        m_blockSeconds = m_blockSeconds > 0.0 ? 0.9 * m_blockSeconds + 0.1 * block : block;
        std::vector<Engine::Block> out;
        const bool through = m_engine.process(chunk->get_data(), chunk->get_sample_count(), chunk->get_channel_count(),
                                              chunk->get_sample_rate(), chunk->get_channel_config(), newTrack, out);
        if (!through) insert(out);
        if (m_prerollWaiting && m_engine.outSeconds() > 0.0) {   // a pre-roll's first frame out
            m_prerollWaiting = false;
            m_prerollMs = std::chrono::duration<double, std::milli>(now() - m_prerollFrom).count();
        }
        publish();
        return through;
    }

    void on_endofplayback(abort_callback &) override {
        std::vector<Engine::Block> out;
        m_engine.endOfStream(out);
        insert(out);
        publish();
    }

    void on_endoftrack(abort_callback &) override {}

    void flush() override {
        const std::optional<LoopArm> arm = deck().takeArm(now());
        m_engine.flush(arm ? &*arm : nullptr);
        m_prerollWaiting = arm && std::isfinite(arm->playFrom) && arm->playFrom > arm->target;
        if (m_prerollWaiting) m_prerollFrom = now();
        m_sawFile = false;
        m_file.release();
        publish();
    }

    // May be asked from another thread: the decoded audio waiting, as of the last block
    double get_latency() override { return m_latency.load(std::memory_order_relaxed); }
    bool need_track_change_mark() override { return false; }

private:
    void takeRequests() {
        const LoopDeck::Requests asked = deck().take(m_syncSerial, now());
        m_engine.setResponsive(asked.responsive);
        m_engine.setReserveSeconds(asked.reserve);
        m_engine.setAheadCapSeconds(asked.aheadCap);
        if (asked.haveSync) m_engine.sync(asked.syncEpoch, asked.syncT0);
        for (const LoopAction &a : asked.actions) m_engine.act(a);
        if (!asked.actions.empty()) {
            m_lastTakenMs = std::chrono::duration<double, std::milli>(now() - asked.lastQueuedAt).count();
            m_lastTakenId = asked.actions.back().id;
        }
    }

    void insert(std::vector<Engine::Block> &blocks) {
        for (const Engine::Block &block : blocks) {
            if (block.frames() == 0) continue;
            audio_chunk *chunk = insert_chunk(block.samples.size());
            chunk->set_data(block.samples.data(), block.frames(), block.channels, block.rate, block.config);
        }
    }

    void publish() {
        // Waiting for a pre-roll's start the audio waiting counts negative: none
        const double ahead = std::max(0.0, m_engine.aheadSeconds());
        m_latency.store(ahead, std::memory_order_relaxed);
        deck().publish([&](LoopStatus &s) {
            s.epoch = m_engine.epoch();
            s.synced = m_engine.synced();
            s.startTime = m_engine.startTime();
            s.pristine = m_engine.pristine();
            s.live = m_engine.live();
            s.looping = m_engine.looping();
            s.rate = m_engine.rate();
            s.loopStart = m_engine.loopStart();
            s.loopEnd = m_engine.loopEnd();
            s.bufferedFrom = m_engine.bufferedFrom();
            s.bufferedTo = m_engine.bufferedTo();
            s.outSeconds = m_engine.outSeconds();
            s.ahead = ahead;
            s.blockSeconds = m_blockSeconds;
            s.lastTakenMs = m_lastTakenMs;
            s.lastTakenId = m_lastTakenId;
            s.boundArmId = m_engine.boundArmId();
            s.lastActionId = m_engine.lastActionId();
            s.rejectedId = m_engine.rejectedId();
            s.prerollMs = m_prerollMs;
            if (m_engine.version() != m_publishedVersion) {
                m_publishedVersion = m_engine.version();
                s.timeline = m_engine.timeline();
            }
        });
    }

    Engine m_engine;
    double m_blockSeconds = 0.0;
    double m_lastTakenMs = 0.0;
    uint64_t m_lastTakenId = 0;
    std::atomic<double> m_latency{ 0.0 };
    uint64_t m_syncSerial = 0;
    uint64_t m_publishedVersion = UINT64_MAX;
    // A pre-roll from its seek (flush) to its first frame out
    bool m_prerollWaiting = false;
    MonoTime m_prerollFrom{};
    double m_prerollMs = 0.0;
    dsp_track_t m_file;
    bool m_sawFile = false;
};

dsp_factory_nopreset_t<dsp_beat_loop> g_beat_loop_factory;

visualisation_stream::ptr g_clock;
service_ptr g_liveEdit;
bool g_liveEditMissing = false;
TimerToken g_liveEditWatch;
bool g_quitting = false;

void holdLiveEdit(bool want);

// While the hint is held, a look twice per kFreshSeconds: it goes once no
// seekbar's low latency is on (the last one lapsed: it went away or
// stopped its checks without saying so)
void watchLiveEdit() {
    if (g_liveEditWatch) return;
    g_liveEditWatch = services().executor->after(std::chrono::duration_cast<Millis>(std::chrono::duration<double>(kFreshSeconds / 2.0)), [] {
        g_liveEditWatch.reset();
        if (g_liveEdit.is_valid()) holdLiveEdit(deck().lowLatencyOn(now()));
    });
}

// Main thread: foobar2000's low-latency hint, held while a seekbar wants it
void holdLiveEdit(bool want) {
    if (!want || g_quitting) {
        g_liveEdit.release();
        return;
    }
    if (!g_liveEdit.is_valid() && !g_liveEditMissing) {
        try {
            dsp_config_manager_v3::ptr manager;
            if (dsp_config_manager_v3::tryGet(manager)) g_liveEdit = manager->acquire_live_edit_scope();
            else {
                g_liveEditMissing = true;
                FB2K_console_formatter() << "[WaveSeek] Beat loop: this foobar2000 has no low-latency hint; changes to a "
                                            "loop are heard after the output buffer (Preferences > Playback > Output)";
            }
        } catch (...) {
            g_liveEditMissing = true;
        }
    }
    if (g_liveEdit.is_valid()) watchLiveEdit();
}

} // namespace

namespace beatloop {

void setInChain(bool on) {
    try {
        auto manager = dsp_config_manager::get();
        dsp_preset_impl present;
        const bool inChain = manager->core_query_dsp(guid_beat_loop_dsp, present);
        if (on == inChain) return;
        if (on) {
            dsp_preset_impl preset;
            preset.set_owner(guid_beat_loop_dsp);
            preset.set_data(nullptr, 0);
            manager->core_enable_dsp(preset, dsp_config_manager::default_insert_first);
            FB2K_console_formatter() << "[WaveSeek] Beat loop DSP added to the playback chain (mixer controls)";
        } else {
            manager->core_disable_dsp(guid_beat_loop_dsp);
            FB2K_console_formatter() << "[WaveSeek] Beat loop DSP removed from the playback chain";
        }
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[WaveSeek] Beat loop DSP: " << e.what();
    }
}

bool running() {
    return g_instances.load() > 0;
}

uint64_t armSeek(double target, const LoopAction *then, double playFrom) {
    return deck().armSeek(target, then, playFrom, now());
}

uint64_t act(LoopAction action) {
    return deck().act(action, now());
}

void sync(uint64_t epoch, double t0) {
    deck().sync(epoch, t0);
}

Status status() {
    return deck().status();
}

double playedSinceSeek() {
    if (g_quitting) return NAN;
    try {
        if (!g_clock.is_valid()) visualisation_manager::get()->create_stream(g_clock, 0);
        double seconds = 0.0;
        if (g_clock.is_valid() && g_clock->get_absolute_time(seconds)) return seconds;
    } catch (...) {
    }
    return NAN;
}

void releaseClock() {
    g_clock.release();
}

void setLowLatency(const void *owner, bool on) {
    holdLiveEdit(deck().setLowLatency(owner, on, now()));
}

void setReserve(const void *owner, double seconds, double aheadCap) {
    deck().setReserve(owner, seconds, aheadCap, now());
}

void clearReserve(const void *owner) {
    deck().clearReserve(owner, now());
}

void applyMixerBuffer(bool mixerOn, int mixerMs) {
    try {
        output_manager_v2::ptr manager;
        if (!output_manager_v2::tryGet(manager)) return;
        outputCoreConfig_t config = manager->getCoreConfig();
        const MixerBuffer change = mixerBuffer(mixerOn, mixerMs, config.m_buffer_length,
                                               settingsStore().getInt(settings::kKeyMixerSavedBufferMs, 0));
        if (change.save) settingsStore().setInt(settings::kKeyMixerSavedBufferMs, *change.save);
        if (!change.seconds) return;
        config.m_buffer_length = *change.seconds;
        manager->setCoreConfig(config);
        if (mixerOn && mixerMs > 0) {
            FB2K_console_formatter() << "[WaveSeek] Mixer: output buffer " << mixerMs << " ms while the mixer is on (yours, "
                                     << change.ownMs << " ms, comes back when it goes off)";
        } else {
            FB2K_console_formatter() << "[WaveSeek] Mixer off: output buffer back to " << change.ownMs << " ms";
        }
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[WaveSeek] Mixer output buffer: " << e.what();
    }
}

int outputBufferMs() {
    try {
        output_manager::ptr manager;
        if (!fb2k::std_api_try_get(manager)) return 0;
        return static_cast<int>(std::lround(manager->getCoreConfig().m_buffer_length * 1000.0));
    } catch (...) {
        return 0;
    }
}

void shutdown() {
    g_quitting = true;
    g_liveEditWatch.reset();
    g_clock.release();
    g_liveEdit.release();
}

} // namespace beatloop

JL_COMPONENT_END
