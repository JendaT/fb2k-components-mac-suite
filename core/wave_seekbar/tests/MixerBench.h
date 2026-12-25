//
//  MixerBench.h
//  foo_wave_seekbar_mac
//
//  foobar2000 playing a track through the real LoopDeck and LoopEngine, on a
//  clock of its own, and a user at the seekbar's mixer: clicks, drags, jumps
//  and loops. What the seekbar asks of the player and the DSP, what is heard
//  and what the cursor shows go into a log, line by line.
//
//  Every sample is its own frame's number, so what is heard says which place
//  of the track it is.
//

#pragma once

#include "common/Executor.h"
#include "wave_seekbar/LoopDeck.h"

#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <functional>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace mixerbench {

using namespace jl::wave_seekbar;

constexpr double kDuration = 120.0;
constexpr double kWidth = 1200.0;       // of the seekbar: a second is 10 wide

// A steady grid, and with `change` another tempo from its first beat on
struct Grid {
    double bpm = 120.0, anchor = 0.25;
    bool change = false;
    double bpm2 = 126.0, anchor2 = 60.25;

    bool sections(bool follow) const { return follow && change; }
    std::vector<double> beats(double duration, bool follow) const {
        std::vector<double> out;
        const auto add = [&](double from0, double tempo, double from, double to) {
            const double period = 60.0 / tempo;
            for (double j = std::ceil((from - from0) / period - 1e-9);; j += 1.0) {
                const double t = from0 + j * period;
                if (t >= to) break;
                if (t >= from - 1e-9) out.push_back(std::max(0.0, t));
            }
        };
        const double end = duration + 1e-9;
        if (sections(follow)) {
            add(anchor, bpm, 0.0, std::min(end, anchor2 - 0.5 * 60.0 / bpm));
            add(anchor2, bpm2, anchor2, end);
        } else {
            add(anchor, bpm, 0.0, end);
        }
        return out;
    }
    // Every 16 beats, on bars counted from beat 0
    std::vector<double> phraseStarts(bool follow) const {
        std::vector<double> out;
        const auto add = [&](double from0, double tempo, int bars, double end) {
            for (int bar = 0; bar < bars && from0 + bar * (4 * 60.0 / tempo) < end; bar += 4) {
                out.push_back(from0 + bar * (4 * 60.0 / tempo));
            }
        };
        if (!sections(follow)) {
            add(anchor, bpm, kBars, INFINITY);
            return out;
        }
        add(anchor, bpm, kFirstBars, anchor2);
        out.push_back(anchor2);     // where the grid changes, and the first phrase of the new one
        add(anchor2, bpm2, kSecondBars, INFINITY);
        return out;
    }
    std::pair<double, double> at(double seconds, bool follow) const {       // tempo, beat 0
        return sections(follow) && seconds >= anchor2 ? std::pair{ bpm2, anchor2 } : std::pair{ bpm, anchor };
    }
    static constexpr int kBars = 59, kFirstBars = 30, kSecondBars = 31;
};

struct Settings {
    bool mixer = true;
    int beatSize = 8;
    bool snap = false;
    bool follow = true;     // the grid where it changes
};

class Bench;

// The seekbar under test, as its controls and foobar2000's events reach it
class Seekbar {
public:
    virtual ~Seekbar() = default;
    virtual void settings(const Settings &s) = 0;
    virtual void track(double duration, const Grid *grid) = 0;
    virtual void playing(bool on) = 0;
    virtual void check(double position) = 0;            // 60 times a second
    virtual void seeked(double seconds) = 0;            // foobar2000's note of a seek
    virtual void checksStopped() = 0;
    virtual void hover(bool on) = 0;
    virtual void press(double x, bool option) = 0;
    virtual void drag(double x) = 0;
    virtual void release() = 0;
    virtual void jump(int beats, bool option) = 0;
    virtual void size(int beats) = 0;
    virtual void loop() = 0;
    virtual void snap() = 0;
    virtual double cursor() = 0;                        // seconds
    virtual std::string state() = 0;
};

