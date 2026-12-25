//
//  MixerController.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/MixerController.h"
#include "wave_seekbar/SeekbarSettings.h"

#include <algorithm>
#include <chrono>
#include <limits>
#include <string>
#include <utility>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

constexpr double kLoopLookahead = 2.5 / 60.0;   // the loop's end within 2.5 position checks: seek on time
constexpr double kSeekLanded = 0.15;            // the playback position this near a seek's target shows it
constexpr double kSeekTimeout = 1.0;            // a seek not shown by then is taken as done
constexpr double kDeckMargin = 0.05;            // a splice target this far inside the DSP's audio, at least
// The decode-ahead reserve while the mixer has the track's beats: 32 beats
// and 2 s, at least 20 s. The audio decoded ahead (the reserve's, or while
// hovering) stays under half of what is left of the track before its last
// kAheadEndSeconds, so it drains towards the end and the next track starts live.
constexpr double kReserveBeats = 32.0;
constexpr double kReserveExtraSeconds = 2.0;
constexpr double kReserveMinSeconds = 20.0;
constexpr double kAheadEndSeconds = 20.0;
// A seek of our own with the mixer's beats starts this much before its
// target (32 beats and 1 s, at most 30 s): the DSP keeps that audio as
// history without playing it, so a jump back right after the seek is a splice
constexpr double kPrerollBeats = 32.0;
constexpr double kPrerollExtraSeconds = 1.0;
constexpr double kPrerollMaxSeconds = 30.0;

LoopAction makeAction(LoopAction::Kind kind, double start, double end, double to) {
    LoopAction a;
    a.kind = kind;
    a.start = start;
    a.end = end;
    a.to = to;
    return a;
}

std::string wholeMs(double ms) { return std::to_string(std::llround(ms)); }

}  // namespace

std::string consoleNumber(double value, int places) {
    std::string out;
    if (value < 0) {
        out = "-";
        value = -value;
    }
    const double scale = std::pow(10.0, static_cast<double>(places));
    const double scaled = std::floor(value * scale + 0.5);
    int64_t whole = 0;
    if (scaled >= 9223372036854775808.0) whole = std::numeric_limits<int64_t>::max();
    else if (!std::isnan(scaled)) whole = static_cast<int64_t>(scaled);
    std::string digits = std::to_string(whole);
    const size_t decimals = static_cast<size_t>(std::max(0, places));
    if (digits.size() <= decimals) digits.insert(0, decimals + 1 - digits.size(), '0');
    if (decimals > 0) digits.insert(digits.size() - decimals, ".");
    return out + digits;
}

MixerController::MixerController(MixerHost &host, MixerDeck &deck, std::shared_ptr<Clock> clock,
                                 std::shared_ptr<Executor> executor, std::shared_ptr<SettingsStore> settings,
                                 std::shared_ptr<Log> log)
    : _host(host), _deckWay(deck), _clock(std::move(clock)), _executor(std::move(executor)), _settings(std::move(settings)),
      _log(std::move(log)) {}

MixerController::~MixerController() {
    checksStopped();
}

void MixerController::configure(bool chosen, int beatSize, bool snap, bool followGrid) {
    _chosen = chosen;
    _follow = followGrid;
    _beatSize = beatSize;
    _snap = snap;
    if (!chosen) endLoop();
}

void MixerController::setGrid(std::shared_ptr<const MixerGrid> grid) {
    _grid = std::move(grid);
    _beatsStale = _grid != nullptr;
    _beats.clear();
    endLoop();   // its beats are another grid's, or none
}

// Every beat of the grid; a new list ends the loop, whose beats were the old one's
const std::vector<double> &MixerController::beats() {
    const double duration = _host.duration();
    if (_beatsStale || _beatsFollow != _follow || _beatsDuration != duration) {
        _beats = _grid ? _grid->beats(duration, _follow) : std::vector<double>();
        _beatsStale = false;
        _beatsFollow = _follow;
        _beatsDuration = duration;
        endLoop();
    }
    return _beats;
}

bool MixerController::ready() { return _chosen && _host.trackShown() && beats().size() >= 2; }

