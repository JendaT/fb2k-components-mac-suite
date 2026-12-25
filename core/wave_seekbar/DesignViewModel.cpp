//
//  DesignViewModel.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/DesignViewModel.h"

#include <algorithm>
#include <cmath>
#include <utility>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

constexpr double kFrameRate = 60;           // a second, or as near as the screen's own rate divides
constexpr double kReducedScale = 1.5;       // pixels a point at reduced quality
constexpr double kSettleTime = 3.0;         // frames after the last change while paused
constexpr double kResizeQuiet = 0.1;        // a new size is taken once it stands still
constexpr double kMaxStep = 0.05;           // seconds a design moves on in one frame
constexpr double kMaxDrift = 0.15;          // seconds the clock smooths out
constexpr double kSeekGuard = 1.0;          // positions from before a seek may still arrive
constexpr double kMinWidth = 64, kMinHeight = 16;   // pixels; below that only the background
constexpr double kMaxTargetWidth = 8192;    // the designs' tables cover this much
constexpr double kMaxTargetPixels = 6000000;        // full-size half-float layers stay under 50 MB each

}  // namespace

DesignViewModel::DesignViewModel(DesignViewPlatform &platform, bool canDraw) : _platform(platform), _canDraw(canDraw), _rate(kFrameRate) {
    const FrameInput defaults;
    _background = defaults.background;
    _accent = defaults.accent;
    _hot = defaults.hot;
}

void DesignViewModel::shutdown() {
    _shutdown = true;
    stopTicking();
}

// ---------- the view ----------

void DesignViewModel::movedToWindow() {
    stopTicking();
    updateRate();
    sizeChanged();
}

void DesignViewModel::screenChanged() { updateRate(); }

void DesignViewModel::visibilityChanged(bool mayShow) {
    if (mayShow) touch();
    else updateTicking();
}

void DesignViewModel::sizeChanged() {
    _resizedAt = _platform.now();
    touch();
}

// The target follows the view once its size stands still; until then the last
// size is drawn and the platform stretches it. False when the view is too small.
bool DesignViewModel::fitTarget(double now) {
    const DesignViewPlatform::Surface surface = _platform.surface();
    const double screen = surface.scale > 0 ? surface.scale : 1;
    const double density = _reduced && !_nativeResolution ? std::min(screen, kReducedScale) : screen;
    if (!(surface.size.w * screen >= kMinWidth && surface.size.h * screen >= kMinHeight)) return false;
    const double w = surface.size.w * density, h = surface.size.h * density;
    // Very large panels are drawn coarser
    const double shrink = std::min({ 1.0, kMaxTargetWidth / w, kMaxTargetWidth / h, std::sqrt(kMaxTargetPixels / (w * h)) });
    const auto side = [shrink](double length) { return static_cast<std::size_t>(std::max(kMinHeight, std::floor(length * shrink + 0.01))); };
    const PixelSize size{ side(w), side(h) };
    if (size == _target && _targetScale == density * shrink) {
        _qualityChanged = false;
        return true;
    }
    if (_target.width > 0 && (surface.resizing || now - _resizedAt < kResizeQuiet)) return true;
    if (_qualityChanged && _design && _features) _platform.warmUp();
    _qualityChanged = false;
    _target = size;
    _targetScale = density * shrink;
    _platform.resizeTarget(size);
    return true;
}

void DesignViewModel::setReducedQuality(bool reduced) {
    if (reduced == _reduced) return;
    _reduced = reduced;
    _qualityChanged = true;
    updateRate();
    touch();
}

// ---------- the design ----------

void DesignViewModel::setDesign(const std::string &design, const std::vector<float> &params) {
    if (_shutdown) return;
    _slugParams = params;
    if (design == _slug && !_failed) {
        if (!_compiling) setParams(params);
        return;
    }
    _slug = design;
    _failed = false;
    _compiling = true;
    _platform.compile(design, ++_generation);
}

