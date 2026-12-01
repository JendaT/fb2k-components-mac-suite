//
//  MVAudioFeed.mm
//  foo_jl_milkvanced_mac
//

#import "MVAudioFeed.h"
#import "MVConfig.h"
#import <QuartzCore/QuartzCore.h>
#include "../fb2k_sdk.h"
#include "../Core/AudioFeedCore.h"
#include <atomic>
#include <mutex>
#include <type_traits>

@interface MVAudioFeed ()
- (void)mv_setPlaying:(BOOL)playing;
@end

namespace {

const double kChunkSeconds = 1.0 / 60.0;
const size_t kMaxBufferedFrames = 8192;   // ~0.17 s at 48 kHz; older frames are dropped

class MVPlayObserver : public play_callback_impl_base {
public:
    explicit MVPlayObserver(MVAudioFeed *feed)
        : play_callback_impl_base(flag_on_playback_starting | flag_on_playback_stop | flag_on_playback_pause),
          m_feed(feed) {}
    void on_playback_starting(play_control::t_track_command, bool paused) override { [m_feed mv_setPlaying:!paused]; }
    void on_playback_stop(play_control::t_stop_reason) override { [m_feed mv_setPlaying:NO]; }
    void on_playback_pause(bool paused) override { [m_feed mv_setPlaying:!paused]; }
private:
    __weak MVAudioFeed *m_feed;
};

} // namespace

@implementation MVAudioFeed {
    service_ptr_t<visualisation_stream> _stream;
    MVPlayObserver *_observer;
    NSTimer *_timer;
    BOOL _shutDown;

    std::atomic<bool> _playing;
    std::atomic<double> _stoppedAt;

    std::mutex _bufferLock;
    std::vector<float> _buffer;   // interleaved stereo, guarded by _bufferLock

    audio_chunk_impl _chunk;      // main thread scratch
    std::vector<float> _floatScratch;
    std::vector<float> _stereoScratch;
}

- (instancetype)init {
    if ((self = [super init])) {
        _playing.store(false);
        _stoppedAt.store(CACurrentMediaTime());
        if (!g_mvShutDown.load()) {
            try {
                visualisation_manager::get()->create_stream(_stream, visualisation_manager::KStreamFlagNewFFT);
            } catch (...) {
                _stream.release();
            }
            try {
                auto pc = playback_control::get();
                _playing.store(pc->is_playing() && !pc->is_paused());
                _observer = new MVPlayObserver(self);
            } catch (...) {
                _observer = nullptr;
            }
        }
    }
    return self;
}

- (void)dealloc {
    [_timer invalidate];
    if (_observer && !g_mvShutDown.load()) delete _observer;   // after on_quit shutdown already deleted it
    _observer = nullptr;
}

- (BOOL)playing { return _playing.load(); }

- (double)stoppedAtTime { return _stoppedAt.load(); }

- (double)secondsSinceStopped {
    if (_playing.load()) return 0;
    return CACurrentMediaTime() - _stoppedAt.load();
}

- (void)mv_setPlaying:(BOOL)playing {
    if ((bool)playing == _playing.load()) return;
    if (!playing) _stoppedAt.store(CACurrentMediaTime());
    _playing.store(playing);
    if (self.onPlaybackStateChange) self.onPlaybackStateChange();
}

- (void)setPulling:(BOOL)pulling {
    if (_shutDown) pulling = NO;
    if (pulling == _pulling) return;
    _pulling = pulling;
    if (pulling) {
        __weak MVAudioFeed *weakSelf = self;
        _timer = [NSTimer timerWithTimeInterval:kChunkSeconds repeats:YES block:^(NSTimer *) {
            [weakSelf mv_pull];
        }];
        [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    } else {
        [_timer invalidate];
        _timer = nil;
        std::lock_guard<std::mutex> g(_bufferLock);
        _buffer.clear();
    }
}

- (void)mv_pull {
    if (_shutDown || g_mvShutDown.load() || !_stream.is_valid()) return;
    bool ok = false;
    try {
        double t = 0;
        if (_stream->get_absolute_time(t)) ok = _stream->get_chunk_absolute(_chunk, t - kChunkSeconds, kChunkSeconds);
    } catch (...) {
        ok = false;
    }
    if (!ok) return;   // no data -> no frames

    size_t frames = _chunk.get_sample_count();
    unsigned channels = _chunk.get_channels();
    const audio_sample *data = _chunk.get_data();
    if (!data || frames == 0 || channels == 0) return;

    const float *in = nullptr;
    if constexpr (std::is_same<audio_sample, float>::value) {
        in = reinterpret_cast<const float *>(data);   // only compiled path when audio_sample is float
    } else {
        _floatScratch.resize(frames * channels);
        for (size_t i = 0; i < frames * channels; i++) _floatScratch[i] = (float)data[i];
        in = _floatScratch.data();
    }
    milk::downmixToStereo(in, frames, channels, _stereoScratch);

    std::lock_guard<std::mutex> g(_bufferLock);
    _buffer.insert(_buffer.end(), _stereoScratch.begin(), _stereoScratch.end());
    if (_buffer.size() > kMaxBufferedFrames * 2)
        _buffer.erase(_buffer.begin(), _buffer.end() - (ptrdiff_t)(kMaxBufferedFrames * 2));
}

- (BOOL)copyLatestStereoFrames:(std::vector<float> &)out frames:(size_t *)frames {
    std::lock_guard<std::mutex> g(_bufferLock);
    out.swap(_buffer);
    _buffer.clear();
    if (frames) *frames = out.size() / 2;
    return out.empty() ? NO : YES;
}

- (void)shutdown {
    if (_shutDown) return;
    self.pulling = NO;
    _shutDown = YES;
    self.onPlaybackStateChange = nil;
    delete _observer;
    _observer = nullptr;
    _stream.release();
}

@end