// `seconds`, the playback position just read, or where a seek just sent
// will put it while the position doesn't show that yet
double MixerController::settledPosition(double seconds) {
    if (std::isnan(_pendingSeek)) return seconds;
    const double elapsed = now() - _pendingSince;
    const double expected = _pendingSeek + (_host.playing() ? elapsed : 0.0);
    if (std::fabs(seconds - expected) < kSeekLanded || elapsed > kSeekTimeout) {
        _pendingSeek = NAN;
        return seconds;
    }
    return expected;
}

// The audible position: foobar2000's, mapped through the loop DSP's timeline
// while it changes what plays
double MixerController::currentSeconds() {
    double seconds = _host.cursor();
    const double read = _host.playbackTime();
    if (std::isfinite(read)) seconds = displayedTimeFor(read);
    return settledPosition(seconds);
}

// A seek to `seconds`, the cursor at `shown` (a seek of ours that starts
// early plays from its target)
void MixerController::seekTo(double seconds, double shown) {
    _host.seekShown();
    _pendingSeek = shown;
    _pendingSince = now();
    _host.seek(seconds);
    if (_host.duration() > 0.0) _host.showCursor(shown);
    _host.redraw();
}

void MixerController::setLoop(const BeatLoop &loop) {
    _loop = loop;
    ++_loopGeneration;          // a seek scheduled for the old one is dropped
    _loopEndScheduled = false;
    updateLowLatency();
    _host.redraw();
}

// Off; with the loop DSP, playback goes on from where it is
void MixerController::endLoop() {
    if (!_loop.active()) return;
    if (throughDeck()) {
        LoopAction exit;
        exit.kind = LoopAction::Exit;
        _deckWay.act(exit);
    }
    setLoop(BeatLoop());
}

// MARK: - The loop DSP

bool MixerController::throughDeck() { return _chosen && _deckWay.running(); }

// It knows the track time of what it plays and no seek of ours is on its way
bool MixerController::deckReady() {
    return throughDeck() && _deck.synced && _deckEpoch != 0 && _deck.epoch == _deckEpoch && _armId == 0;
}

// It holds the track's audio over from .. to (to may be NAN: not needed)
bool MixerController::deckHolds(double from, double to) {
    return deckReady() && from >= _deck.bufferedFrom + kDeckMargin &&
           (std::isnan(to) || to <= _deck.bufferedTo - kDeckMargin);
}

// A seek of our own: it gives the DSP the track time, then `then` applies.
// With `preroll`, it seeks earlier (prerollSeekFor) and the DSP starts
// playing at `target`; the cursor shows `target` either way. Scrubbing with
// one would go silent, so a drag has none.
void MixerController::armedSeekTo(double target, const LoopAction *then, bool preroll) {
    const double sent = preroll ? prerollSeekFor(target) : target;
    const bool early = sent < target;
    _armId = _deckWay.armSeek(sent, then, early ? target : NAN);
    _armAt = now();
    _armTarget = target;
    _armSent = sent;
    if (early) _prerollSeconds = target - sent;
    _loopCheckAfter = _armAt + 0.5;
    seekTo(sent, target);
}

// Where a seek of ours to `target` starts: kPrerollBeats and
// kPrerollExtraSeconds before it on the mixer's grid there (at most
// kPrerollMaxSeconds, never before 0), so the DSP holds the audio before
// the target as history and a jump back right after the seek is a splice.
// The cost: that audio is decoded before the first sound (the console's
// timing line shows how long). Without the DSP or the beats, `target`.
double MixerController::prerollSeekFor(double target) {
    if (!throughDeck() || !ready() || !_grid || !std::isfinite(target)) return target;
    const GridAt grid = _grid->at(target, _follow);
    if (!(grid.bpm > 0.0)) return target;
    const double preroll = std::min(kPrerollMaxSeconds, kPrerollBeats * 60.0 / grid.bpm + kPrerollExtraSeconds);
    return std::max(0.0, target - preroll);
}

bool MixerController::ownSeekPending(double time) {
    if (!throughDeck()) return false;
    if (_armId != 0) return true;
    return now() - _armAt <= kArmTimeout && std::fabs(time - _armSent) < 0.01;
}

