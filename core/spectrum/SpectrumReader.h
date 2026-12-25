//
//  SpectrumReader.h
//
//  Where SpectrumEngine gets its audio from. The component's own reads the
//  foobar2000 visualisation stream (fb2k/SpectrumSource.h); a test can
//  play anything.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include "common/Base.h"

JL_COMPONENT_BEGIN(spectrum)

// One read: interleaved samples, valid until the reader's next call.
struct SpectrumAudio {
    const double* samples = nullptr;
    unsigned channels = 0;
    std::size_t frames = 0;
    double rate = 0.0;
};

// Every call but isOpen() and close() may throw; the engine catches it.
class SpectrumReader {
public:
    virtual ~SpectrumReader() = default;

    virtual bool isOpen() const = 0;
    // Leaves the reader closed when there is nothing to read from.
    virtual void open() = 0;
    virtual void close() = 0;

    // Keep at least this many seconds behind the playback position.
    virtual void requestHistory(double seconds) = 0;
    // The playback position in stream time; false when stopped.
    virtual bool now(double& time) = 0;
    // `length` seconds from stream time `from`; false when they are not there.
    virtual bool read(double from, double length, SpectrumAudio& audio) = 0;

    // The first audio after open() arrived this long after it was first wanted.
    virtual void noteReady(std::int64_t ms) = 0;
};

JL_COMPONENT_END
