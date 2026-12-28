//
//  SpectrumSession.h
//
//  A panel that plays along: which refreshes of the display become frames,
//  how much time each one covers, and what is new to draw.
//

#pragma once

#include <functional>
#include <optional>
#include "spectrum/SpectrumEngine.h"

JL_COMPONENT_BEGIN(spectrum)

class SpectrumSession {
public:
    SpectrumSession(std::unique_ptr<SpectrumReader> reader, std::shared_ptr<const Clock> clock);

    // `fittingBars` is what the panel has room for now.
    void apply(SettingsStore& store, int fittingBars);
    // The panel has another size. Taken only while the bars follow it.
    void setFittingBars(int count);

    // The panel came into a window, hidden or not: by the time a hidden page
    // or folded pane is shown, the stream has its audio.
    void open() { _engine.ensureStream(); }
    // It left the window, or foobar2000 quits.
    void close() { _engine.suspend(); }
    // It was hidden. The levels start again from silence, but the stream
    // stays: a new one has no audio for the first seconds of playback, which
    // was the delay before the bars moved each time the panel was shown again.
    // Peaks held until clicked stay: they are what is being collected.
    void clear() { _engine.reset(true); }
    // The peaks start again from the current levels.
    void resetPeaks() { _engine.resetPeaks(); }

    // The frame timer starts, at the display's time `now`, or stops.
    void start(double now);
    void stop();
    // Whether a refresh of the display becomes a frame. On fast displays every
    // second (or third) one does, an even cadence of 60-90 fps instead of
    // drawing at up to 240 Hz.
    bool isDue(double now) const { return !(_lastFrame > 0 && now - _lastFrame < kShortestFrame); }

    struct Frame {
        bool live = false;                        // there is audio, at sampleRate()
        bool changed = false;                     // or levels are still settling, or just did: draw
        // A console line's worth: the first audio came this many ms after the
        // panel was shown during playback. Only when that is long. A panel
        // keeps its stream while hidden, so it starts at once; the one of full
        // screen opens its own, which waits about one output buffer.
        std::optional<int> lateBy = {};
    };
    // Not `visible`, hidden or fully covered: nothing happens. `isPlaying` is
    // asked at the first frame that is seen.
    Frame frame(double now, bool visible, const std::function<bool()>& isPlaying);

    double sampleRate() const { return _engine.sampleRate(); }
    const std::vector<float>& bars() const { return _engine.bars(); }
    const std::vector<float>& shadow() const { return _engine.shadow(); }
    const std::vector<float>& peaks() const { return _engine.peaks(); }
    const std::vector<float>& side() const;       // empty without a side channel

private:
    static constexpr double kShortestFrame = 0.0105;

    SpectrumEngine _engine;
    EngineSettings _settings;                     // as last applied
    bool _autoBars = false;                       // the bar count follows the panel's size
    double _lastFrame = 0;                        // 0 before the first
    double _startedAt = 0;                        // until the first frame after start()
    double _shownAt = 0;                          // 0 once audio came, or not shown
    bool _shownPlaying = false;
    bool _seen = false;                           // the last frame was
};

JL_COMPONENT_END