// A request to the DSP; when it is turned down, the seek to `target` instead
void MixerController::request(const LoopAction &action, double target, const LoopAction *then) {
    _requestId = _deckWay.act(action);
    _requestTarget = std::isfinite(action.to) ? action.to : target;
    _requestNoted = !_dragging;
    _fallbackTarget = target;
    _fallbackThen = then ? std::optional<LoopAction>(*then) : std::nullopt;
    _loopCheckAfter = now() + 0.5;
}

// Where a seek in place of a jump lands. It is heard a seek's gap after it
// is asked for (measured on our own seeks; none until then): relative, `by`
// from what plays then; in phase, the place nearest `to` at the place
// within the beat of what plays then; else `to`. The gap is a silence, but
// the beats after it fall where they would have.
double MixerController::seekLandingFor(double to, double by, const GridAt &playing, const GridAt &landing) {
    const double resume = currentSeconds() + _seekGap;
    double t = to;
    if (std::isfinite(by)) {
        t = resume + by;
    } else if (playing.bpm > 0.0 && landing.bpm > 0.0) {
        t = inPhaseLanding(resume, 60.0 / playing.bpm, playing.anchorSeconds, to, 60.0 / landing.bpm, landing.anchorSeconds);
    }
    if (!std::isfinite(t)) return to;
    return std::clamp(t, 0.0, std::max(0.0, _host.duration() - kBeatEndMargin));
}

// Playback to `target`: inside the DSP's audio a splice, else a seek. The
// loop stays set: inside it playback loops, before it playback runs into it,
// past it playback plays on and the loop waits. The cursor follows the
// audio, so it moves when the jump is heard.
//
// `by`: relative to what plays when the DSP takes it, so the beat holds
// however late; NAN: to `target`. onBeat: in phase, the DSP lands at the
// place nearest `target` at the same place within its beat as what it plays,
// so the beat holds at once (a wait for the next beat delayed the jump up to
// a beat): the place within the beat on the grid of what plays, the landing
// on the grid that holds at `target` (another one across a tempo change).
// `target` also places the fallback seek (seekLandingFor) and decides what
// the loop does. The fallback seek's own `then` plays from its `to`: after a
// seek there is nothing to be relative to or in phase with.
void MixerController::deckSeekTo(double target, double by, bool onBeat) {
    GridAt playing{}, landing{};
    if (onBeat && std::isnan(by) && _grid) {
        playing = _grid->at(currentSeconds(), _follow);
        landing = _grid->at(target, _follow);
    }
    const bool inPhase = playing.bpm > 0.0 && landing.bpm > 0.0;
    // In phase from the beat at the loop's end, the landing is within half
    // a beat of it, inside the loop about half the time: aimed half a beat
    // later it is between that beat and the next, past the loop. From a
    // beat further on it is past the loop anyway, within half a beat of it.
    double to = target, heldTo = target;
    if (inPhase && _loop.active() && target >= _loop.end && target < _loop.end + 0.5 * 60.0 / landing.bpm) {
        to = target + 0.5 * 60.0 / landing.bpm;
        heldTo = target + 60.0 / landing.bpm;
    }
    // How the direct request finds where to play from: relative, in phase,
    // or from `target`
    const auto direct = [&](LoopAction a) {
        a.by = by;
        if (inPhase) {
            a.beat = 60.0 / playing.bpm;
            a.beatAnchor = playing.anchorSeconds;
            a.toBeat = 60.0 / landing.bpm;
            a.toBeatAnchor = landing.anchorSeconds;
        }
        return a;
    };
    const LoopAction jump = direct(makeAction(LoopAction::Jump, 0, 0, to));
    if (!_loop.active()) {
        const double landed = seekLandingFor(to, by, playing, landing);
        if (deckHolds(target, to)) {
            request(jump, landed, nullptr);
        } else {
            noteSeekFor(target);
            armedSeekTo(landed, nullptr);
        }
        return;
    }
    // The seek when the DSP does not hold the audio: inside the loop from
    // its start (playing on from the target once decoded), before it from
    // where it lands (seekLandingFor) with the loop set ahead, past it just there
    const bool inside = _loop.contains(target), before = target < _loop.start;
    const double landed = inside ? target : seekLandingFor(to, by, playing, landing);
    const LoopAction setLoop = makeAction(LoopAction::Loop, _loop.start, _loop.end, landed);   // after a seek
    const double seekTarget = inside ? _loop.start : landed;
    const LoopAction *then = inside || before ? &setLoop : nullptr;
    if (deckHolds(target, heldTo)) {
        const LoopAction loopHere = direct(makeAction(LoopAction::Loop, _loop.start, _loop.end, target));
        request(_deck.looping || !then ? jump : loopHere, seekTarget, then);
    } else {
        noteSeekFor(target);
        armedSeekTo(seekTarget, then);
    }
}

