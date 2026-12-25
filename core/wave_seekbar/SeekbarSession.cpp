#include "wave_seekbar/SeekbarSession.h"
#include "common/Numbers.h"

#include <algorithm>
#include <chrono>
#include <cmath>

JL_COMPONENT_BEGIN(wave_seekbar)

using namespace settings;

SeekbarSession::SeekbarSession(SeekbarScene &scene, SessionSource &source, SessionWindow &window, HostSlot slot, const Services &services,
                               DesignPanel *designs)
    : _scene(scene), _source(source), _window(window), _designs(designs), _clock(services.clock), _store(services.settings), _executor(services.executor), _log(services.log),
      _presentation(presentationFor(slot)) {
    if (inShell(slot)) _log->line(std::string("JL Shell slot: ") + slotName(slot));
    if (_designs) _designs->failed = [this](const std::string &message) { designFailed(message); };
}

SeekbarSession::~SeekbarSession() {
    stopChecks();
    if (_designs) {
        _designs->failed = nullptr;
        _designs->close();
    }
    _scene.forgetData();
}

// MARK: - The panel

// Light or Dark pins the panel's appearance, so the colours, the overlays'
// text and the glass all follow it. In a JL Shell slot the stored choice is
// ignored (kept for classic layouts): the seekbar follows the shell's window,
// so it never draws dark colours on a light bar.
void SeekbarSession::applyLook() {
    const std::int64_t mode = _presentation.colourPin == ColourPin::Honour ? _store->getInt(kKeyColorMode, kDefaultColorMode) : ColorModeSystem;
    _window.pinAppearance(mode == ColorModeLight ? ColorModeLight : mode == ColorModeDark ? ColorModeDark : ColorModeSystem);
    updateDesign();
    showBlur();
}

void SeekbarSession::showBlur() {
    _window.showBlur(!_scene.designActive() && _presentation.ownBlur && _store->getBool(kKeyGlassBackground, kDefaultGlassBackground));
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
    if (!_source.hasTrack()) {
        if (!_waveform) _source.join();
    } else if (!_waveform) {
        _source.requestWaveform();
        startWatchdog();
    }
    // Hidden, or taken out and put back, while a track plays
    if (_source.hasTrack() && !_paused && !_checking) {
        startChecks();
        checkPosition();
    }
}

void SeekbarSession::uncovered() {
    if (!_window.inSight()) return;
    if (_checking) checkPosition();
    _window.redraw();       // what was not drawn meanwhile
}

void SeekbarSession::settingsChanged() {
    applyLook();
    applyLockedSize();          // following the screen switched on or off
    applyMixerAudio();
    if (!wantsBeatGrid(*_store)) dropGrid();
    else if (!_grid) fetchGrid();
    if (!zoomDetailEnabled(*_store)) dropDetail();
    else if (_design.empty() && !_detail && _waveform && _source.hasTrack()) _source.requestDetail();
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
    dropFeatures();
    _paused = false;
    _scene.setDuration(duration);
    _scene.setTagBpm(bpm);
    _scene.setPosition(0.0);
    noteTime(0.0);
    _scene.setPlaying(true);
    _scene.setWaveform(nullptr);
    _waveform.reset();
    _scene.setAnalyzing(true);
    showDesign();
    _window.redraw();

    if (_source.hasTrack()) {
        _retries = 0;
        _source.requestWaveform();
        startWatchdog();
    }
    startChecks();
}

void SeekbarSession::stopped(bool startingAnother) {
    dropDetail();
    dropGrid();
    dropFeatures();
    if (_designs) _designs->releaseAudio();
    _paused = false;
    stopChecks();
    _watchdog.reset();
    _scene.setDuration(0.0);
    _scene.setPosition(0.0);
    noteTime(0.0);
    _scene.setPlaying(false);
    _scene.setWaveform(nullptr);
    _waveform.reset();
    if (startingAnother && _scene.designActive() && !_quitting) {
        // The design's background until the next track is open, without Classic in between
        _scene.setDesignWaiting(true);
        _opening = _executor->after(kOpeningTime, [this] { showDesign(); }, WhileTracking::Wait);
    } else {
        showDesign();
    }
    _window.redraw();
}

