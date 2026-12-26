//
//  TidalInputDecoder.h
//
//  Input for tidal:// URLs: resolves the stream, hands it to foobar2000's own
//  decoder for it and passes that one's audio on
//

#pragma once

#include <SDK/foobar2000.h>
#include "tidal/DashCache.h"
#include "tidal/StreamResolver.h"
#include <atomic>

JL_COMPONENT_BEGIN(tidal)

class TidalInputDecoder : public input_decoder_v2 {
public:
    ~TidalInputDecoder();

    void open(const char *path, abort_callback &abort);

    // input_info_reader interface
    t_uint32 get_subsong_count() override { return 1; }
    t_uint32 get_subsong(t_uint32) override { return 0; }
    void get_info(t_uint32 subsong, file_info &info, abort_callback &abort) override;
    t_filestats get_file_stats(abort_callback &abort) override;

    // input_decoder interface
    void initialize(t_uint32 subsong, unsigned flags, abort_callback &abort) override;
    bool run(audio_chunk &chunk, abort_callback &abort) override;
    void seek(double seconds, abort_callback &abort) override;
    bool can_seek() override;
    bool get_dynamic_info(file_info &out, double &timestampDelta) override;
    bool get_dynamic_info_track(file_info &out, double &timestampDelta) override;
    void on_idle(abort_callback &abort) override;

    // input_decoder_v2 interface
    bool run_raw(audio_chunk &out, mem_block_container &outRaw, abort_callback &abort) override;
    void set_logger(event_logger::ptr) override {}

private:
    using Aborted = std::function<bool()>;
    Aborted abortedBy(abort_callback &abort);

    void openStream(abort_callback &abort);

    /// Asks for this entry's stream, honouring its quality pin.
    void resolveStream(StreamDone done);
    Shared<Track> awaitTrack(abort_callback &abort);

    service_ptr_t<file> openAssembled(const DashTrack &dash, abort_callback &abort);
    service_ptr_t<file> openAddress(abort_callback &abort);

    /// Starts a FLAC track before its download finishes: opens foobar2000's FLAC
    /// decoder on the remuxed stream. False when the track cannot be served
    /// that way, and the whole of it has to be waited for.
    bool openProgressive(const DashTrack &dash, abort_callback &abort);

    /// Seeks while still progressive: waits for the whole track, then hands over
    /// to the MP4 demuxer, which can seek anywhere in it.
    void seekProgressive(double seconds, abort_callback &abort);

    /// After the signed address has run out: resolves the stream again and goes
    /// on where playback was. Once per open.
    bool tryReopen(abort_callback &abort);

    std::string m_path;  // as the playlist entry has it
    std::string m_trackId;
    std::optional<Quality> m_pinnedQuality;  // "?q=" of the entry; none: the preference
    std::string m_streamUrl;
    Shared<PlaybackInfo> m_playbackInfo;
    Shared<Track> m_track;
    service_ptr_t<input_decoder> m_decoder;
    std::shared_ptr<DashStream> m_dashStream;  // while m_decoder reads a download still on its way
    std::atomic<bool> m_isClosing{false};
    /// Where playback is, so that a stream resolved again can go on there.
    double m_decodedSeconds = 0;
    std::uint64_t m_samplesDelivered = 0;  // since the start or the last seek
    unsigned m_flags = 0;
    t_uint32 m_subsong = 0;
    bool m_hasReopened = false;
};

/// Track info for an entry that is not playing, from TIDAL's API.
class TidalInfoReader : public input_info_reader {
public:
    void open(const char *path, abort_callback &abort);

    t_uint32 get_subsong_count() override { return 1; }
    t_uint32 get_subsong(t_uint32) override { return 0; }
    void get_info(t_uint32 subsong, file_info &info, abort_callback &abort) override;
    t_filestats get_file_stats(abort_callback &abort) override;

private:
    std::string m_path;
    std::string m_trackId;
    Shared<Track> m_track;
};

JL_COMPONENT_END
