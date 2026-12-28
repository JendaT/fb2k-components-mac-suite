#include "spectrum/SpectrumSession.h"

JL_COMPONENT_BEGIN(spectrum)

SpectrumSession::SpectrumSession(std::unique_ptr<SpectrumReader> reader, std::shared_ptr<const Clock> clock)
    : _engine(std::move(reader), std::move(clock)) {}

void SpectrumSession::apply(SettingsStore& store, int fittingBars) {
    _autoBars = getDisplaySettings(store).autoBars;
    _settings = getEngineSettings(store, fittingBars);
    _engine.configure(_settings);
}

void SpectrumSession::setFittingBars(int count) {
    if (!_autoBars || count == _settings.barCount) return;
    _settings.barCount = count;
    _engine.configure(_settings);
}

void SpectrumSession::start(double now) {
    stop();
    _lastFrame = 0;
    _startedAt = now;
}

void SpectrumSession::stop() {
    _seen = false;
    _startedAt = _shownAt = 0;
}

SpectrumSession::Frame SpectrumSession::frame(double now, bool visible, const std::function<bool()>& isPlaying) {
    constexpr double kLateMs = 250.0;
    const double dt = _lastFrame > 0 ? now - _lastFrame : 1.0 / 60.0;
    _lastFrame = now;
    if (!visible) { stop(); return {}; }
    if (!_seen) {
        _seen = true;
        _shownAt = _startedAt > 0 ? _startedAt : now;
        _startedAt = 0;
        _shownPlaying = isPlaying();
    }

    Frame out;
    const bool settling = _engine.isActive();     // the frame they settle in shows them at rest
    out.live = _engine.tick(dt);
    out.changed = out.live || settling || _engine.isActive();
    if (out.live && _shownAt > 0) {
        const double ms = (now - _shownAt) * 1000.0;
        if (_shownPlaying && ms > kLateMs) out.lateBy = static_cast<int>(ms);
        _shownAt = 0;
    }
    return out;
}

const std::vector<float>& SpectrumSession::side() const {
    static const std::vector<float> none;
    return _engine.side().size() == _engine.bars().size() ? _engine.side() : none;
}

JL_COMPONENT_END