void SeekbarSession::noteTime(double seconds) {
    _shownTime = seconds;
    _shownAt = _clock->awake();
}

// Where playback is now, going on from the last position check
double SeekbarSession::timeShown() const {
    if (!_scene.isPlaying()) return _shownTime;
    const double now = _shownTime + std::chrono::duration<double>(_clock->awake() - _shownAt).count();
    return std::min(now, std::max(_shownTime, _scene.trackDuration()));
}

// The cursor to the time shown, redrawn when that can be seen
void SeekbarSession::moveCursor() {
    if (!(_scene.trackDuration() > 0)) return;
    const double position = _shownTime / _scene.trackDuration();
    if (_scene.designActive()) {
        _scene.moveDesignCursor(position);
    } else if (_scene.changesAt(_shownTime)) {
        _scene.setPosition(position);
        _window.redraw();
    }
}

void SeekbarSession::showPosition(double seconds) {
    if (!(_scene.trackDuration() > 0)) return;
    _scene.setPosition(seconds / _scene.trackDuration());
    _window.redraw();
}

void SeekbarSession::seeked(double seconds) {
    // The seekbar's own seek: the cursor shows where it plays from, not an
    // earlier start (a pre-roll)
    const double shown = _scene.position() * _scene.trackDuration();
    if (_scene.mixer().ownSeekPending(seconds)) {
        noteTime(shown);
        if (designOpen()) _designs->setPosition(shown, _scene.isPlaying());
        return;
    }
    if (!(_scene.trackDuration() > 0)) return;
    if (designOpen()) {
        // The seekbar's own seek (a beat jump, a loop's wrap) shows already; a click has told the design itself
        if (std::fabs(shown - seconds) < 0.1) _designs->jump(seconds);
        else _designs->seek(timeShown(), seconds);
    }
    noteTime(seconds);
    showPosition(seconds);
}

void SeekbarSession::playbackTime(double seconds) {
    noteTime(_scene.mixer().displayedTimeFor(seconds));
    showPosition(_shownTime);
}

void SeekbarSession::paused(bool on) {
    _paused = on;
    // Where it is now, not where the last position check found it
    if (const double now = _source.playbackTime(); std::isfinite(now)) {
        noteTime(_scene.mixer().displayedTimeFor(now));
        moveCursor();
    }
    _scene.setPlaying(!on);
    if (designOpen()) _designs->setPosition(_shownTime, !on);
    if (on) stopChecks();
    else startChecks();
}

// While a design runs its own clock it only needs correcting. Classic's
// cursor, the mixer's loops and a time chip on the move need every frame.
bool SeekbarSession::slowChecksDo() const {
    return _scene.designActive() && !mixerOn(*_store) && !_store->getBool(kKeyCursorTime, kDefaultCursorTime);
}

void SeekbarSession::startChecks() {
    _checking = true;
    _slow = slowChecksDo();
    _window.startChecks(_slow);
}

void SeekbarSession::stopChecks() {
    if (!std::exchange(_checking, false)) return;
    _scene.mixer().checksStopped();
    _window.stopChecks();
}

void SeekbarSession::checkPosition() {
    if (_paused) return;
    const bool inSight = _window.inSight();
    if (inSight) {
        _window.keepOnPixels();
        if (_scene.designActive()) placeDesign();
    }
    try {
        const std::optional<double> now = _source.playingAt();
        if (!now) return;
        // A beat loop keeps going while the panel is out of sight
        _scene.mixer().check(*now);
        noteTime(_scene.mixer().displayedTimeFor(*now));
        if (designOpen() && _scene.trackDuration() > 0) _designs->setPosition(_shownTime, true);
        if (inSight) moveCursor();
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
        if (!_features) {       // no analysis for a design either
            _featuresFailed = true;
            showDesign();
        }
    } else {
        auto copy = std::make_unique<WaveformData>(*data);
        _scene.setWaveform(copy.get());     // before the old one goes
        _waveform = std::move(copy);
        if (!_design.empty()) {
            if (!_features && !_featuresFailed && _source.hasTrack()) _source.requestFeatures();
        } else if (!_detail && _source.hasTrack() && zoomDetailEnabled(*_store)) {
            _source.requestDetail();
        }
        if (!_grid) fetchGrid();
    }
    _window.redraw();
}

