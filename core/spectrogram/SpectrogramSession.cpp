#include "spectrogram/SpectrogramSession.h"

JL_COMPONENT_BEGIN(spectrogram)

void SpectrogramSession::apply(const config::Analysis& analysis) {
    _engine.configure(analysis.engine);
    _channel = analysis.channel;
    _scrollSpeed = analysis.scrollSpeed;
}

// Columns sit on a fixed time grid (one per device pixel of travel). Each
// frame renders the grid points SpectrogramClock says the display has passed.
std::optional<double> SpectrogramSession::frame(double host, int rows, double columnsPerPoint, const Column& column) {
    if (_frozen || rows <= 0 || !_reader.source().playing()) {
        _clock.reset();
        return std::nullopt;
    }

    const std::optional<double> now = _reader.source().now();
    const double hop = 1.0 / (_scrollSpeed * columnsPerPoint);
    const int due = _clock.due(host, now.has_value(), now.value_or(0.0), hop);

    _engine.setRows(rows);
    _levels.resize(static_cast<std::size_t>(rows));

    int produced = 0;
    bool retried = false;
    while (produced < due) {
        const double time = _clock.next(hop);
        _engine.setSampleRate(_reader.sampleRate());
        if (!_reader.read(time, _engine.windowLength(), _channel, _samples)) {
            // A new sample rate changes the window length: read again.
            // Otherwise the audio is not there yet; pick up next frame.
            if (!retried && _reader.sampleRate() != _engine.sampleRate()) {
                retried = true;
                continue;
            }
            break;
        }
        _engine.renderColumn(_samples.data(), _levels.data());
        column(_levels.data(), rows);
        _clock.advance(hop);
        produced++;
    }
    return _clock.phase(hop);
}

JL_COMPONENT_END