// The DSP's status, once per position check: our seek taken, a seek from
// elsewhere (the loop ends), the track time measured while untouched, a
// request turned down (seek instead), the DSP leaving a loop by itself
void MixerController::pollDeck(double seconds) {
    if (!throughDeck()) {
        if (_deckEpoch != 0) {
            _deckEpoch = 0;
            _deckWay.releaseClock();
        }
        return;
    }
    _deck = _deckWay.status();
    const double at = now();
    if (_armId != 0) {
        if (_deck.boundArmId == _armId) {
            _armId = 0;
            _deckEpoch = _deck.epoch;
            _gapEpoch = _deck.epoch;
            _gapFrom = _armAt;
        } else if (at - _armAt > kArmTimeout) {
            _armId = 0;
            _log->line("Beat loop: the loop DSP missed a seek");
        }
    }
    if (_armId == 0 && _deckEpoch != 0 && _deck.epoch != _deckEpoch) {   // a seek from elsewhere
        _deckEpoch = 0;
        _requestId = 0;   // the loop stays set; it is given to the DSP again below
    }
    if (_armId == 0 && _deck.synced) _deckEpoch = _deck.epoch;
    if (_gapEpoch != 0) measureSeekGap(at);
    const bool playing = _host.playing();
    if (_armId == 0 && !deckReady() && playing) noteUnsynced(seconds);
    if (_armId == 0 && !_deck.synced && _deck.pristine && playing) measureTrackTime(seconds);
    if (_armId == 0 && _deck.synced && _deck.pristine && _deck.live && playing) measureClock(seconds);
    if (_requestId != 0 && _deck.rejectedId == _requestId) {
        _requestId = 0;
        if (!std::isnan(_fallbackTarget)) {
            if (_requestNoted) noteSeekFor(_requestTarget);
            // A drag's (not noted) without a pre-roll, as during the drag
            armedSeekTo(_fallbackTarget, _fallbackThen ? &*_fallbackThen : nullptr, _requestNoted);
        }
    } else if (_requestId != 0 && _deck.lastActionId >= _requestId) {
        if (_deck.lastTakenId == _requestId) {
            // A spot held for it: taken once the splice is heard
            if (!_deck.timeline.empty()) _host.jumpTaken(_deck.timeline.back().first);
            _log->line("Mixer: request taken by the DSP after " + wholeMs(_deck.lastTakenMs) + " ms; playback runs " +
                       wholeMs(_measuredLag * 1000.0) + " ms behind the DSP");
        }
        _requestId = 0;
    }
    // The loop set, the DSP without it (a seek from elsewhere, or it ran too
    // far ahead) and playback before it: set it in the DSP again, ahead, so
    // it catches playback (once a second at most when turned down)
    if (_loop.active() && deckReady() && !_deck.looping && _requestId == 0 && at > _loopCheckAfter &&
        at - _loopRearmAt > 1.0 && displayedTimeFor(seconds) < _loop.start) {
        _loopRearmAt = at;
        request(makeAction(LoopAction::Loop, _loop.start, _loop.end, NAN), NAN, nullptr);
    }
    noteTiming(at, seconds);
    if (_latencyNoteAt > 0 && at >= _latencyNoteAt && deckReady()) {
        _latencyNoteAt = 0;
        const double played = _deckWay.playedSinceSeek();
        static bool noted = false;      // once, whichever seekbar it is
        if (std::isfinite(played) && !noted) {
            noted = true;
            _log->line("Beat loop: a change is heard about " + consoleNumber(std::max(0.0, _deck.outSeconds - played), 2) +
                       " s after it is made (the output buffer; Preferences > Playback > Output)");
        }
    }
}