// May come before or after the waveform
void SeekbarSession::detail(std::shared_ptr<const WaveformDetail> detail) {
    if (!detail || !zoomDetailEnabled(*_store)) return;
    if (_scene.designActive() && _features) return;     // Classic asks for it again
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
    // Asked again at every change of a setting: each answer is printed once
    const GridState state = _source.gridState();
    if (state == GridState::None) return;
    const bool noted = _gridNoted == state;
    _gridNoted = state;
    switch (state) {
        case GridState::Ready: {
            const auto grid = std::make_shared<PhraseGrid>();
            if (!_source.readGrid(*grid)) return;
            _scene.setPhraseGrid(grid.get());       // before the old one goes
            _grid = grid;
            updateDesignGrid();
            // Rounded as the console always had it: 128.005 is 128.01
            _log->line("Beat grid: " + num::fixed(std::round(grid->summary.bpm * 100.0) / 100.0, 2) + " BPM, " + std::to_string(grid->bars.size()) +
                       " bars, " + std::to_string(grid->sections.empty() ? 1 : grid->sections.size()) + " grid(s)");
            break;
        }
        case GridState::NotAnalysed:
            _source.requestGrid();
            if (!noted) _log->line("Beat grid: asked BPM Analyzer for this track");
            break;
        case GridState::Unavailable:
            if (!noted) _log->line("Beat grid: none for this track (no steady beat, or analysis failed)");
            break;
        case GridState::None:
        case GridState::Coming:
            break;
    }
}

void SeekbarSession::dropGrid() {
    _scene.setPhraseGrid(nullptr);
    _grid.reset();
    _gridNoted.reset();
}

void SeekbarSession::gridReady() {
    fetchGrid();
    updateDesignGrid();
}

// MARK: - The GPU design

// The chosen design, or Classic: from the settings, the track (no features:
// Classic for it) and whether the design could be drawn
void SeekbarSession::updateDesign() {
    if (!_designs || _quitting) return;
    const std::string chosen = _designs->chosen();
    std::string reason;
    const bool available = !chosen.empty() && _designs->available(reason);
    if (chosen.empty()) _failedDesign.clear();      // Classic, then the design again: another try
    if (!chosen.empty() && chosen != _failedDesign) {
        _failedDesign.clear();
        if (!available) {
            _failedDesign = chosen;
            _log->line(_designs->title(chosen) + " can't be drawn on this " + _designs->computer() + ", drawing Classic: " + reason);
        }
    }
    const std::string before = std::exchange(_design, _failedDesign.empty() ? chosen : std::string());
    // For all seekbars: one that failed must not stop the others' analysis
    _source.wantFeatures(available);

    if (_design.empty()) {
        closeDesign();
        _features.reset();      // asked for again when a design is back
        showDesign();
        return;
    }
    if (_designs->isOpen()) _designs->setDesign(_design);
    else if (_design != before) _designs->prepare(_design);
    // The waveform's own scan brings them when it is still running
    if (!_features && !_featuresFailed && _waveform && _source.hasTrack()) _source.requestFeatures();
    showDesign();
}

