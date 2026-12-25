#pragma once

//
// The visualisation services, played by the test that sets `current`.
//

#include "foobar2000.h"

using audio_sample = double;   // as on a 64-bit Mac

class audio_chunk {
public:
    void set_data(std::vector<audio_sample> samples, t_size frames, unsigned channels, double rate) {
        _samples = std::move(samples);
        _frames = frames;
        _channels = channels;
        _rate = rate;
    }
    const audio_sample* get_data() const { return _samples.data(); }
    t_size get_sample_count() const { return _frames; }
    unsigned get_channel_count() const { return _channels; }
    double get_sample_rate() const { return _rate; }
private:
    std::vector<audio_sample> _samples;
    t_size _frames = 0;
    unsigned _channels = 0;
    double _rate = 0;
};
using audio_chunk_impl = audio_chunk;

class visualisation_stream_v2 {
public:
    enum { channel_mode_default = 0 };
    virtual ~visualisation_stream_v2() = default;
    virtual bool get_absolute_time(double& time) = 0;
    virtual bool get_chunk_absolute(audio_chunk& chunk, double from, double length) = 0;
    virtual void request_backlog(double seconds) = 0;
    virtual void set_channel_mode(unsigned mode) = 0;
    virtual void released() = 0;       // the last pointer to it is gone
};

class visualisation_manager {
public:
    virtual ~visualisation_manager() = default;
    virtual void create_stream(service_ptr_t<visualisation_stream_v2>& out, unsigned flags) = 0;
    static service_ptr_t<visualisation_manager> get() { return current; }
    static service_ptr_t<visualisation_manager> tryGet() { return current; }
    static inline visualisation_manager* current = nullptr;
};