// Untouched audio: foobar2000's position less the audio played since the
// seek is the seek's target, the track time of the DSP's first frame
void MixerController::measureTrackTime(double seconds) {
    const double played = _deckWay.playedSinceSeek();
    if (!std::isfinite(played) || !std::isfinite(seconds)) return;
    if (_syncEpoch != _deck.epoch) {
        _syncEpoch = _deck.epoch;
        _syncSamples.clear();
    }
    _syncSamples.push_back(seconds - played);
    if (_syncSamples.size() > 12) _syncSamples.erase(_syncSamples.begin());
    if (_syncSamples.size() < 5) return;
    std::vector<double> sorted(_syncSamples.end() - 5, _syncSamples.end());
    std::sort(sorted.begin(), sorted.end());
    if (sorted.back() - sorted.front() > 0.01) return;   // still settling
    double t0 = sorted[2];
    if (std::fabs(t0) < 0.02) t0 = 0.0;                 // from the track's start
    _deckWay.sync(_deck.epoch, t0);
    _syncSamples.clear();
}

// Untouched audio: foobar2000's position is what is heard, so the
// visualisation clock less (position - the seek's track time) is how far
// the clock runs ahead of the audio (if it does not count the output buffer)
void MixerController::measureClock(double seconds) {
    const double played = _deckWay.playedSinceSeek();
    if (!std::isfinite(played) || !std::isfinite(seconds)) return;
    _clockSamples.push_back(played - (seconds - _deck.startTime));
    if (_clockSamples.size() > 9) _clockSamples.erase(_clockSamples.begin());
    if (_clockSamples.size() < 5) return;
    std::vector<double> sorted(_clockSamples);
    std::sort(sorted.begin(), sorted.end());
    _clockOffset = sorted[sorted.size() / 2];
}

// A seek of our own: from asking for it to hearing its target, the wall
// clock less the audio heard since (once it plays; the clock may still be
// the one before the seek for a moment). Given up 2 s after the seek.
void MixerController::measureSeekGap(double at) {
    if (_deck.epoch != _gapEpoch || at - _gapFrom > 2.0) {   // another seek came first, or paused
        _gapEpoch = 0;
        return;
    }
    const double heard = _deckWay.playedSinceSeek() - _clockOffset;
    if (!std::isfinite(heard) || heard < 0.05) return;
    const double gap = (at - _gapFrom) - heard;
    if (!(gap >= 0.0 && gap < 1.0)) return;
    _gapEpoch = 0;
    _seekGap = _seekGap > 0.0 ? 0.7 * _seekGap + 0.3 * gap : gap;
}

double MixerController::displayedTimeFor(double seconds) {
    if (!throughDeck()) return seconds;
    // A seek of ours on its way: where it plays from, not foobar2000's
    // position (the time before it, or an earlier start for a pre-roll)
    if (_armId != 0) return _armTarget;
    if (_deckEpoch == 0 || _deck.epoch != _deckEpoch || !_deck.synced || _deck.pristine) return seconds;
    const double played = _deckWay.playedSinceSeek();
    if (!std::isfinite(played)) return seconds;
    // Never more than the DSP sent since its seek: right after one the clock
    // may still count the audio before it (with a pre-roll the cursor would
    // flick ahead while the first sound is decoded)
    const double heard = std::min(played - _clockOffset, _deck.outSeconds);
    _shownOut = heard;
    const double t = trackTimeAt(_deck.timeline, std::max(0.0, heard));
    return std::isfinite(t) ? t : seconds;
}

// While a change may come (the mouse over the seekbar, a menu or a drag),
// short steps from the DSP and foobar2000's low-latency hint; only with the
// track's beats (not for a stream, or a track without a grid). Sent at
// every position check too (not renewed, it lapses within a second).
void MixerController::updateLowLatency() {
    _lowLatency = throughDeck() && (_host.attended() || _loopDragging) && ready();
    _deckWay.setLowLatency(this, _lowLatency);
}

