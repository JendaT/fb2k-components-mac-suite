//
//  PlaybackCallback.mm
//  foo_wave_seekbar_mac
//

#import "PlaybackCallback.h"
#import "../UI/WaveformSeekbarController.h"
#include "../Core/SdkNames.h"

namespace {

class ControllerListener final : public jl::wave_seekbar::PlaybackListener {
public:
    explicit ControllerListener(WaveformSeekbarController *controller) : _controller(controller) {}
    void onNewTrack(const metadb_handle_ptr &track, double duration, double bpm) override {
        [_controller handleNewTrack:track duration:duration bpm:bpm];
    }
    void onStop() override { [_controller handlePlaybackStop]; }
    void onSeek(double time) override { [_controller handleSeekToTime:time]; }
    void onPause(bool paused) override { [_controller handlePlaybackPause:paused]; }

private:
    __weak WaveformSeekbarController *_controller;
};

}  // namespace

void registerForPlayback(WaveformSeekbarController *controller) {
    jl::wave_seekbar::PlaybackEvents::instance().add((__bridge const void *)controller, std::make_shared<ControllerListener>(controller));
}

void unregisterFromPlayback(WaveformSeekbarController *controller) {
    jl::wave_seekbar::PlaybackEvents::instance().remove((__bridge const void *)controller);
}
