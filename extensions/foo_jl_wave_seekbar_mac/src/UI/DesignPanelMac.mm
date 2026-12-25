//
//  DesignPanelMac.mm
//  foo_wave_seekbar_mac
//

#import "DesignPanelMac.h"
#include "Bridge.h"
#include "DesignList.h"
#include "GpuEngine.h"
#import "../../../../shared/ThemeColor.h"
#include "wave_seekbar/fb2k/SeekbarServices.h"

JL_COMPONENT_BEGIN(wave_seekbar)

using namespace waveseek::gpu;

MacDesignPanel::MacDesignPanel(NSView *container, NSView *seekbar) : _container(container), _seekbar(seekbar) {}
MacDesignPanel::~MacDesignPanel() { close(); }

std::string MacDesignPanel::chosen() {
    const DesignInfo *design = storedDesign(settingsStore(), designInfos());
    return design ? design->slug : std::string();
}

std::string MacDesignPanel::title(const std::string &design) {
    const DesignInfo *d = designInfo(design);
    return d ? d->title : design;
}

bool MacDesignPanel::available(std::string &reason) { return sharedDevice(&reason) != nil; }
bool MacDesignPanel::complete(const TrackFeatures &features) { return features.isValid(); }
void MacDesignPanel::prepare(const std::string &design) {
    compileProgramAsync(design, nullptr, [](ProgramPtr, const std::string &) {});
}

void MacDesignPanel::open() {
    if (_view) return;
    _view = [[GpuWaveView alloc] initWithFrame:_container.bounds];
    [_container addSubview:_view positioned:NSWindowBelow relativeTo:_seekbar];
    _view.onFailure = ^(NSString *message) {
        // The session may close the view, and with it this block, meanwhile
        const auto tell = failed;
        if (tell) tell(message.UTF8String);
    };
}

void MacDesignPanel::close() {
    _view.onFailure = nil;
    [_view shutdown];
    [_view removeFromSuperview];
    _view = nil;
    _audio.reset();
}

void MacDesignPanel::show(bool on) { _view.hidden = !on; }

void MacDesignPanel::place(const Rect &rect) {
    if (!_view) return;
    // On whole pixels: the ruler's height needn't be
    const NSRect frame = [_container backingAlignedRect:[_container convertRect:cg(rect) fromView:_seekbar]
                                                options:NSAlignAllEdgesNearest];
    if (!NSEqualRects(frame, _view.frame)) _view.frame = frame;
}

void MacDesignPanel::setDesign(const std::string &design) {
    const DesignInfo *d = designInfo(design);
    if (!d || !_view) return;
    if (!d->readsLiveData) {
        _view.liveData = nil;
        _audio.reset();
    } else if (!_audio) {
        _audio = std::make_shared<LiveData>();
        const std::weak_ptr<LiveData> audio = _audio;
        _view.liveData = ^BOOL(float *bands, float *stereo) {
            const auto live = audio.lock();
            return live && live->read(bands, stereo);
        };
    }
    _view.reducedQuality = storedReducedQuality(settingsStore());
    [_view setDesign:d->slug params:storedParams(settingsStore(), *d)];
}

void MacDesignPanel::setParams(const std::string &design) {
    if (const DesignInfo *d = designInfo(design)) [_view setParams:storedParams(settingsStore(), *d)];
}

void MacDesignPanel::setColours(const settings::ColourPair &colours) {
    [_view setBackgroundColor:JLColorFromARGB(colours.background) waveColor:JLColorFromARGB(colours.wave) highlightColor:nil];
}

void MacDesignPanel::setMouse(std::optional<Point> at) {
    if (at) [_view setMousePoint:[_view convertPoint:cg(*at) fromView:_seekbar]];
    else [_view clearMouse];
}

void MacDesignPanel::setFeatures(FeaturesPtr features) { [_view setFeatures:std::move(features)]; }
void MacDesignPanel::setDuration(double seconds) { _view.trackDuration = seconds; }
void MacDesignPanel::setPosition(double seconds, bool playing) { [_view setPosition:seconds playing:playing]; }
void MacDesignPanel::seek(double from, double to) { [_view seekFrom:from to:to]; }
void MacDesignPanel::jump(double to) { [_view jumpTo:to]; }
void MacDesignPanel::setBeatGrid(double bpm, double anchorSeconds) { [_view setBeatGridBpm:bpm anchor:anchorSeconds]; }

void MacDesignPanel::releaseAudio() {
    if (_audio) _audio->release();
}

void MacDesignPanel::shutdown() {
    [_view shutdown];
    if (_audio) _audio->shutdown();
}

JL_COMPONENT_END