// The DSP's decode-ahead at `seconds`, sent at every position check (not
// refreshed, it lapses within a second). The reserve: while the mixer has
// the track's beats, 32 beats and 2 s (at least 20 s) decoded ahead when no
// change is expected, so a forward jump within it plays without a seek;
// none for a stream or a track without a grid. The cap, on the reserve and
// on hovering alike: half of what is left of the track before its last
// kAheadEndSeconds. The audio waiting drains as fast as the cap comes down
// (half a second per second), so it is gone 20 s before the end and the
// next track starts live, as without the DSP; no cap for an unknown length.
void MixerController::updateReserve(double seconds) {
    double reserve = 0.0;
    if (throughDeck() && ready() && _grid && std::isfinite(seconds)) {
        const GridAt grid = _grid->at(seconds, _follow);
        if (grid.bpm > 0.0) {
            reserve = std::max(kReserveMinSeconds, kReserveBeats * 60.0 / grid.bpm + kReserveExtraSeconds);
        }
    }
    double cap = INFINITY;
    const double duration = _host.duration();
    if (duration > 0.0 && std::isfinite(seconds)) {
        cap = std::max(0.0, (duration - seconds - kAheadEndSeconds) / 2.0);
    }
    _deckWay.setReserve(this, reserve, cap);
}

void MixerController::checksStopped() {
    _deckWay.clearReserve(this);
    _deckWay.setLowLatency(this, false);   // the next check sends it again
}

// MARK: - What the user does

// The loop moved by `count` beats, playback at the same place in it
void MixerController::moveLoopBy(int count) {
    const std::vector<double> &beats = this->beats();
    const BeatLoop moved = movedLoop(beats, _loop, count, _host.duration());
    if (!moved.active() || count == 0) return;
    const double now = currentSeconds();
    // Playback elsewhere (the loop waiting): only the loop moves
    if (!_loop.contains(now)) {
        setLoop(moved);
        if (deckReady()) request(makeAction(LoopAction::Loop, moved.start, moved.end, NAN), NAN, nullptr);
        return;
    }
    const double shifted = timeAtBeat(beats, beatPosition(beats, now) + count);
    const double target = moved.contains(shifted) ? shifted : wrappedIntoLoop(moved, shifted);
    if (throughDeck()) {
        _host.jumpAsked();
        const LoopAction then = makeAction(LoopAction::Loop, moved.start, moved.end, target);
        const double delta = moved.start - _loop.start;
        const bool held = deckHolds(moved.start, NAN) &&
                          _deck.bufferedTo - kDeckMargin >= std::max(moved.start, now + delta);
        if (held && _deck.looping) {
            request(makeAction(LoopAction::Move, moved.start, moved.end, NAN), moved.start, &then);
        } else {
            if (!held) noteSeekFor(moved.start);
            armedSeekTo(moved.start, &then);
        }
        setLoop(moved);
        return;
    }
    setLoop(moved);
    seekTo(target);
}

void MixerController::jump(int count, bool moveLoop) {
    if (_loop.active() && moveLoop) {
        moveLoopBy(count);
        return;
    }
    const double now = currentSeconds();
    const double target = jumpTarget(beats(), now, count, _host.duration());
    if (std::isnan(target)) return;
    if (throughDeck()) {
        _host.jumpAsked();
        deckSeekTo(target, target - now, false);   // relative: the beat holds
        return;
    }
    seekTo(target);
}

void MixerController::toggleLoop() {
    if (_loop.active()) {
        endLoop();
        return;
    }
    const double now = currentSeconds();
    const std::vector<double> &beats = this->beats();
    const BeatLoop loop = makeLoop(beats, now, _beatSize, _host.duration(),
                                   _grid ? _grid->phraseStarts(_follow) : std::vector<double>());
    if (!loop.active()) return;
    setLoop(loop);
    if (throughDeck()) {
        // Set around what plays, no jump: it wraps at its end, on the beat
        // (past its end already: into it as far as its length goes; a phrase
        // start just ahead: plays into it)
        LoopAction around = makeAction(LoopAction::Loop, loop.start, loop.end, NAN);
        around.keepPhase = true;
        const LoopAction then = makeAction(LoopAction::Loop, loop.start, loop.end, loop.start);
        if (deckHolds(loop.start, NAN)) {
            request(around, loop.start, &then);
        } else {
            noteSeekFor(loop.start);
            armedSeekTo(loop.start, &then);
        }
        if (_latencyNoteAt == 0) _latencyNoteAt = this->now() + 1.0;
        return;
    }
    seekTo(loop.start);
}

