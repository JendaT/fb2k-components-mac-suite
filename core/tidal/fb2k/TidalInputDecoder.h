//
//  TidalInputDecoder.h
//  foo_jl_tidal_mac
//
//  Input decoder for tidal:// URLs
//

#pragma once

#include "../fb2k_sdk.h"
#include "../Core/TidalModels.h"
#import "../Services/TidalStreamResolver.h"
#include "../Core/TidalNamespace.h"
#include "tidal/DashCache.h"
#include <atomic>
#include <optional>
#include <string>

namespace tidal {

// Input decoder for Tidal streaming URLs
// Wraps underlying HTTP decoder after resolving stream URL
class TidalInputDecoder : public input_decoder_v2 {
public:
    TidalInputDecoder();
    ~TidalInputDecoder();

    // input_info_reader interface
    t_uint32 get_subsong_count() override;
    t_uint32 get_subsong(t_uint32 p_index) override;
    void get_info(t_uint32 p_subsong, file_info& p_info, abort_callback& p_abort) override;
    t_filestats get_file_stats(abort_callback& p_abort) override;

    // input_decoder interface
    void initialize(t_uint32 p_subsong, unsigned p_flags, abort_callback& p_abort) override;
    bool run(audio_chunk& p_chunk, abort_callback& p_abort) override;
    void seek(double p_seconds, abort_callback& p_abort) override;
    bool can_seek() override;
    bool get_dynamic_info(file_info& p_out, double& p_timestamp_delta) override;
    bool get_dynamic_info_track(file_info& p_out, double& p_timestamp_delta) override;
    void on_idle(abort_callback& p_abort) override;

    // input_decoder_v2 interface
    bool run_raw(audio_chunk& out, mem_block_container& outRaw, abort_callback& abort) override;
    void set_logger(event_logger::ptr ptr) override;

    // Opening
    void open(const char* p_path, abort_callback& p_abort);

private:
    // Resolve stream and open underlying decoder
    void openStream(abort_callback& p_abort);

    // Try to reopen on 403 error
    bool tryReopen(abort_callback& p_abort);

    // Start a DASH FLAC track before its download finishes: open fb2k's FLAC
    // decoder on the remuxed stream. False when the track cannot be served
    // that way, leaving the caller to wait for the whole blob instead.
    bool openProgressive(const DashTrack& dash, JLTidalPlaybackInfo* info, abort_callback& p_abort);

    // Seek while still progressive: wait for the whole blob, then hand over
    // to the MP4 demuxer, which can seek anywhere in it.
    void seekProgressive(double p_seconds, abort_callback& p_abort);

    // Ask the resolver for this entry's stream, honouring its quality pin.
    void resolveStream(NSString* trackIDStr, JLTidalStreamResolverCompletion completion);

    // Seconds of audio delivered so far (reset by seek).
    double decodedSeconds() const { return m_decodedSeconds; }

    std::string m_path;  // as the playlist entry has it
    std::string m_trackID;
    // Quality pinned on the playlist entry ("?q="); empty = global preference.
    std::optional<JLTidalQuality> m_pinnedQuality;
    std::string m_streamURL;
    __strong JLTidalPlaybackInfo* m_playbackInfo;
    __strong JLTidalTrack* m_trackInfo;
    service_ptr_t<input_decoder> m_decoder;
    // Set while m_decoder reads a download still in flight (openProgressive).
    std::shared_ptr<DashStream> m_dashStream;
    event_logger::ptr m_logger;
    std::atomic<bool> m_abortFlag;
    // Decoded position, so a mid-track re-resolve can seek back to where
    // playback actually was instead of restarting the track.
    double m_decodedSeconds = 0.0;
    bool m_initialized;
    unsigned m_flags;
    t_uint32 m_subsong;
    bool m_403Retry;
    uint64_t m_samplesDelivered;
};

// Info reader that fetches metadata from Tidal API
class TidalInfoReader : public input_info_reader {
public:
    TidalInfoReader();

    // Open and fetch metadata
    void open(const char* p_path, abort_callback& p_abort);

    // input_info_reader interface
    t_uint32 get_subsong_count() override { return 1; }
    t_uint32 get_subsong(t_uint32 p_index) override { return 0; }
    void get_info(t_uint32 p_subsong, file_info& p_info, abort_callback& p_abort) override;
    t_filestats get_file_stats(abort_callback& p_abort) override;

private:
    std::string m_path;
    std::string m_trackID;
    __strong JLTidalTrack* m_trackInfo;
};

// Input entry for registering the decoder
class TidalInputEntry : public input_entry_v2 {
public:
    bool is_our_content_type(const char* p_type) override;
    bool is_our_path(const char* p_full_path, const char* p_extension) override;

    void open_for_decoding(service_ptr_t<input_decoder>& p_instance,
                           service_ptr_t<file> p_filehint,
                           const char* p_path,
                           abort_callback& p_abort) override;

    void open_for_info_read(service_ptr_t<input_info_reader>& p_instance,
                            service_ptr_t<file> p_filehint,
                            const char* p_path,
                            abort_callback& p_abort) override;

    void open_for_info_write(service_ptr_t<input_info_writer>& p_instance,
                             service_ptr_t<file> p_filehint,
                             const char* p_path,
                             abort_callback& p_abort) override;

    void get_extended_data(service_ptr_t<file> p_filehint,
                           const playable_location& p_location,
                           const GUID& p_guid,
                           mem_block_container& p_out,
                           abort_callback& p_abort) override;

    unsigned get_flags() override;

    // input_entry_v2 interface
    GUID get_guid() override;
    const char* get_name() override;
    GUID get_preferences_guid() override;
    bool is_low_merit() override;
};

// Writes a track's catalogue metadata as TidalInfoReader::get_info does, so
// info stored from a list entry equals what reading the track would store.
void fillTidalTrackInfo(file_info &info, JLTidalTrack *track);

// Removes ReplayGain from the library's stored info for every Tidal track in
// any playlist, without touching the network. The info reader stores what it
// read, so switching "Use TIDAL ReplayGain" off would otherwise only reach
// tracks whose info is read again. Main thread only. Returns tracks changed.
size_t stripStoredTidalReplayGain();

} // namespace tidal
