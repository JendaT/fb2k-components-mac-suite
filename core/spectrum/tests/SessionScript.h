//
//  SessionScript.h
//
//  Plays a made-up evening to a panel: shown, covered, resized, hidden, paused,
//  put away. What it asks of the stream and gives the view to show comes out
//  as text, one line a step.
//

#pragma once

#include "common/Numbers.h"
#include "spectrum/tests/EngineScenarios.h"

namespace session {

struct Playback {
    scenarios::FakeStream stream;
    bool paused = false;
    std::string told;                // since the last line

    Playback() {
        stream.rate = 48000;
        stream.signal = [this](std::int64_t i, unsigned c) { return 0.5 * scenarios::sineAt(1000.0, stream.rate, i, 0.7 * c); };
    }
    void opened() { told += " open"; }
    void closed() { told += " close"; }
    void ready(std::int64_t ms) { told += " ready:" + std::to_string(ms); }
    void rate(double hz) { told += " rate " + jl::num::fixed(hz, 0); }
    void clear() { told += " clear"; }
    void firstLive(int ms) { told += " live-after " + std::to_string(ms); }
    void levels(const float* bars, const float* shadow, const float* peaks, const float* side, std::size_t count) {
        told += " levels " + std::to_string(count);
        for (const float* layer : {bars, shadow, peaks, side})
            told += layer ? " " + jl::num::fixed(count ? *std::max_element(layer, layer + count) : 0, 3) : " -";
    }
};

// Panel: enter, leave, show, hide, unhide, cover(bool), frame(seconds), width(bars that fit), store(key, value).
template <class Panel> std::string script(Panel& panel, Playback& playback, const std::function<void(double)>& passTime) {
    std::string out;
    double now = 100;
    const auto step = [&](const std::string& name) { out += name + ":" + std::exchange(playback.told, {}) + "\n"; };
    const auto frames = [&](const std::string& name, int count, double interval = 1.0 / 60) {
        for (int i = 0; i < count; ++i) {
            now += interval;
            passTime(interval);
            if (playback.stream.playing && !playback.paused) playback.stream.now += interval;
            panel.frame(now);
            step(name + " " + std::to_string(i));
        }
    };
    auto& stream = playback.stream;
    stream.now = 10;
    stream.first = 10.35;            // a new stream has nothing older

    panel.now(now);
    panel.enter();
    step("enter");
    frames("until live", 30);
    frames("too soon for a frame", 4, 0.008);
    frames("a slow one", 2, 0.4);
    panel.width(60);
    step("wider");
    panel.width(60);
    step("as wide");
    frames("after it", 2);
    panel.store("draw_mode", 0);
    panel.store("bar_count", 48);
    step("48 bars");
    panel.width(70);
    step("wider, bars stay");
    frames("bars", 2);
    panel.store("bar_count", 0);
    step("as many as fit");
    frames("automatic bars", 1);
    panel.store("stereo_mode", 1);
    frames("with the side", 2);
    stream.rate = 96000;
    frames("another rate", 2);
    panel.cover(true);
    frames("covered", 2);
    panel.cover(false);
    frames("uncovered", 2);
    playback.paused = true;
    frames("paused", 2);
    playback.paused = false;

    panel.hide();
    step("hidden");
    now += 5;
    passTime(5);
    stream.now += 5;
    panel.now(now);
    panel.show();
    step("shown");
    frames("again", 2);

    // Shown with nothing to hear yet, a while after playback began.
    panel.hide();
    stream.first = 1e6;
    panel.now(now);
    panel.show();
    frames("nothing to hear", 20);
    stream.first = 0;
    frames("heard", 2);

    stream.playing = false;
    frames("stopped", 90);
    panel.leave();
    step("left");
    // Not playing when it is shown: how long the first frame takes says nothing.
    panel.now(now);
    panel.enter();
    step("in again");
    frames("silent", 20);
    stream.playing = true;
    frames("plays", 2);
    return out;
}

}