void MixerController::toggleSnap() {
    _settings->setBool(settings::kKeySnapToBeat, !_snap);
    _host.settingsChanged();
}

// Playback past a playing loop's new end goes back into it, as far in as it
// was past a multiple of the length
void MixerController::chooseSize(int beats) {
    _beatSize = beats;
    _settings->setInt(settings::kKeyBeatSize, _beatSize);
    if (!_loop.active()) return;
    const BeatLoop resized = resizedLoop(this->beats(), _loop, _beatSize, _host.duration());
    if (!resized.active()) return;
    const double now = currentSeconds();
    const bool playing = _loop.contains(now);   // playback in the loop, not elsewhere with it waiting
    const double into = resized.contains(now) ? now : wrappedIntoLoop(resized, now);
    setLoop(resized);
    if (throughDeck()) {
        const LoopAction then = makeAction(LoopAction::Loop, resized.start, resized.end, into);
        if (deckReady() && _deck.looping) {
            request(makeAction(LoopAction::Resize, resized.start, resized.end, NAN), playing ? resized.start : NAN, &then);
        } else if (playing) {
            armedSeekTo(resized.start, &then);
        }
    } else if (playing && !resized.contains(now)) {
        seekTo(into);
    }
}

// With Snap on, the nearest beat, in phase with what plays (at most half a
// beat from it); with Snap off exactly where it is
std::optional<MixerController::Click> MixerController::clickAt(double seconds) {
    if (ready() && _snap) {
        const double beat = nearestBeat(beats(), seconds);
        if (!std::isnan(beat)) {
            if (_dragging && beat == _dragBeat) return std::nullopt;
            _dragBeat = beat;
            return Click{ beat, true };
        }
    }
    return Click{ seconds, false };
}

bool MixerController::beginLoopDrag(double seconds) {
    if (!_loop.active() || !ready()) return false;
    _loopDragging = true;
    _loopDragOrigin = _loopDragPreview = _loop;
    _loopDragBeat = beatPosition(beats(), seconds);
    return true;
}

void MixerController::dragLoop(double seconds) {
    const int64_t count = std::llround(beatPosition(beats(), seconds) - _loopDragBeat);
    const BeatLoop moved = movedLoop(beats(), _loopDragOrigin, static_cast<int>(count), _host.duration());
    if (moved.active()) _loopDragPreview = moved;
}

void MixerController::endLoopDrag() {
    if (!_loopDragging) return;
    _loopDragging = false;
    const int64_t count = _loopDragPreview.firstBeat - _loopDragOrigin.firstBeat;
    if (count != 0 && _loop.active() && _loop.firstBeat == _loopDragOrigin.firstBeat) moveLoopBy(static_cast<int>(count));
}

// MARK: - The loop by seeking

// Without the loop DSP, or with it when it does not hold the loop and
// playback is inside (after a seek from elsewhere into it; the seek to its
// start then gives it the loop)
void MixerController::check(double seconds) {
    pollDeck(seconds);
    updateLowLatency();
    const double position = displayedTimeFor(seconds);
    updateReserve(position);
    const bool wasInside = _wasInsideLoop;
    _wasInsideLoop = _loop.active() && _loop.contains(position);
    if (!_loop.active()) return;
    if (throughDeck() && (_deck.looping || _armId != 0 || _requestId != 0)) return;   // the DSP has it
    const LoopStep step = loopStep(_loop, settledPosition(position), kLoopLookahead, wasInside);
    switch (step.kind) {
        case LoopStep::None:
            break;
        case LoopStep::Seek:     // late: as far in as it overran, so the beat holds
            if (throughDeck()) seekToLoopStartArmed();
            else seekTo(step.value);
            break;
        case LoopStep::Schedule:
            if (_loopEndScheduled) break;
            _loopEndScheduled = true;
            _loopEnd = _executor->after(Millis(std::llround(step.value * 1000.0)),
                                        [this, generation = _loopGeneration] { loopEndDue(generation); });
            break;
    }
}