void DesignViewModel::compiled(CompiledDesignPtr design, const std::string &error, std::uint64_t generation) {
    if (_shutdown || generation != _generation) return;
    _compiling = false;
    if (!design) {
        drawingFailed(error, generation);
        return;
    }
    _design = std::move(design);
    _nativeResolution = _design->design.info.nativeResolution;
    _qualityChanged = false;            // it starts from zero anyway
    _designGeneration = generation;
    _params = {};
    setParams(std::vector<float>(_slugParams));
    touch();
}

void DesignViewModel::drawingFailed(const std::string &message, std::uint64_t generation) {
    if (_shutdown || _failed) return;
    if (generation != _generation) {        // of the previous design; the new one gets its chance
        if (generation == _designGeneration) _design = nullptr;
        touch();
        return;
    }
    _failed = true;
    _design = nullptr;
    stopTicking();
    _platform.failed(message);
}

void DesignViewModel::setParams(const std::vector<float> &params) {
    _slugParams = params;
    if (_compiling || !_design) return;     // taken when the design is there
    const std::vector<DesignParamInfo> &own = _design->design.info.params;
    std::array<float, kMaxParams> values{};
    for (std::size_t i = 0; i < own.size(); ++i) values[i] = i < params.size() && std::isfinite(params[i]) ? params[i] : own[i].fallback;
    if (values == _params) return;
    _params = values;
    touch();
}

// ---------- what it shows ----------

void DesignViewModel::setFeatures(FeaturesPtr features) {
    if (features && !features->isValid()) features = nullptr;
    if (features == _features) return;
    _features = std::move(features);
    _sinceSeek = 1000;
    if (!_features) _seekAt = -1000;        // another track: its positions are not from before a seek
    touch();
}

void DesignViewModel::setPosition(double seconds, bool playing) {
    if (!std::isfinite(seconds)) return;
    const double now = _platform.now();
    const bool toggled = playing != _playing;
    const bool stale = now - _seekAt < kSeekGuard && std::fabs(seconds - _position) > 0.5;
    if (!stale) {
        const bool moved = std::fabs(seconds - _position) > 0.001;
        _reported = seconds;
        _reportedAt = now;
        if (!playing || !_ticking) _position = seconds;
        if (moved && !playing) touch();
    }
    _playing = playing;
    if (toggled) {
        if (playing && stale) {
            _reported = _position;
            _reportedAt = now;
        }
        touch();
    }
}

void DesignViewModel::seek(double from, double to) {
    if (!std::isfinite(from) || !std::isfinite(to)) return;
    const double now = _platform.now();
    if (now - _seekAt < kSeekGuard && std::fabs(to - _seekTo) < 0.1) return;    // told again
    _seekFrom = from;
    _sinceSeek = 0;
    _seekAt = now;
    _seekTo = to;
    jump(to);
}

void DesignViewModel::jump(double seconds) {
    if (!std::isfinite(seconds)) return;
    _position = _reported = seconds;
    _reportedAt = _platform.now();
    touch();
}

void DesignViewModel::setMouse(std::optional<Point> at) {
    if (at == _mouse) return;
    _mouse = at;
    if (at) _lastMouse = *at;
    touch();
}

void DesignViewModel::setColours(std::optional<LinearColour> background, std::optional<LinearColour> wave, std::optional<LinearColour> highlight) {
    const LinearColour bg = background.value_or(_background), accent = wave.value_or(_accent);
    const LinearColour orange = luminance(bg) < kDarkLuminance ? LinearColour{ { 1.0f, 0.42f, 0.10f } } : LinearColour{ { 0.85f, 0.18f, 0.02f } };
    const LinearColour hot = highlight.value_or(orange);
    if (bg == _background && accent == _accent && hot == _hot) return;
    _background = bg;
    _accent = accent;
    _hot = hot;
    touch();
}

void DesignViewModel::setBeatGrid(double bpm, double anchor) {
    if (bpm == _bpm && anchor == _anchor) return;
    _bpm = bpm;
    _anchor = anchor;
    touch();
}

// ---------- frames ----------

bool DesignViewModel::shouldTick(double now) {
    if (_shutdown || _failed || !_canDraw || !_platform.shown()) return false;
    if (!_design || !_features) return !_blankShown;
    return _playing || now < _activeUntil;
}

