//
//  PVSpectrumFeed.mm
//  foo_jl_playvanced_mac
//

#import "PVSpectrumFeed.h"
#include "../fb2k_sdk.h"
#include <algorithm>
#include <atomic>
#include <vector>

NSNotificationName const PVSpectrumPlayingDidChangeNotification = @"PVSpectrumPlayingDidChangeNotification";
NSNotificationName const PVSpectrumEnabledDidChangeNotification = @"PVSpectrumEnabledDidChangeNotification";
NSNotificationName const PVSpectrumOpacityDidChangeNotification = @"PVSpectrumOpacityDidChangeNotification";

static std::atomic<bool> g_pvShutDown{false};
static bool g_enabled = false, g_enabledLoaded = false;
static NSInteger g_opacity = 65;
static bool g_opacityLoaded = false;   // main thread only

namespace {

constexpr size_t kWindow = 512;
constexpr double kRate = 44100.0;

const char *const kOpacityKey = "foo_jl_playvanced.spectrum_opacity";   // int percent 10-100, default 65
const char *const kSpectrumKey = "foo_jl_playvanced.show_spectrum_v2";   // bool, default false (opt-in)

}

@interface PVSpectrumFeed ()
- (void)pv_setPlaying:(BOOL)playing;
- (void)pv_shutdown;
@end

namespace {

class PVPlayObserver : public play_callback_impl_base {
public:
    explicit PVPlayObserver(PVSpectrumFeed *feed)
        : play_callback_impl_base(flag_on_playback_starting | flag_on_playback_stop | flag_on_playback_pause),
          m_feed(feed) {}
    void on_playback_starting(play_control::t_track_command, bool paused) override { [m_feed pv_setPlaying:!paused]; }
    void on_playback_stop(play_control::t_stop_reason) override { [m_feed pv_setPlaying:NO]; }
    void on_playback_pause(bool paused) override { [m_feed pv_setPlaying:!paused]; }
private:
    __weak PVSpectrumFeed *m_feed;
};

}

@implementation PVSpectrumFeed {
    service_ptr_t<visualisation_stream> _stream;
    PVPlayObserver *_observer;
    BOOL _playing;
    BOOL _shutDown;
    audio_chunk_impl _chunk;
    std::vector<float> _mono;
}

+ (PVSpectrumFeed *)shared {
    static PVSpectrumFeed *feed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ feed = [[PVSpectrumFeed alloc] init]; });
    return feed;
}

+ (void)shutdownShared {
    g_pvShutDown.store(true);
    [[PVSpectrumFeed shared] pv_shutdown];
}

+ (BOOL)isShutDown { return g_pvShutDown.load(); }

+ (BOOL)spectrumEnabled {
    if (g_pvShutDown.load()) return NO;
    if (!g_enabledLoaded) {   // read once: this is polled every tick
        try { g_enabled = fb2k::configStore::get()->getConfigBool(kSpectrumKey, false); } catch (...) {}
        g_enabledLoaded = true;
    }
    return g_enabled ? YES : NO;
}

+ (void)setSpectrumEnabled:(BOOL)enabled {
    if (g_pvShutDown.load()) return;
    g_enabled = enabled;
    g_enabledLoaded = true;
    try { fb2k::configStore::get()->setConfigBool(kSpectrumKey, enabled); } catch (...) {}
    [[NSNotificationCenter defaultCenter] postNotificationName:PVSpectrumEnabledDidChangeNotification object:nil];
}

+ (NSInteger)spectrumOpacity {
    if (!g_opacityLoaded) {   // read once: this is polled every frame
        if (!g_pvShutDown.load()) {
            try { g_opacity = (NSInteger)fb2k::configStore::get()->getConfigInt(kOpacityKey, 65); } catch (...) {}
        }
        g_opacity = MAX(10, MIN(100, g_opacity));
        g_opacityLoaded = true;
    }
    return g_opacity;
}

+ (void)setSpectrumOpacity:(NSInteger)percent {
    if (g_pvShutDown.load()) return;
    g_opacity = MAX(10, MIN(100, percent));
    g_opacityLoaded = true;
    try { fb2k::configStore::get()->setConfigInt(kOpacityKey, g_opacity); } catch (...) {}
    [[NSNotificationCenter defaultCenter] postNotificationName:PVSpectrumOpacityDidChangeNotification object:nil];
}

- (instancetype)init {
    if ((self = [super init])) {
        if (!g_pvShutDown.load()) {
            try {
                auto pc = playback_control::get();
                _playing = pc->is_playing() && !pc->is_paused();
                _observer = new PVPlayObserver(self);
            } catch (...) {
                _observer = nullptr;
            }
        }
    }
    return self;
}

- (BOOL)playing { return _playing; }

- (void)pv_setPlaying:(BOOL)playing {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self pv_setPlaying:playing]; });
        return;
    }
    if (_shutDown || playing == _playing) return;
    _playing = playing;
    [[NSNotificationCenter defaultCenter] postNotificationName:PVSpectrumPlayingDidChangeNotification object:self];
}

- (void)pv_shutdown {
    if (_shutDown) return;
    _shutDown = YES;
    _playing = NO;
    delete _observer;
    _observer = nullptr;
    _stream.release();
}

- (void)releaseStream {
    if (_shutDown) return;
    _stream.release();
}

- (BOOL)copyWindow:(float *)out {
    if (_shutDown || g_pvShutDown.load() || !out) return NO;
    if (!_stream.is_valid()) {
        try {
            visualisation_manager::get()->create_stream(_stream, visualisation_manager::KStreamFlagNewFFT);
        } catch (...) {
            _stream.release();
        }
        if (!_stream.is_valid()) return NO;
    }

    const double dur = (double)kWindow / kRate;
    bool ok = false;
    try {
        double t = 0;
        if (_stream->get_absolute_time(t)) ok = _stream->get_chunk_absolute(_chunk, t - dur, dur);
    } catch (...) {
        ok = false;
    }
    if (!ok) return NO;

    const size_t frames = _chunk.get_sample_count();
    const unsigned channels = _chunk.get_channels();
    const audio_sample *data = _chunk.get_data();
    if (!data || frames == 0 || channels == 0) return NO;

    _mono.resize(frames);
    for (size_t i = 0; i < frames; i++) {
        double sum = 0;
        for (unsigned c = 0; c < channels; c++) sum += data[i * channels + c];
        _mono[i] = (float)(sum / channels);
    }

    // The chunk covers the time 512 samples at 44.1 kHz do; linearly resample it to exactly
    // 512 samples so band frequencies match at any output rate.
    if (frames == kWindow) {
        std::copy(_mono.begin(), _mono.end(), out);
    } else {
        for (size_t i = 0; i < kWindow; i++) {
            double pos = (double)i * (double)(frames - 1) / (double)(kWindow - 1);
            if (frames == 1) pos = 0;
            size_t i0 = (size_t)pos;
            size_t i1 = std::min(i0 + 1, frames - 1);
            float f = (float)(pos - (double)i0);
            out[i] = _mono[i0] + (_mono[i1] - _mono[i0]) * f;
        }
    }
    return YES;
}

@end
