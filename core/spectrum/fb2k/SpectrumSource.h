//
//  SpectrumSource.h
//
//  SpectrumReader on the foobar2000 visualisation stream.
//

#pragma once

#include <SDK/foobar2000.h>
#include "spectrum/SpectrumReader.h"

JL_COMPONENT_BEGIN(spectrum)

class SpectrumSource : public SpectrumReader {
public:
    bool isOpen() const override { return _stream.is_valid(); }
    void open() override;
    void close() override { _stream.release(); }
    void requestHistory(double seconds) override { _stream->request_backlog(seconds); }
    bool now(double& time) override { return _stream->get_absolute_time(time); }
    bool read(double from, double length, SpectrumAudio& audio) override;
    void noteReady(std::int64_t ms) override;

private:
    service_ptr_t<visualisation_stream_v2> _stream;
    audio_chunk_impl _chunk;      // reused by read()
};

JL_COMPONENT_END