class Bench {
public:
    std::string log;
    std::function<void()> collect = [] {};              // the console's new lines, through note()
    Seekbar *seekbar = nullptr;
    bool dsp = true;                                    // the DSP is in the playback chain
    int64_t us = kStart;                                // now
    bool refuse = false;                                // the DSP can't do what it is asked next
    bool loseSeek = false;                              // foobar2000 doesn't do the next seek
    double unsteady = 0.0;                              // the position is this much off, now and then

    static constexpr int64_t kStart = 800'000'000'000'000;
    static constexpr double kRate = 1000.0;
    static constexpr size_t kBlock = 50, kBuffer = 100; // frames: a decoded block, the output's buffer
    static constexpr double kClockAhead = 0.02;         // the visualisation clock of the audio heard

    double now() const { return static_cast<double>(us) / 1e6; }
    jl::MonoTime mono() const { return std::chrono::microseconds(us); }

    void note(const char *format, ...) {
        char text[700];
        va_list args;
        va_start(args, format);
        std::vsnprintf(text, sizeof text, format, args);
        va_end(args);
        collect();
        add(text);
    }
    void add(const std::string &text) { log += text + "\n"; }

    // MARK: What the seekbar calls

    uint64_t armSeek(double target, const LoopAction *then, double playFrom) {
        const uint64_t id = _deck.armSeek(target, then, playFrom, mono());
        note("  arm %d at %s from %s%s", static_cast<int>(id), number(target).c_str(), number(playFrom).c_str(),
             then ? (" then " + text(*then)).c_str() : "");
        return id;
    }
    uint64_t act(const LoopAction &action) {
        const uint64_t id = _deck.act(action, mono());
        note("  request %d %s", static_cast<int>(id), text(action).c_str());
        return id;
    }
    void sync(uint64_t epoch, double t0) {
        note("  sync %s", number(t0).c_str());
        _deck.sync(epoch, t0);
    }
    LoopStatus status() const { return _deck.status(); }
    double playedSinceSeek() const { return static_cast<double>(_played) / kRate + kClockAhead; }
    void releaseClock() { note("  clock released"); }
    void setLowLatency(const void *owner, bool on) {
        if (on != _low) note("  low latency %s", on ? "on" : "off");
        _low = on;
        _deck.setLowLatency(owner, on, mono());
    }
    void setReserve(const void *owner, double seconds, double cap) {
        if (seconds != _reserve) note("  reserve %s", number(seconds).c_str());
        _reserve = seconds;
        _cap = cap;
        _deck.setReserve(owner, seconds, cap, mono());
    }
    void clearReserve(const void *owner) {
        note("  reserve cleared");
        _reserve = -1.0;
        _deck.clearReserve(owner, mono());
    }
    // foobar2000's seek: the player takes it a little later
    void seek(double seconds) {
        note("  seek %s", number(seconds).c_str());
        if (std::exchange(loseSeek, false)) return;
        _seekTo = seconds;
        _seekAt = us + 10'000;
    }
    void after(int64_t milliseconds, std::function<void()> task) {
        _timers.push_back({ us + std::max<int64_t>(0, milliseconds) * 1000, std::move(task) });
    }

    // MARK: Time