void MixerController::loopEndDue(unsigned generation) {
    if (_loopGeneration != generation) return;
    _loopEndScheduled = false;
    if (!_loop.active() || !_host.playing()) return;
    if (!throughDeck()) seekTo(_loop.start);
    else if (!_deck.looping && _armId == 0) seekToLoopStartArmed();
}

// To the loop's start, giving the loop DSP the loop there
void MixerController::seekToLoopStartArmed() {
    const LoopAction then = makeAction(LoopAction::Loop, _loop.start, _loop.end, _loop.start);
    armedSeekTo(_loop.start, &then);
}

// MARK: - The console

// A jump, click or loop that becomes a seek (its target isn't held, or the
// DSP turns it down), once in the console: a seek is a gap and lands late,
// so the beat goes. With the audio the DSP held. Not for a drag: it seeks at
// every move.
void MixerController::noteSeekFor(double target) {
    if (_dragging) return;
    std::string out = "Mixer: jump target " + consoleNumber(target, 2) + " s not in the DSP's audio ";
    if (deckReady()) {
        out += "(it holds " + consoleNumber(_deck.bufferedFrom, 2) + "-" + consoleNumber(_deck.bufferedTo, 2) + " s)";
    } else {
        out += "(it has no track time yet)";
    }
    _log->line(out + "; seeking, which does not keep the beat");
}

// The seekbar without the DSP's track time once the DSP has sent 3 s since
// its seek: once per seek in the console, with the DSP's seek and the
// seekbar's, whether the DSP is synced and untouched, and the last samples of
// the measurement (position less the audio played; it needs the audio
// untouched and them steady)
void MixerController::noteUnsynced(double seconds) {
    if (_unsyncedEpoch == _deck.epoch || _deck.outSeconds < 3.0) return;
    _unsyncedEpoch = _deck.epoch;
    std::string out = "Mixer: no track time from the DSP 3 s into playback (its seek " + std::to_string(_deck.epoch) +
                      ", the view's " + std::to_string(_deckEpoch) + ", synced " + (_deck.synced ? "yes" : "no") +
                      ", untouched " + (_deck.pristine ? "yes" : "no") + ", position " + consoleNumber(seconds, 3) +
                      " s, played since the seek " + consoleNumber(_deckWay.playedSinceSeek(), 3) + " s, position - played:";
    const size_t first = _syncSamples.size() > 5 ? _syncSamples.size() - 5 : 0;
    for (size_t i = first; i < _syncSamples.size(); ++i) out += " " + consoleNumber(_syncSamples[i], 3);
    if (_syncSamples.empty()) out += " none";
    _log->line(out + " s); jumps seek until it has");
}

// How far playback runs behind what the DSP takes in, measured while the
// audio is untouched and passes through (foobar2000's position is then
// what is heard); every 10 s while the mixer is on, the console line with
// it, foobar2000's block size and the output buffer
void MixerController::noteTiming(double at, double seconds) {
    if (!deckReady() || !_host.playing()) return;
    if (_deck.live && _deck.pristine && std::isfinite(seconds)) {
        const double lag = _deck.bufferedTo - seconds;
        // Right after a seek the DSP's status can still be the old one's
        if (lag >= 0.0 && lag < 5.0) _measuredLag = _measuredLag > 0.0 ? 0.8 * _measuredLag + 0.2 * lag : lag;
    }
    if (at < _timingNoteAt) return;
    _timingNoteAt = at + 10.0;
    std::string out = "Mixer timing: blocks of " + wholeMs(_deck.blockSeconds * 1000.0) + " ms, playback " +
                      wholeMs(_measuredLag * 1000.0) + " ms behind the DSP, output buffer " +
                      std::to_string(_deckWay.outputBufferMs()) + " ms, " + consoleNumber(_deck.ahead, 2) +
                      " s decoded ahead" + (_lowLatency ? ", short steps" : "") + ", a seek is heard after " +
                      wholeMs(_seekGap * 1000.0) + " ms";
    // Of that, the last pre-roll's own time: the decoder's seek and the
    // audio before the target decoded before the first sound
    if (_deck.prerollMs > 0.0) {
        out += " (the last pre-roll, " + consoleNumber(_prerollSeconds, 1) + " s, took " + wholeMs(_deck.prerollMs) + " ms)";
    }
    _log->line(out);
}

JL_COMPONENT_END