// Something changed: draw, and while paused go on until it has settled
void DesignViewModel::touch() {
    _activeUntil = _platform.now() + kSettleTime;
    _blankShown = false;
    updateTicking();
}

// A whole share of the screen's rate, so that the frames are evenly spaced: 60
// on a 60 or 120 Hz screen, 75 on a 75 Hz one, 72 on 144. Half of it at reduced quality.
void DesignViewModel::updateRate() {
    const double screen = _platform.screenRate(), hz = screen > 0 ? screen : kFrameRate;
    double rate = hz / std::max(1.0, std::round(hz / kFrameRate));
    if (_reduced && rate >= 48) rate /= 2;          // a slow screen is spared the half
    if (rate == _rate) return;
    _rate = rate;
    if (_ticking) _platform.setRate(rate);
}

void DesignViewModel::updateTicking() {
    const double now = _platform.now();
    if (!shouldTick(now)) {
        stopTicking();
        return;
    }
    if (_ticking) return;
    _lastTick = _lastFrame = 0;
    if (_playing) _position = _reported + (now - _reportedAt);      // the clock stood still meanwhile
    _ticking = _platform.startTicking(_rate);
}

void DesignViewModel::stopTicking() {
    if (!_ticking) return;
    _ticking = false;
    _platform.stopTicking();
}

void DesignViewModel::advanceClock(double now) {
    const double step = _lastTick > 0 ? std::clamp(now - _lastTick, 0.0, 0.25) : 0;
    _lastTick = now;
    _sinceSeek = std::min(_sinceSeek + step, 1000.0);
    _hover += ((_mouse ? 1 : 0) - _hover) * std::min(1.0, step * 10);
    if (_hover < 0.001) _hover = 0;
    if (_playing) {
        const double due = _reported + (now - _reportedAt), off = due - (_position + step);
        _position = std::fabs(off) > kMaxDrift ? due : _position + step + off * std::min(1.0, step * 3);
    }
}

void DesignViewModel::tick(double now) {
    if (!shouldTick(now)) {
        stopTicking();
        return;
    }
    if (_lastFrame > 0 && now - _lastFrame < 0.85 / _rate) return;
    advanceClock(now);
    if (_platform.behind()) return;
    const bool fits = fitTarget(now);
    if (!fits && _target.width == 0) return;        // never had a size to draw at

    const bool draws = fits && _design && _features;
    if (!draws && _blankShown) return;
    auto job = std::make_shared<DesignFrameJob>();
    FrameInput &input = job->input;
    input.background = _background;
    if (draws) {
        if (_playing) _platform.readLive(_bands.data(), _samples.data());
        input.position = _position;
        input.dt = _lastFrame > 0 ? std::clamp(now - _lastFrame, 0.0, kMaxStep) : 1.0 / 60.0;
        input.sinceSeek = _sinceSeek;
        input.duration = _duration;
        input.seekFrom = _seekFrom / (_duration > 0 ? _duration : _features->duration);
        input.playing = _playing;
        input.scale = static_cast<float>(_targetScale);
        if (_mouse || _hover > 0) {                 // stays where it left while the hover fades
            const DesignViewPlatform::Surface surface = _platform.surface();
            const double y = surface.upwards ? surface.size.h - _lastMouse.y : _lastMouse.y;
            input.mouseX = static_cast<float>(_lastMouse.x / surface.size.w * static_cast<double>(_target.width));
            input.mouseY = static_cast<float>(y / surface.size.h * static_cast<double>(_target.height));
        }
        input.hover = static_cast<float>(_hover);
        input.bpm = _bpm;
        input.beatAnchor = _anchor;
        input.accent = _accent;
        input.hot = _hot;
        input.dark = luminance(_background) < kDarkLuminance;
        input.params = _params;
        input.liveSpec = _bands;
        input.liveWave = _samples;
        job->design = _design;
        job->features = _features;
    }
    _lastFrame = now;
    job->generation = _design ? _designGeneration : _generation;
    _platform.draw(std::move(job));
    if (!draws) _blankShown = true;
}

JL_COMPONENT_END
