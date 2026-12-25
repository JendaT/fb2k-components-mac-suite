#include "wave_seekbar/SeekbarSession.h"
#include "common/Numbers.h"

#include <cmath>

JL_COMPONENT_BEGIN(wave_seekbar)

using namespace settings;

SeekbarSession::SeekbarSession(SeekbarScene &scene, SessionSource &source, SessionWindow &window, HostSlot slot, const Services &services)
    : _scene(scene), _source(source), _window(window), _store(services.settings), _executor(services.executor), _log(services.log),
      _presentation(presentationFor(slot)) {
    if (inShell(slot)) _log->line(std::string("JL Shell slot: ") + slotName(slot));
}

SeekbarSession::~SeekbarSession() {
    stopChecks();
    if (_detail) _scene.setDetail(nullptr);
    if (_grid) _scene.setPhraseGrid(nullptr);
    if (_waveform) _scene.setWaveform(nullptr);
}

// MARK: - The panel

// Light or Dark pins the panel's appearance, so the colours, the overlays'
// text and the glass all follow it. In a JL Shell slot the stored choice is
// ignored (kept for classic layouts): the seekbar follows the shell's window,
// so it never draws dark colours on a light bar.
void SeekbarSession::applyLook() {
    const std::int64_t mode = _presentation.colourPin == ColourPin::Honour ? _store->getInt(kKeyColorMode, kDefaultColorMode) : ColorModeSystem;
    _window.pinAppearance(mode == ColorModeLight ? ColorModeLight : mode == ColorModeDark ? ColorModeDark : ColorModeSystem);
    _window.showBlur(_presentation.ownBlur && _store->getBool(kKeyGlassBackground, kDefaultGlassBackground));
}

void SeekbarSession::begin() {
    for (const Side side : { Side::Width, Side::Height }) {
        if (!_presentation.honourLocks || !isLocked(*_store, side)) continue;
        locked(side) = true;
        _window.holdLength(side, lockedLength(side));
    }
    applyMixerAudio();
}

// A layout change tears a panel down and builds a fresh one. If the track's
// scan was in flight, its result went to the one that asked, and this one
// would sit on "Analyzing..." until the next track: ask again.
void SeekbarSession::appeared() {
    applyLockedSize();
    if (_waveform) return;
    if (!_source.hasTrack()) {
        _source.join();
    } else {
        _source.requestWaveform();
        startWatchdog();
    }
}

void SeekbarSession::settingsChanged() {
    applyLook();
    applyLockedSize();          // following the screen switched on or off
    applyMixerAudio();
    if (!wantsBeatGrid(*_store)) dropGrid();
    else if (!_grid) fetchGrid();
    if (!zoomDetailEnabled(*_store)) dropDetail();
    else if (!_detail && _waveform && _source.hasTrack()) _source.requestDetail();
}

// The mixer's gapless loop needs its DSP in the playback chain, and a short
// output buffer for changes to be heard at once
void SeekbarSession::applyMixerAudio() {
    _source.setMixerAudio(mixerOn(*_store), static_cast<int>(_store->getInt(kKeyMixerOutputBufferMs, kDefaultMixerOutputBufferMs)));
}

double SeekbarSession::lockedLength(Side side) { return settings::lockedLength(*_store, side, _window.screenLength(side)); }

void SeekbarSession::applyLockedSize() {
    for (const Side side : { Side::Width, Side::Height }) {
        if (locked(side)) _window.holdLength(side, lockedLength(side));
    }
}

// Locks to the current length, or lets go of it
void SeekbarSession::toggleLock(Side side) {
    locked(side) = !locked(side);
    if (locked(side)) {
        const double length = _window.length(side);
        _window.holdLength(side, length);
        lockLength(*_store, side, length, _window.screenLength(side));
    } else {
        _window.freeLength(side);
        unlockLength(*_store, side);
    }
}

std::vector<MenuItem> SeekbarSession::contextMenu() {
    _log->line("Context menu requested");
    std::vector<MenuItem> items;
    const auto add = [&](int id, const char *title, bool checked) {
        MenuItem &item = items.emplace_back();
        item.id = id;
        item.title = title;
        item.checked = checked;
    };
    // The locks write global settings: not offered in a JL Shell slot, which sizes the seekbar
    if (_presentation.showLockItems) {
        add(LockWidth, "Lock Width", locked(Side::Width));
        add(LockHeight, "Lock Height", locked(Side::Height));
        items.emplace_back().kind = MenuItem::Kind::Separator;
    }
    add(Preferences, "Preferences...", false);
    return items;
}

void SeekbarSession::chosen(int item) {
    switch (item) {
        case LockWidth: toggleLock(Side::Width); break;
        case LockHeight: toggleLock(Side::Height); break;
        case Preferences:
            _source.showPreferences();
            _window.raisePreferences();
            break;
        default: break;
    }
}

// MARK: - The player

void SeekbarSession::newTrack(double duration, double bpm) {
    dropDetail();
    dropGrid();
    _paused = false;
    _scene.setDuration(duration);
    _scene.setTagBpm(bpm);
    _scene.setPosition(0.0);
    _scene.setPlaying(true);
    _scene.setWaveform(nullptr);
    _waveform.reset();
    _scene.setAnalyzing(true);
    _window.redraw();

    if (_source.hasTrack()) {
        _retries = 0;
        _source.requestWaveform();
        startWatchdog();
    }
    startChecks();
}

