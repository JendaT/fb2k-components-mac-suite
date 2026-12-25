//
//  SpectrogramSession.h
//
//  A panel that plays along: which columns are due at each frame of the
//  display, and their levels. The view owns the picture and the frame timer.
//

#pragma once

#include "spectrogram/SpectrogramClock.h"
#include "spectrogram/SpectrogramEngine.h"
#include "spectrogram/SpectrogramSettings.h"
#include "spectrogram/WindowReader.h"
#include <functional>

JL_COMPONENT_BEGIN(spectrogram)

// Which refreshes of the display become frames. On fast displays every second
// (or third) one does, an even cadence of 60-90 fps instead of drawing at up
// to 240 Hz.
class FramePacer {
public:
    void restart() { _last = 0.0; }
    bool due(double host) const { return !(_last > 0.0 && host - _last < kMinInterval); }
    void drawn(double host) { _last = host; }

private:
    static constexpr double kMinInterval = 0.0105;
    double _last = 0.0;     // host time of the previous frame, 0 before the first
};

class SpectrogramSession {
public:
    explicit SpectrogramSession(std::unique_ptr<AudioSource> source,
                                SpectrogramEngine::BinLevels levels = SpectrogramEngine::binLevels)
        : _engine(levels), _reader(std::move(source)) {}

    void apply(const config::Analysis& analysis);

    // One frame at host time `host`, for a picture `rows` pixels high and with
    // `columnsPerPoint` columns to a point. `column` gets the levels of each
    // new column, oldest first. Returns how far time has moved past the newest
    // one, in columns (0..1): the picture is drawn shifted by it, also when no
    // column was added. Nothing: the picture stays as it is.
    using Column = std::function<void(const float* levels, int rows)>;
    std::optional<double> frame(double host, int rows, double columnsPerPoint, const Column& column);

    // The panel is hidden or covered. The stream and the picture stay; the
    // next columns join the picture with a visible seam.
    void pause() { _clock.reset(); }
    // The panel came into a window or left it; also quit.
    void open() { _reader.source().open(); }
    void close() { _reader.suspend(); _clock.reset(); }

    // Freeze in the panel's menu: keeps the picture, isn't stored.
    bool frozen() const { return _frozen; }
    void toggleFrozen() { _frozen = !_frozen; }

private:
    SpectrogramEngine _engine;
    WindowReader _reader;
    SpectrogramClock _clock;
    int  _channel = config::kDefaultChannel;
    int  _scrollSpeed = config::kDefaultScrollSpeed;
    bool _frozen = false;
    std::vector<float> _samples, _levels;
};

JL_COMPONENT_END