// The design takes the view while a track is there that has features, or may get them
void SeekbarSession::showDesign() {
    if (!_designs) return;
    _opening.reset();
    const bool active = !_design.empty() && _source.hasTrack() && _scene.trackDuration() > 0 && !_featuresFailed;
    const bool changed = _scene.designActive() != active;
    const bool opened = active && !_designs->isOpen();
    if (opened) {
        _designs->open();
        _designs->setFeatures(_features);
        _designs->setDesign(_design);
    }
    if (_designs->isOpen()) _designs->show(active);
    _scene.setDesignActive(active);
    _scene.setDesignWaiting(active && !_features);
    if (active) {
        _idleDesign.reset();
        placeDesign();
        if (opened) {
            coloursChanged();
            _scene.tellMouse();
        }
        updateDesignGrid();
        _designs->setDuration(_scene.trackDuration());
        _designs->setPosition(timeShown(), _scene.isPlaying());
        // The zoom's fine detail is Classic's; kept until it is certain the track is not drawn by it
        if (_features) dropDetail();
    } else {
        startIdleDesignTimer();
    }
    if (changed) {
        showBlur();
        _window.redraw();
        if (!active && !_detail && _waveform && _source.hasTrack() && zoomDetailEnabled(*_store)) _source.requestDetail();
    }
    // The design came or went, or a setting that needs quick checks changed
    if (_checking && _slow != slowChecksDo()) startChecks();
}

// Where the waveform is, so the design's cursor is where clicks and markers are
void SeekbarSession::placeDesign() {
    if (designOpen()) _designs->place(_scene.designRect());
}

void SeekbarSession::startIdleDesignTimer() {
    if (!designOpen() || _idleDesign || _quitting) return;
    _idleDesign = _executor->after(kIdleDesignTime, [this] {
        if (!_scene.designActive()) closeDesign();
    }, WhileTracking::Wait);
}

void SeekbarSession::closeDesign() {
    _idleDesign.reset();
    _designs->close();
}

void SeekbarSession::designFailed(const std::string &message) {
    if (_design.empty()) return;
    _log->line(_designs->title(_design) + " can't be drawn, drawing Classic: " + message);
    _failedDesign = _design;
    updateDesign();
    showBlur();
}

void SeekbarSession::features(FeaturesPtr features) {
    if (!_designs) return;
    if (features && !_designs->complete(*features)) features = nullptr;
    if (!features && _features) return;
    _featuresFailed = !features;
    if (!features && !_design.empty()) _log->line("No analysis for the design for this track, drawing Classic");
    _features = _design.empty() ? nullptr : std::move(features);     // a scan can end after the switch to Classic
    if (_designs->isOpen()) _designs->setFeatures(_features);
    showDesign();
}

void SeekbarSession::dropFeatures() {
    _features.reset();
    _featuresFailed = false;
    if (designOpen()) _designs->setFeatures(nullptr);
}

// BPM Analyzer's tempo when it has a grid (none is asked for), else the analysis' own
void SeekbarSession::updateDesignGrid() {
    if (!designOpen()) return;
    double bpm = 0.0, anchor = 0.0;
    PhraseGrid stored;
    const PhraseGrid *grid = _grid.get();
    if (!grid && _source.hasTrack() && _source.gridState() == GridState::Ready && _source.readGrid(stored)) grid = &stored;
    if (grid) {
        bpm = grid->summary.bpm;
        anchor = grid->summary.anchor_seconds;
    }
    _designs->setBeatGrid(bpm > 0.0 ? bpm : 0.0, anchor);
}

void SeekbarSession::willSeek(double seconds) {
    if (designOpen()) _designs->seek(timeShown(), seconds);
}

void SeekbarSession::mouseAt(std::optional<Point> at) {
    if (designOpen()) _designs->setMouse(at);
}

void SeekbarSession::coloursChanged() {
    if (designOpen()) _designs->setColours(_scene.colours());
}

void SeekbarSession::designParamsChanged() {
    if (!_design.empty() && designOpen()) _designs->setParams(_design);
}

void SeekbarSession::quit() {
    _quitting = true;
    _design.clear();
    _opening.reset();
    _idleDesign.reset();
    if (_designs) _designs->shutdown();
}

JL_COMPONENT_END