void SeekbarSession::stopped() {
    dropDetail();
    dropGrid();
    _paused = false;
    stopChecks();
    _watchdog.reset();
    _scene.setDuration(0.0);
    _scene.setPosition(0.0);
    _scene.setPlaying(false);
    _scene.setWaveform(nullptr);
    _waveform.reset();
    _window.redraw();
}

void SeekbarSession::showPosition(double seconds) {
    if (!(_scene.trackDuration() > 0)) return;
    _scene.setPosition(seconds / _scene.trackDuration());
    _window.redraw();
}

void SeekbarSession::seeked(double seconds) {
    // The seekbar's own seek: the cursor shows where it plays from, not an
    // earlier start (a pre-roll)
    if (!_scene.mixer().ownSeekPending(seconds)) showPosition(seconds);
}

void SeekbarSession::playbackTime(double seconds) { showPosition(_scene.mixer().displayedTimeFor(seconds)); }

void SeekbarSession::paused(bool on) {
    _paused = on;
    _scene.setPlaying(!on);
    if (on) stopChecks();
    else startChecks();
}

void SeekbarSession::joined(bool paused) {
    _paused = paused;
    if (!paused) startChecks();
}

void SeekbarSession::startChecks() {
    _checking = true;
    _window.startChecks();
}

void SeekbarSession::stopChecks() {
    if (!std::exchange(_checking, false)) return;
    _scene.mixer().checksStopped();
    _window.stopChecks();
}

void SeekbarSession::checkPosition() {
    if (_paused) return;
    if (_window.inSight()) _window.keepOnPixels();
    try {
        const std::optional<double> now = _source.playingAt();
        if (!now) return;
        // A beat loop keeps going while the panel is out of sight
        _scene.mixer().check(*now);
        const double shown = _scene.mixer().displayedTimeFor(*now);
        if (_window.inSight() && _scene.changesAt(shown)) {
            _scene.setPosition(shown / _scene.trackDuration());
            _window.redraw();
        }
    } catch (...) {
        // The next check asks again
    }
}

// MARK: - The waveform

void SeekbarSession::waveform(const WaveformData *data) {
    _scene.setAnalyzing(false);
    _watchdog.reset();
    if (!data || !data->isValid()) {
        _scene.setWaveform(nullptr);
        _waveform.reset();
    } else {
        auto copy = std::make_unique<WaveformData>(*data);
        _scene.setWaveform(copy.get());     // before the old one goes
        _waveform = std::move(copy);
        if (!_detail && _source.hasTrack() && zoomDetailEnabled(*_store)) _source.requestDetail();
        if (!_grid) fetchGrid();
    }
    _window.redraw();
}

// May come before or after the waveform
void SeekbarSession::detail(std::shared_ptr<const WaveformDetail> detail) {
    if (!detail || !zoomDetailEnabled(*_store)) return;
    _scene.setDetail(detail.get());
    _detail = std::move(detail);
    _window.redraw();
}

void SeekbarSession::dropDetail() {
    if (!_detail) return;
    _scene.setDetail(nullptr);
    _detail.reset();
    _window.redraw();
}

void SeekbarSession::startWatchdog() {
    _watchdog = _executor->after(kAnalysisTimeout, [this] { analysisTimedOut(); }, WhileTracking::Wait);
}

void SeekbarSession::analysisTimedOut() {
    _watchdog.reset();
    if (!_scene.analyzing()) return;
    // A long stream downloads as it decodes and can take minutes
    if (_source.hasTrack() && _source.scanning()) {
        startWatchdog();
        return;
    }
    if (_source.hasTrack() && _retries < kAnalysisRetries) {
        ++_retries;
        _log->line("Analysis timed out, re-requesting waveform");
        _source.requestWaveform();
        startWatchdog();
        return;
    }
    _log->line("Analysis timed out, giving up on this track");
    waveform(nullptr);
}

// MARK: - The beat grid

// Fetched when stored, else asked for. Only once the seekbar's own scan of
// the track is done, so the decodes don't compete.
void SeekbarSession::fetchGrid() {
    if (!_source.hasTrack() || !_waveform || !wantsBeatGrid(*_store)) return;
    switch (_source.gridState()) {
        case GridState::Ready: {
            const auto grid = std::make_shared<PhraseGrid>();
            if (!_source.readGrid(*grid)) return;
            _scene.setPhraseGrid(grid.get());       // before the old one goes
            _grid = grid;
            // Rounded as the console always had it: 128.005 is 128.01
            _log->line("Beat grid: " + num::fixed(std::round(grid->summary.bpm * 100.0) / 100.0, 2) + " BPM, " + std::to_string(grid->bars.size()) +
                       " bars, " + std::to_string(grid->sections.empty() ? 1 : grid->sections.size()) + " grid(s)");
            break;
        }
        case GridState::NotAnalysed:
            _source.requestGrid();
            _log->line("Beat grid: asked BPM Analyzer for this track");
            break;
        case GridState::Unavailable:
            _log->line("Beat grid: none for this track (no steady beat, or analysis failed)");
            break;
        case GridState::None:
        case GridState::Coming:
            break;
    }
}

void SeekbarSession::dropGrid() {
    _scene.setPhraseGrid(nullptr);
    _grid.reset();
}

JL_COMPONENT_END