    // foobar2000 begins the track (another one: with a new DSP)
    void start(double at = 0.0) {
        _engine = std::make_unique<Engine>();
        _engine->setFadeSeconds(0.0);
        _syncSerial = 0;
        _published = UINT64_MAX;
        flush(at);
        _checking = true;
        seekbar->playing(true);
    }
    void pause(bool on) {
        note("%s %s", clock().c_str(), on ? "pause" : "play");
        _paused = on;
        seekbar->playing(!on);
    }
    // foobar2000 or another component seeks
    void seekElsewhere(double seconds) {
        note("%s seek from elsewhere", clock().c_str());
        seek(seconds);
    }
    void user(const char *what, const std::function<void()> &action) {
        note("%s %s", clock().c_str(), what);
        action();
        sample();
    }
    void run(double seconds) {
        const int64_t end = us + std::llround(seconds * 1e6);
        while (us < end) {
            us += 1000;
            if (_seekAt != 0 && us >= _seekAt) {
                _seekAt = 0;
                flush(_seekTo);
                seekbar->seeked(_seekTo);
            }
            for (size_t i = 0; i < _timers.size();) {
                if (us < _timers[i].first) {
                    ++i;
                    continue;
                }
                const std::function<void()> task = std::move(_timers[i].second);
                _timers.erase(_timers.begin() + static_cast<std::ptrdiff_t>(i));
                task();
            }
            if (!_paused) play();
            if (us - kStart >= _nextCheck) {
                _nextCheck += 16'667;
                if (_checking && !_paused) seekbar->check(position());
            }
            if ((us - kStart) % 500'000 == 0) sample();
        }
    }
    void sample() {
        const LoopStatus s = _deck.status();
        note("%s heard %.3f%s cursor %.6f ahead %.2f cap %s %s", clock().c_str(), _heard / kRate, _silent ? "-" : "",
             seekbar->cursor(), s.ahead, number(_cap).c_str(), seekbar->state().c_str());
    }
    double heard() const { return _heard / kRate; }
    double position() const { return _from + static_cast<double>(_played) / kRate + (us / 16'667 % 2 ? unsteady : 0.0); }

    static std::string number(double v) {
        char out[40];
        std::snprintf(out, sizeof out, "%.6f", v);
        return std::isnan(v) ? "nan" : std::isinf(v) ? "inf" : out;
    }

private:
    using Engine = LoopEngine<float>;

    std::string clock() const {
        char out[40];
        std::snprintf(out, sizeof out, "%.3f", static_cast<double>(us - kStart) / 1e6);
        return out;
    }
    static std::string text(const LoopAction &a) {
        static const char *const kinds[] = { "loop", "resize", "move", "jump", "exit" };
        std::string out = kinds[a.kind];
        if (a.kind == LoopAction::Exit) return out;
        if (a.kind != LoopAction::Jump) out += " " + number(a.start) + "-" + number(a.end);
        out += " to " + number(a.to);
        if (!std::isnan(a.by)) out += " by " + number(a.by);
        if (a.beat > 0.0) {
            out += " beat " + number(a.beat) + "@" + number(a.beatAnchor) + ">" + number(a.toBeat) + "@" + number(a.toBeatAnchor);
        }
        return out + (a.keepPhase ? " in phase" : "");
    }

    // The DSP after a seek (see dsp_beat_loop::flush)
    void flush(double at) {
        _from = at;
        _next = std::llround(at * kRate);
        _played = 0;
        _out.clear();
        _ended = false;
        _decodeAt = us + 60'000;
        if (!dsp) return;
        const auto arm = _deck.takeArm(mono());
        _engine->flush(arm ? &*arm : nullptr);
        _preroll = arm && std::isfinite(arm->playFrom) && arm->playFrom > arm->target;
        if (_preroll) _prerollFrom = us;
        publish();
    }
    // A millisecond: one frame heard, and up to two blocks decoded
    void play() {
        _silent = _out.empty();
        if (!_silent) {
            _heard = _out.front();
            _out.pop_front();
            ++_played;
        }
        for (int i = 0; i < 2 && _out.size() < kBuffer && us >= _decodeAt && !_ended; ++i) decode();
    }
    void decode() {
        std::vector<Engine::Block> blocks;
        if (_next >= std::llround(kDuration * kRate)) {
            _ended = true;
            if (dsp) _engine->endOfStream(blocks);
        } else {
            std::vector<float> in(kBlock);
            for (float &sample : in) sample = static_cast<float>(_next++);
            if (dsp) take();
            if (!dsp || _engine->process(in.data(), in.size(), 1, static_cast<unsigned>(kRate), 4, false, blocks)) {
                _out.insert(_out.end(), in.begin(), in.end());
            }
        }
        for (const Engine::Block &b : blocks) _out.insert(_out.end(), b.samples.begin(), b.samples.end());
        if (!dsp) return;
        if (_preroll && _engine->outSeconds() > 0.0) {
            _preroll = false;
            _prerollMs = static_cast<double>(us - _prerollFrom) / 1000.0;
        }
        publish();
    }
    void take() {
        const LoopDeck::Requests asked = _deck.take(_syncSerial, mono());
        _engine->setResponsive(asked.responsive);
        _engine->setReserveSeconds(asked.reserve);
        _engine->setAheadCapSeconds(asked.aheadCap);
        if (asked.haveSync) _engine->sync(asked.syncEpoch, asked.syncT0);
        for (LoopAction a : asked.actions) {
            if (std::exchange(refuse, false)) {     // as where it holds no audio
                a = { LoopAction::Jump, a.id };
                a.to = -1000.0;
            }
            _engine->act(a);
        }
        if (asked.actions.empty()) return;
        _takenMs = std::chrono::duration<double, std::milli>(mono() - asked.lastQueuedAt).count();
        _takenId = asked.actions.back().id;
    }
    void publish() {
        _deck.publish([&](LoopStatus &s) {
            const Engine &e = *_engine;
            s.epoch = e.epoch();
            s.synced = e.synced();
            s.startTime = e.startTime();
            s.pristine = e.pristine();
            s.live = e.live();
            s.looping = e.looping();
            s.rate = e.rate();
            s.loopStart = e.loopStart();
            s.loopEnd = e.loopEnd();
            s.bufferedFrom = e.bufferedFrom();
            s.bufferedTo = e.bufferedTo();
            s.outSeconds = e.outSeconds();
            s.ahead = std::max(0.0, e.aheadSeconds());
            s.blockSeconds = static_cast<double>(kBlock) / kRate;
            s.lastTakenMs = _takenMs;
            s.lastTakenId = _takenId;
            s.boundArmId = e.boundArmId();
            s.lastActionId = e.lastActionId();
            s.rejectedId = e.rejectedId();
            s.prerollMs = _prerollMs;
            if (e.version() == _published) return;
            _published = e.version();
            s.timeline = e.timeline();
        });
    }

    LoopDeck _deck;
    std::unique_ptr<Engine> _engine;
    std::vector<std::pair<int64_t, std::function<void()>>> _timers;
    uint64_t _syncSerial = 0, _published = UINT64_MAX, _takenId = 0;
    double _takenMs = 0.0, _prerollMs = 0.0;
    bool _preroll = false;
    int64_t _prerollFrom = 0;
    std::deque<float> _out;
    double _from = 0.0, _heard = 0.0, _seekTo = 0.0;
    int64_t _next = 0, _played = 0, _decodeAt = 0, _seekAt = 0, _nextCheck = 0;
    bool _paused = false, _silent = true, _ended = false, _checking = false, _low = false;
    double _reserve = -1.0, _cap = INFINITY;
};

// The bench playing now, for services that are made once
inline Bench *current = nullptr;

struct BenchClock final : jl::Clock {
    jl::WallTime wall() const override {
        constexpr int64_t k2001 = 978'307'200'000'000;
        return jl::WallTime(std::chrono::microseconds((current ? current->us : 0) + k2001));
    }
    jl::MonoTime awake() const override { return current ? current->mono() : jl::MonoTime{}; }
    jl::MonoTime continuous() const override { return awake(); }
};

// Timers of the main thread, by the bench's clock; nothing else is asked for
struct BenchExecutor final : jl::Executor {
    jl::TimerToken after(jl::Millis delay, jl::Task task, jl::WhileTracking) override {
        auto alive = std::make_shared<bool>(true);
        current->after(delay.count(), [alive, task = std::move(task)] {
            if (*alive) task();
        });
        return jl::TimerToken([alive] { *alive = false; });
    }
    bool onMain() const override { return true; }
    void postMain(jl::Task) override { std::abort(); }
    void post(jl::Priority, jl::Task) override { std::abort(); }
    std::shared_ptr<jl::Lane> makeLane(std::string, jl::Priority, int) override { std::abort(); }
    jl::TimerToken every(jl::Millis, jl::Millis, jl::Task, jl::WhileTracking) override { std::abort(); }
    jl::TimerToken atWall(jl::WallTime, jl::Task) override { std::abort(); }
    void parallelFor(std::size_t, const std::function<void(std::size_t)> &) override { std::abort(); }
};

// What the user does in one go, on a new player and seekbar each
struct Scenario {
    const char *name;
    bool dsp;
    Settings settings;
    bool grid, change;
    double at;              // where playback starts
    std::function<void(Bench &, Seekbar &)> play;
};

inline std::vector<Scenario> scenarios() {
    std::vector<Scenario> all;
    const Settings plain, noFollow{ true, 8, false, false }, snap{ true, 8, true, true }, off{ false, 8, false, true };
    const auto add = [&](const char *name, bool dsp, const Settings &s, bool change, double at, auto play) {
        all.push_back({ name, dsp, s, true, change, at, play });
    };
    const auto click = [](Bench &b, Seekbar &s, double seconds) {
        b.user("click", [&] { s.press(seconds * 10.0, false); });
        s.release();
    };

    add("clicks where the DSP holds the audio and where it doesn't", true, plain, false, 0.0, [=](Bench &b, Seekbar &s) {
        b.run(3.0);
        click(b, s, 1.234);
        b.run(1.0);
        click(b, s, 80.5);
        b.run(1.5);
        click(b, s, 70.03);         // in the pre-roll
        b.run(1.0);
        b.user("over", [&] { s.hover(true); });
        b.run(2.0);
        click(b, s, 90.0);          // decoded ahead
        b.run(1.0);
        b.user("away", [&] { s.hover(false); });
        b.run(1.0);
    });
    add("clicks with Snap, in phase", true, snap, false, 20.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.0);
        click(b, s, 21.13);
        b.run(1.0);
        click(b, s, 60.3);
        b.run(1.0);
        click(b, s, 50.7);
        b.run(1.0);
        b.user("snap off", [&] { s.snap(); });
        click(b, s, 50.7);
        b.run(0.5);
    });
    add("a click before the DSP has a track time", true, plain, false, 30.0, [=](Bench &b, Seekbar &s) {
        b.run(0.03);
        click(b, s, 31.0);
        b.run(1.0);
    });
    add("jumps", true, plain, false, 40.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.0);
        for (int count : { 8, -16, 32, -32, -32, 16 }) {
            b.user(("jump " + std::to_string(count)).c_str(), [&] { s.jump(count, false); });
            b.run(0.7);
        }
        b.user("jump 1, twice at once", [&] { s.jump(1, false); s.jump(1, false); });
        b.run(0.5);
    });
    add("jumps at the ends", true, plain, false, 2.0, [=](Bench &b, Seekbar &s) {
        b.run(1.0);
        b.user("jump -16", [&] { s.jump(-16, false); });
        b.run(1.0);
        click(b, s, 115.0);
        b.run(1.0);
        b.user("jump 16", [&] { s.jump(16, false); });
        b.run(1.0);
        b.user("jump 4", [&] { s.jump(4, false); });
        b.run(3.5);
    });
    add("a loop, moved, resized and left", true, plain, false, 32.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.6);
        b.user("loop", [&] { s.loop(); });
        b.run(5.0);
        b.user("size 4", [&] { s.size(4); });
        b.run(2.5);
        b.user("size 16", [&] { s.size(16); });
        b.run(1.0);
        b.user("move 16", [&] { s.jump(16, true); });
        b.run(1.5);
        b.user("move -32", [&] { s.jump(-32, true); });
        b.run(1.5);
        b.user("move -64", [&] { s.jump(-64, true); });
        b.run(0.5);
        b.user("off", [&] { s.loop(); });
        b.run(1.0);
    });
    add("a loop just after a seek", true, plain, false, 32.0, [=](Bench &b, Seekbar &s) {
        b.run(0.05);
        b.user("loop", [&] { s.loop(); });
        b.run(1.0);
        b.user("size 2", [&] { s.size(2); });
        b.run(3.0);
    });
    add("jumps and clicks while looping", true, snap, false, 40.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.4);
        b.user("loop", [&] { s.loop(); });
        b.run(1.0);
        b.user("jump 4", [&] { s.jump(4, false); });
        b.run(1.0);
        b.user("jump 8", [&] { s.jump(8, false); });
        b.run(1.0);
        click(b, s, 45.2);                              // the beat at the loop's end
        b.run(1.0);
        click(b, s, 40.4);                              // before it: runs into it
        b.run(4.0);
        click(b, s, 100.0);                             // far past it
        b.run(1.0);
        click(b, s, 43.0);                              // back inside
        b.run(4.0);
        b.user("move 8 with playback in it", [&] { s.jump(8, true); });
        b.run(1.0);
        click(b, s, 20.0);
        b.run(1.0);
        b.user("move 8 with playback elsewhere", [&] { s.jump(8, true); });
        b.run(1.0);
    });
    add("the loop dragged", true, plain, false, 40.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.4);
        b.user("loop", [&] { s.loop(); });
        b.run(1.0);
        b.user("press", [&] { s.press(440.0, true); });
        b.run(0.3);
        for (double x : { 443.0, 452.0, 471.0, 9000.0 }) {
            b.user("drag", [&] { s.drag(x); });
            b.run(0.1);
        }
        b.user("drag", [&] { s.drag(481.0); });
        b.user("release", [&] { s.release(); });
        b.run(2.0);
        b.user("press", [&] { s.press(440.0, true); });
        b.user("drag", [&] { s.drag(441.0); });
        b.user("release", [&] { s.release(); });
        b.run(0.5);
    });
    add("scrubbing", true, plain, false, 40.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(1.0);
        b.user("press", [&] { s.press(400.0, false); });
        for (double x : { 402.0, 405.0, 410.0, 600.0, 640.0, 690.0, 400.0 }) {
            b.run(0.05);
            b.user("drag", [&] { s.drag(x); });
        }
        b.run(0.05);
        s.release();
        b.run(1.0);
    });
    add("scrubbing with Snap", true, snap, false, 40.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(1.0);
        b.user("press", [&] { s.press(403.0, false); });
        for (double x : { 403.5, 404.0, 408.0, 409.0, 414.0, 700.0, 701.0, 706.0 }) {
            b.run(0.05);
            b.user("drag", [&] { s.drag(x); });
        }
        s.release();
        b.run(1.0);
    });
    add("requests the DSP turns down", true, plain, false, 60.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.5);
        const auto refused = [&](const char *what, const std::function<void()> &action) {
            b.refuse = true;
            b.user(what, action);
            b.run(1.5);
        };
        refused("click", [&] { s.press(612.0, false); });
        refused("drag", [&] { s.drag(613.0); });
        s.release();
        refused("jump 2", [&] { s.jump(2, false); });
        refused("loop", [&] { s.loop(); });
        refused("jump -6, before the loop", [&] { s.jump(-6, false); });
        refused("size 4", [&] { s.size(4); });
        refused("move 4", [&] { s.jump(4, true); });
    });
    add("a seek that doesn't come, and a position that isn't steady", true, plain, false, 30.0, [=](Bench &b, Seekbar &s) {
        b.run(1.0);
        b.loseSeek = true;
        click(b, s, 80.0);
        b.run(2.5);
        b.unsteady = 0.03;
        b.seekElsewhere(50.0);
        b.run(3.5);
        click(b, s, 51.0);
        b.run(1.0);
    });
    add("a seek and a jump at once", true, plain, false, 60.0, [=](Bench &b, Seekbar &s) {
        b.run(2.0);
        // Another seekbar's seek between the look at the DSP and the request
        b.user("jump -2 with a seek on its way", [&] {
            b.seek(10.0);
            b.run(0.012);
            s.jump(-2, false);
        });
        b.run(1.5);
        b.user("two requests at once", [&] { s.jump(2, false); s.press(1030.0, false); });
        s.release();
        b.run(1.5);
    });
    add("seeks from elsewhere with a loop", true, plain, false, 32.0, [=](Bench &b, Seekbar &s) {
        b.run(2.6);
        b.user("loop", [&] { s.loop(); });
        b.run(1.0);
        b.seekElsewhere(29.0);
        b.run(5.0);
        b.seekElsewhere(33.0);                          // into it
        b.run(6.0);
        b.seekElsewhere(80.0);                          // past it
        b.run(1.0);
    });
    add("pausing", true, plain, false, 32.0, [=](Bench &b, Seekbar &s) {
        b.run(1.5);
        b.pause(true);
        b.run(0.5);
        b.user("jump 8", [&] { s.jump(8, false); });
        b.run(0.5);
        b.user("click", [&] { s.press(700.0, false); });
        s.release();
        b.run(2.5);
        b.pause(false);
        b.run(2.0);
    });
    add("where the tempo changes", true, snap, true, 50.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.0);
        click(b, s, 70.0);
        b.run(1.0);
        b.user("jump -32", [&] { s.jump(-32, false); });
        b.run(1.0);
        click(b, s, 59.8);
        b.run(0.4);
        b.user("loop", [&] { s.loop(); });              // caught by the change
        b.run(5.0);
        b.user("move -8", [&] { s.jump(-8, true); });
        b.run(1.0);
    });
    add("the master grid over a change", true, noFollow, true, 58.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.0);
        b.user("loop", [&] { s.loop(); });
        b.run(1.0);
        b.user("follow", [&] { s.settings(Settings{}); });
        b.run(1.0);
        b.user("loop", [&] { s.loop(); });
        b.run(1.0);
    });
    add("another track, no mixer, no checks", true, plain, false, 32.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.0);
        b.user("loop", [&] { s.loop(); });
        b.run(0.5);
        b.user("another track", [&] {
            s.track(0.0, nullptr);
            static const Grid other{ 100.0, 0.1 };
            b.start();
            s.track(kDuration, &other);
        });
        b.run(1.5);
        b.user("loop", [&] { s.loop(); });
        b.run(1.0);
        b.user("mixer off", [&] { s.settings(Settings{ false, 8, false, true }); });
        b.run(0.5);
        b.user("mixer on", [&] { s.settings(Settings{}); });
        b.run(1.0);
        b.user("checks stop", [&] { s.checksStopped(); });
        b.run(0.5);
    });
    add("a loop by seeking", false, plain, false, 32.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(2.6);
        b.user("loop", [&] { s.loop(); });
        b.run(9.0);
        b.user("size 4", [&] { s.size(4); });
        b.run(3.0);
        b.user("move 8", [&] { s.jump(8, true); });
        b.run(3.0);
        b.user("jump 32", [&] { s.jump(32, false); });
        b.run(0.7);
        b.user("jump -34", [&] { s.jump(-34, false); });
        b.run(4.0);
        click(b, s, 20.0);
        b.run(0.5);
        b.user("off", [&] { s.loop(); });
        b.run(0.5);
    });
    add("a loop's end while paused", false, Settings{ true, 1, false, true }, false, 32.0, [=](Bench &b, Seekbar &s) {
        b.run(1.0);
        b.user("loop", [&] { s.loop(); });
        for (int i = 0; i < 40 && b.heard() < 32.72; ++i) b.run(0.01);
        b.pause(true);
        b.run(0.5);
        b.pause(false);
        b.run(1.5);
    });
    add("clicks and jumps by seeking", false, snap, false, 32.0, [=](Bench &b, Seekbar &s) {
        b.run(1.0);
        click(b, s, 50.1);
        b.run(0.5);
        b.user("jump 16", [&] { s.jump(16, false); });
        b.user("jump 16", [&] { s.jump(16, false); });
        b.run(0.5);
        b.user("press", [&] { s.press(300.0, false); });
        for (double x : { 301.0, 302.0, 306.0 }) b.user("drag", [&] { s.drag(x); });
        s.release();
        b.run(0.5);
    });
    add("without the mixer", true, off, false, 32.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(1.0);
        click(b, s, 60.0);
        b.run(0.5);
    });
    all.push_back({ "without a grid", true, snap, false, false, 32.0, [=](Bench &b, Seekbar &s) {
        s.hover(true);
        b.run(5.0);
        click(b, s, 34.0);
        b.run(0.5);
        b.user("jump 8 and a loop", [&] { s.jump(8, false); s.loop(); });
        click(b, s, 60.0);
        b.run(4.0);
    } });
    // From here on: what the log above left open, recorded from the same view
    const auto look = [](Bench &b, int times, double every) {
        for (int i = 0; i < times; ++i) {
            b.run(every);
            b.sample();
        }
    };
    add("how soon the track time is measured", true, plain, false, 30.0, [=](Bench &b, Seekbar &) {
        look(b, 14, 0.015);
        b.seekElsewhere(50.0);
        look(b, 14, 0.015);
    });
    add("a request overtaken by a seek from elsewhere", true, plain, false, 60.0, [=](Bench &b, Seekbar &s) {
        b.run(2.0);
        for (double to : { 90.0, 30.0 }) {
            b.seekElsewhere(to);
            b.user("jump 2", [&] { s.jump(2, false); });    // turned down once the DSP is elsewhere
            b.refuse = true;
            look(b, 10, 0.05);
            b.run(1.0);
        }
    });
    add("a waiting loop the DSP turns down twice", true, plain, false, 32.0, [=](Bench &b, Seekbar &s) {
        b.run(2.6);
        b.user("loop", [&] { s.loop(); });
        b.run(1.0);
        b.seekElsewhere(20.0);
        b.refuse = true;
        b.run(0.9);
        b.refuse = true;
        b.user("move 8", [&] { s.jump(8, true); });
        look(b, 16, 0.05);
    });
    // A defect: a seek from inside the loop to just past its end counts as
    // playback that ran over it, and goes back into it
    for (const bool dsp : { true, false }) {
        add(dsp ? "seeks from elsewhere past a loop's end" : "seeks from elsewhere past a loop's end, by seeking", dsp, plain, false,
            32.0, [=](Bench &b, Seekbar &s) {
            b.run(2.6);
            b.user("loop", [&] { s.loop(); });              // 34.25 to 38.25
            for (double past : { 0.2, 0.4, 0.6 }) {
                b.run(1.0);
                b.seekElsewhere(38.25 + past);
                b.run(1.0);
            }
        });
    }
    // A defect: with the bar hidden the drag is the first to make the beats
    // anew, which ends the loop, and what is dragged is no loop
    add("an Option-drag just after the grid's setting changed", true, noFollow, true, 58.0, [=](Bench &b, Seekbar &s) {
        b.run(2.0);
        b.user("loop", [&] { s.loop(); });
        b.run(1.0);
        s.settings(Settings{});
        b.user("press", [&] { s.press(590.0, true); });
        b.user("drag", [&] { s.drag(640.0); });
        b.user("release", [&] { s.release(); });
        b.run(0.5);
    });
    return all;
}

// The log of them all. `make` gives the seekbar and puts itself behind `bench`.
inline std::string play(const std::function<std::unique_ptr<Seekbar>(Bench &bench)> &make) {
    std::string log;
    for (const Scenario &scenario : scenarios()) {
        Bench bench;
        bench.dsp = scenario.dsp;
        std::unique_ptr<Seekbar> seekbar = make(bench);
        bench.seekbar = seekbar.get();
        bench.note("# %s", scenario.name);
        Grid grid;
        grid.change = scenario.change;
        seekbar->settings(scenario.settings);
        seekbar->track(kDuration, scenario.grid ? &grid : nullptr);
        bench.start(scenario.at);
        scenario.play(bench, *seekbar);
        bench.note("closed");
        seekbar.reset();
        log += bench.log;
    }
    return log;
}

}  // namespace mixerbench
