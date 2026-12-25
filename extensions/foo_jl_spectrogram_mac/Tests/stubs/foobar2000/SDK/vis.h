#pragma once
#include "foobar2000.h"

using audio_sample = double;

class audio_chunk_impl {
public:
    unsigned get_channel_count() const { return stub::playback.channels; }
    size_t get_sample_count() const { return frames; }
    const audio_sample* get_data() const { return data.data(); }
    double get_sample_rate() const { return stub::playback.rate; }
    std::vector<double> data;
    size_t frames = 0;
};
using audio_chunk = audio_chunk_impl;

class visualisation_stream_v2 {
public:
    enum { channel_mode_default };
    void set_channel_mode(unsigned) {}
    void request_backlog(double) {}
    bool get_absolute_time(double& time) { return stub::playback.now(time); }
    bool get_chunk_absolute(audio_chunk& chunk, double from, double length) {
        return stub::playback.chunk(from, length, chunk.data, chunk.frames);
    }
    void released() { stub::playback.release(); }
};

class visualisation_manager {
public:
    static service_ptr_t<visualisation_manager> get() { static visualisation_manager manager; return &manager; }
    void create_stream(service_ptr_t<visualisation_stream_v2>& out, unsigned) {
        static visualisation_stream_v2 stream;
        stub::playback.open();
        out = &stream;
    }
};
