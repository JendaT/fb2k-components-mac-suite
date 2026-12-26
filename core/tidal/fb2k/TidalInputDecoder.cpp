//
//  TidalInputDecoder.cpp
//

#include "tidal/fb2k/TidalInputDecoder.h"

#include "common/Numbers.h"
#include "tidal/Arrival.h"
#include "tidal/PlaybackPolicy.h"
#include "tidal/URLUtils.h"
#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalDashFlacFile.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalMemoryFile.h"
#include "tidal/fb2k/TidalTrackInfo.h"
#include <algorithm>
#include <stdexcept>

JL_COMPONENT_BEGIN(tidal)

// Looks at the abort, ten in a second.
static constexpr int kResolveLooks = 450, kTrackLooks = 80, kReopenLooks = 100, kInfoLooks = 50, kAlbumArtistLooks = 50;

static const TidalServices &services() { return component().platform.services; }
static MonoTime now() { return component().platform.clock->awake(); }
static std::string elapsed(MonoTime from, MonoTime to) {
    return std::to_string(std::chrono::duration_cast<std::chrono::milliseconds>(to - from).count());
}

[[noreturn]] static void throwBadData(const std::string &message) {
    pfc::throw_exception_with_message<exception_io_data>(message.c_str());
}
[[noreturn]] static void throwAborted() { pfc::throw_exception_with_message<exception_aborted>("Operation aborted"); }

/// Not for the log or for foobar2000: it may hold the signed address.
static std::string rawMessageOf(const std::exception &e) { return e.what() ? e.what() : "(no message)"; }
static std::string messageOf(const std::exception &e) { return withoutSignatures(rawMessageOf(e)); }

/// `e` again, which is being handled. foobar2000 shows its message, so one with
/// a signed address goes on as another of the kinds that it tells apart.
[[noreturn]] static void rethrow(const std::exception &e) {
    const std::string message = messageOf(e);
    if (message == rawMessageOf(e)) throw;
    if (dynamic_cast<const exception_io_unsupported_format *>(&e)) pfc::throw_exception_with_message<exception_io_unsupported_format>(message.c_str());
    if (dynamic_cast<const exception_io_data *>(&e)) pfc::throw_exception_with_message<exception_io_data>(message.c_str());
    if (dynamic_cast<const exception_io_not_found *>(&e)) pfc::throw_exception_with_message<exception_io_not_found>(message.c_str());
    if (dynamic_cast<const exception_io *>(&e)) pfc::throw_exception_with_message<exception_io>(message.c_str());
    throw std::runtime_error(message);
}
template <class F> static auto withoutSecrets(F call) {
    try {
        return call();
    } catch (const std::exception &e) {
        rethrow(e);
    }
}

// MARK: Foobar2000's decoders

namespace {

class Candidates {
public:
    void addByFileName(const std::string &name) {
        pfc::list_t<input_entry::ptr> found;  // one for each lookup, which may reset it
        input_entry::g_find_inputs_by_path(found, name.c_str(), false);
        add(found);
    }
    void addByContentType(const char *type) {
        pfc::list_t<input_entry::ptr> found;
        input_entry::g_find_inputs_by_content_type(found, type, false);
        add(found);
    }
    const std::vector<input_entry::ptr> &all() const { return all_; }

private:
    void add(const pfc::list_t<input_entry::ptr> &found) {
        for (t_size i = 0; i < found.get_count(); ++i) {
            if (found[i].is_valid() && std::ranges::find(all_, found[i]) == all_.end()) all_.push_back(found[i]);
        }
    }
    std::vector<input_entry::ptr> all_;
};

}

static std::string decoderName(const input_entry::ptr &entry) {
    input_entry_v2::ptr v2;
    return entry->service_query_t(v2) ? v2->get_name() : "unnamed input";
}

/// `data` as a file, without copying it.
static service_ptr_t<file> fileOver(const SharedBytes &data, const char *contentType) {
    const auto out = fb2k::service_new<MemoryFile>();
    out->initWithData(data, *data, contentType);
    return out;
}

// Several inputs claim the same extension: foobar2000 registers both an "MP4
// Demuxer" and an "MP4 Stream Demuxer", and only one of them may accept a given
// stream. Which one comes first depends on the order of the inputs, which varies
// between launches, so picking the first claimer made playback work or fail
// seemingly at random. foobar2000's own g_open_from_list tries every one and
// goes on after a failure, as here, but says nothing of which took the stream.
static service_ptr_t<input_decoder> openDecoder(const std::string &url, const OptionalText &codec, const service_ptr_t<file> &stream,
                                                abort_callback &abort) {
    const DecoderHints hints = decoderHints(url, codec);
    Candidates candidates;
    if (hints.fileName) candidates.addByFileName(*hints.fileName);
    if (hints.contentType) candidates.addByContentType(hints.contentType);
    for (const char *name : hints.otherFileNames) candidates.addByFileName(name);
    if (candidates.all().empty()) throwBadData("No decoder found for stream URL");

    const std::string path = withoutQuery(url);
    const auto open = [&](const input_entry::ptr &entry) {
        service_ptr_t<input_decoder> out;
        entry->open_for_decoding(out, stream, path.c_str(), abort);
        logInfo(("Decoder opened the stream: " + decoderName(entry)).c_str());
        return out;
    };
    const auto reject = [&](const input_entry::ptr &entry, const std::exception &e) {
        if (abort.is_aborting()) throw exception_aborted();
        logInfo(("Decoder " + decoderName(entry) + " rejected the stream: " + messageOf(e) + " — trying next").c_str());
    };
    const std::vector<input_entry::ptr> &all = candidates.all();
    try {
        return open(all.front());
    } catch (const exception_aborted &) {
        throw;
    } catch (const std::exception &first) {
        reject(all.front(), first);
        for (std::size_t i = 1; i < all.size(); ++i) {
            try {
                return open(all[i]);
            } catch (const exception_aborted &) {
                throw;
            } catch (const std::exception &e) {
                reject(all[i], e);
            }
        }
        throw;  // the best guess knows best what is wrong. No exception_ptr: Wine's loses the message
    }
}

// MARK: Opening

TidalInputDecoder::~TidalInputDecoder() {
    m_isClosing = true;
    if (m_dashStream) m_dashStream->close();
}

TidalInputDecoder::Aborted TidalInputDecoder::abortedBy(abort_callback &abort) {
    return [this, &abort] { return abort.is_aborting() || m_isClosing; };
}

void TidalInputDecoder::open(const char *path, abort_callback &abort) {
    m_path = path;
    m_isClosing = false;
    m_hasReopened = false;
    logDebug("open() called with: " + m_path);

    const auto parsed = parseUrl(m_path);
    if (!parsed) {
        logError(("URL parsing returned nullopt for: " + m_path).c_str());
        throwBadData("Unsupported Tidal URL format");
    }
    if (parsed->type != ContentType::Track) {
        logError(("Not a track URL, got type: " + std::to_string(static_cast<int>(parsed->type)) + " id: " + parsed->id).c_str());
        throwBadData("Unsupported Tidal URL format");
    }
    m_trackId = parsed->id;
    m_pinnedQuality = parsed->quality;
    logDebug("Track ID: " + m_trackId + (m_pinnedQuality ? " (pinned " + std::string(qualityName(*m_pinnedQuality)) + ")" : ""));
    openStream(abort);
}

void TidalInputDecoder::resolveStream(StreamDone done) {
    if (m_pinnedQuality) services().streams.resolveStream(m_trackId, *m_pinnedQuality, std::move(done));
    else services().streams.resolveStream(m_trackId, std::move(done));
}

namespace {
struct StreamAnswer {
    Shared<PlaybackInfo> info;
    std::optional<Failure> failure;
};
struct TrackAnswer {
    Shared<Track> track;
    std::optional<Failure> failure;
};
}

static std::shared_ptr<Arrival<TrackAnswer>> askForTrack(const std::string &trackId) {
    const auto arrival = std::make_shared<Arrival<TrackAnswer>>();
    services().streams.fetchTrack(trackId, [arrival](const Shared<Track> &track, const std::optional<Failure> &failure) {
        arrival->bring({track, failure});
    });
    return arrival;
}

void TidalInputDecoder::openStream(abort_callback &abort) {
    logDebug("Resolving stream for track: " + m_trackId);

    // Every step below can block the playback thread, and foobar2000 opens the
    // next track only when the current one runs out, so whatever this takes is
    // heard as a gap between tracks. The log has the time of each.
    const MonoTime start = now();

    const auto arrival = std::make_shared<Arrival<StreamAnswer>>();
    resolveStream([arrival](const Shared<PlaybackInfo> &info, const std::optional<Failure> &failure) { arrival->bring({info, failure}); });
    // An answer that never comes would otherwise hang this thread forever, with
    // no way out of "Opening..." but to kill the program.
    switch (waitFor(*arrival, kResolveLooks, abortedBy(abort))) {
        case Waited::Aborted: throwAborted();
        case Waited::TimedOut:
            logError(("Stream resolution timed out for track " + m_trackId).c_str());
            throwBadData("Stream resolution timed out");
        case Waited::Arrived: break;
    }
    const StreamAnswer answer = arrival->take();
    if (answer.failure || !answer.info) {
        const std::string why = answer.failure ? answer.failure->message : "Failed to resolve stream";
        logError(("Stream resolution failed: " + why).c_str());
        throwBadData(why);
    }
    m_playbackInfo = answer.info;
    const MonoTime resolved = now();

    const PlaybackInfo &info = *m_playbackInfo;
    const bool inSegments = isInSegments(info, TidalConfig::isDASHEnabled());
    const OptionalText address = logicalAddress(info, inSegments);
    if (!address) {
        logError("Stream resolution returned neither URL nor DASH segments");
        throwBadData("No stream URL available");
    }
    m_streamUrl = *address;
    logDebug("Got stream URL, quality: " + info.qualityDescription());

    m_track = awaitTrack(abort);
    const MonoTime described = now();
    logInfo(streamLine(m_trackId, info).c_str());

    service_ptr_t<file> stream;
    const char *source = "http";
    if (inSegments) {
        const DashTrack dash = dashTrack(m_trackId, info);
        DashCache &cache = component().platform.dash;
        // Not there: the prefetch did not cover this track (the first one,
        // shuffle, a failed prefetch) or is still downloading it.
        const bool isThere = cache.cached(dash.id, dash.quality) != nullptr;
        source = isThere ? "prefetched" : "downloaded now";
        if (!isThere) {
            cache.abandonPrefetchesExcept(dash.id, dash.quality);
            if (openProgressive(dash, abort)) {
                const MonoTime done = now();
                logDebug("Open timing for track " + m_trackId + ": " + elapsed(start, done) + " ms total (resolve " + elapsed(start, resolved) +
                         ", metadata " + elapsed(resolved, described) + ", first audio " + elapsed(described, done) + " [progressive])");
                return;
            }
        }
        stream = openAssembled(dash, abort);
    } else {
        stream = openAddress(abort);
    }
    const MonoTime streamed = now();

    try {
        m_decoder = openDecoder(m_streamUrl, info.codec, stream, abort);
    } catch (const exception_aborted &) {
        throw;
    } catch (const std::exception &e) {
        // foobar2000 skips the track without a word.
        logError(("No decoder accepted the stream: " + messageOf(e)).c_str());
        rethrow(e);
    }
    if (!m_decoder.is_valid()) {
        logError("Failed to open stream decoder");
        throwBadData("Failed to open stream decoder");
    }

    const MonoTime done = now();
    logDebug("Open timing for track " + m_trackId + ": " + elapsed(start, done) + " ms total (resolve " + elapsed(start, resolved) + ", metadata " +
             elapsed(resolved, described) + ", stream " + elapsed(described, streamed) + " [" + source + "], decoder " + elapsed(streamed, done) + ")");
    logDebug("Stream opened successfully");
}

/// Null without an answer in time: the track plays without its tags.
Shared<Track> TidalInputDecoder::awaitTrack(abort_callback &abort) {
    const auto arrival = askForTrack(m_trackId);
    switch (waitFor(*arrival, kTrackLooks, abortedBy(abort))) {
        case Waited::Aborted: logDebug("Metadata fetch aborted"); return nullptr;
        case Waited::TimedOut: logDebug("Metadata fetch timed out"); return nullptr;
        case Waited::Arrived: break;
    }
    return arrival->take().track;
}

service_ptr_t<file> TidalInputDecoder::openAssembled(const DashTrack &dash, abort_callback &abort) {
    const Aborted isAborted = abortedBy(abort);
    const SharedBytes assembled = component().platform.dash.blob(dash, isAborted);
    // As an abort and not as a failure: foobar2000 would think the track is
    // broken and go on to the next, and so on through the playlist.
    if (isAborted()) throw exception_aborted();
    if (!assembled) throwBadData("DASH segment download failed");
    logInfo(assembledLine(*m_playbackInfo, assembled->size()).c_str());
    return fileOver(assembled, assembledContentType(m_playbackInfo->codec));
}

service_ptr_t<file> TidalInputDecoder::openAddress(abort_callback &abort) {
    service_ptr_t<file> out;
    try {
        filesystem::g_open(out, m_streamUrl.c_str(), filesystem::open_mode_read, abort);
    } catch (const exception_aborted &) {
        throw;  // see openAssembled
    } catch (const std::exception &e) {
        // Some HTTP layers turn an abort into another error.
        if (abortedBy(abort)()) throw exception_aborted();
        logError(("Failed to open stream file: " + messageOf(e)).c_str());
        throwBadData("Failed to open stream: " + messageOf(e));
    }

    // Preview clips and answers that were cut off end too early.
    try {
        const t_filesize size = out->get_size(abort);
        if (size == filesize_invalid) {
            logInfo("Stream file: size unknown (no Content-Length)");
        } else {
            logInfo(sizeLine(size).c_str());
            if (isPreviewSize(size)) {
                logError(("Stream too small (" + std::to_string(size) + " bytes) — likely a preview clip, account/track may be restricted").c_str());
            }
        }
    } catch (const std::exception &e) {
        logError(("get_size failed: " + messageOf(e)).c_str());
    }
    return out;
}

bool TidalInputDecoder::openProgressive(const DashTrack &dash, abort_callback &abort) {
    const PlaybackInfo &info = *m_playbackInfo;
    if (!canStartEarly(info)) return false;
    const std::shared_ptr<DashStream> stream = component().platform.dash.open(dash);
    if (!stream) return false;  // finished meanwhile: the whole of it is faster still

    // FLAC inputs only. A container demuxer probing raw FLAC can read a box
    // "size" out of the stream header and seek to it, and on this file a far
    // seek waits for the download, the very stall this avoids.
    Candidates candidates;
    candidates.addByFileName("track.flac");
    candidates.addByContentType("audio/flac");

    for (const auto &entry : candidates.all()) {
        // A file for each: one that rejects it leaves its read position wherever
        // it stopped.
        const auto flac = fb2k::service_new<DashFlacFile>();
        const auto positive = [](std::int64_t n) { return static_cast<std::uint64_t>(std::max<std::int64_t>(n, 0)); };
        flac->init(stream, positive(info.dashTotalDuration), positive(info.dashTimescale));
        try {
            entry->open_for_decoding(m_decoder, flac, "track.flac", abort);
            logInfo(("Decoder opened the progressive stream: " + decoderName(entry)).c_str());
            m_dashStream = stream;
            return true;
        } catch (const exception_aborted &) {
            stream->close();
            throw;
        } catch (const std::exception &e) {
            if (abortedBy(abort)()) {
                stream->close();
                throw exception_aborted();
            }
            logInfo(("Decoder " + decoderName(entry) + " rejected the progressive stream: " + messageOf(e)).c_str());
        }
    }

    m_decoder.release();
    stream->close();
    logInfo("Progressive start unavailable; waiting for the whole track instead");
    return false;
}

// MARK: Playing

void TidalInputDecoder::initialize(t_uint32 subsong, unsigned flags, abort_callback &abort) {
    m_subsong = subsong;
    m_flags = flags;
    if (!m_decoder.is_valid()) return;
    // The decoder may index the whole stream here rather than in open.
    const MonoTime start = now();
    withoutSecrets([&] { m_decoder->initialize(subsong, flags, abort); });
    logDebug("Decoder initialize for track " + m_trackId + ": " + elapsed(start, now()) + " ms");
}

bool TidalInputDecoder::run(audio_chunk &chunk, abort_callback &abort) {
    if (!m_decoder.is_valid()) return false;
    try {
        const bool more = m_decoder->run(chunk, abort);
        const double rate = chunk.get_sample_rate();
        if (more) {
            m_samplesDelivered += chunk.get_sample_count();
            if (rate > 0) m_decodedSeconds += static_cast<double>(chunk.get_sample_count()) / rate;
            return true;
        }
        const double declared = m_track ? static_cast<double>(m_track->duration) : 0;
        const double played = rate > 0 ? static_cast<double>(m_samplesDelivered) / rate : 0;
        if (isCutOff(declared, played)) logError(cutOffLine(played, declared).c_str());
        return false;
    } catch (const exception_aborted &) {
        throw;  // stop or next during a read is no fault to log
    } catch (const exception_io &e) {
        logError(("Decoder run() exception_io for track " + m_trackId + ": " + messageOf(e)).c_str());
        if (isExpiredLink(rawMessageOf(e))) {
            if (tryReopen(abort)) {
                logInfo("403 retry succeeded, resuming playback");
                return withoutSecrets([&] { return m_decoder->run(chunk, abort); });
            }
            logError("403 retry failed");
        }
        rethrow(e);
    } catch (const std::exception &e) {
        logError(("Decoder run() std::exception for track " + m_trackId + ": " + messageOf(e)).c_str());
        rethrow(e);
    }
}

void TidalInputDecoder::seek(double seconds, abort_callback &abort) {
    if (!m_decoder.is_valid()) return;
    if (m_dashStream) return seekProgressive(seconds, abort);

    // A seek sends a request of its own, so an address that has run out is
    // likeliest to show here.
    try {
        m_decoder->seek(seconds, abort);
        m_decodedSeconds = seconds;
        m_samplesDelivered = 0;
        return;
    } catch (const exception_aborted &) {
        throw;
    } catch (const exception_io &e) {
        logError(("Seek failed for track " + m_trackId + ": " + messageOf(e)).c_str());
        if (!isExpiredLink(rawMessageOf(e))) rethrow(e);
    } catch (const std::exception &e) {
        rethrow(e);
    }

    m_decodedSeconds = seconds;  // where the new stream goes on
    m_samplesDelivered = 0;
    if (!tryReopen(abort)) {
        logError("Seek re-resolve failed");
        throwBadData("Stream expired and could not be re-resolved");
    }
    logInfo("Seek succeeded after re-resolving the stream");
}

void TidalInputDecoder::seekProgressive(double seconds, abort_callback &abort) {
    logInfo(("Seek to " + num::fixed(seconds, 1) + "s before the download finished: waiting for the rest of track " + m_trackId).c_str());
    const Aborted isAborted = abortedBy(abort);
    const SharedBytes blob = m_dashStream->waitForBlob(isAborted);
    if (isAborted()) throw exception_aborted();
    if (!blob) throwBadData("DASH segment download failed");

    const auto whole = openDecoder(m_streamUrl, m_playbackInfo->codec, fileOver(blob, "audio/x-flac"), abort);
    whole->initialize(m_subsong, m_flags, abort);
    whole->seek(seconds, abort);

    m_decoder = whole;
    m_dashStream->close();
    m_dashStream = nullptr;
    m_decodedSeconds = seconds;
    m_samplesDelivered = 0;
}

bool TidalInputDecoder::tryReopen(abort_callback &abort) {
    if (m_hasReopened) return false;
    m_hasReopened = true;
    logDebug("Trying to re-resolve stream (403 retry)");

    try {
        services().streams.forgetStreams(m_trackId);
        const auto arrival = std::make_shared<Arrival<StreamAnswer>>();
        resolveStream([arrival](const Shared<PlaybackInfo> &info, const std::optional<Failure> &failure) { arrival->bring({info, failure}); });
        if (waitFor(*arrival, kReopenLooks, abortedBy(abort)) != Waited::Arrived) return false;
        const StreamAnswer answer = arrival->take();
        if (answer.failure || !answer.info) return false;
        if (!answer.info->streamUrl) {
            logDebug("tryReopen: no direct stream URL (DASH resolution), giving up");
            return false;
        }
        m_playbackInfo = answer.info;
        m_streamUrl = *answer.info->streamUrl;

        service_ptr_t<file> stream;
        try {
            filesystem::g_open(stream, m_streamUrl.c_str(), filesystem::open_mode_read, abort);
        } catch (...) {
            logError("tryReopen: failed to open new stream file");
            return false;
        }
        const auto decoder = openDecoder(m_streamUrl, m_playbackInfo->codec, stream, abort);
        if (!decoder.is_valid()) return false;
        m_decoder = decoder;
        m_decoder->initialize(m_subsong, m_flags, abort);

        // initialize() goes to the start, while foobar2000's clock goes on.
        if (m_decodedSeconds > 0) {
            if (!m_decoder->can_seek()) {
                logError("Re-resolved stream is not seekable; cannot resume mid-track");
                return false;
            }
            m_decoder->seek(m_decodedSeconds, abort);
            logInfo(("Resumed re-resolved stream at " + num::fixed(m_decodedSeconds, 1) + "s").c_str());
        }
        logDebug("Successfully re-resolved stream");
        return true;
    } catch (...) {
        return false;
    }
}

bool TidalInputDecoder::can_seek() {
    // The progressive stream itself cannot, but seekProgressive can.
    return m_dashStream || (m_decoder.is_valid() && m_decoder->can_seek());
}

bool TidalInputDecoder::get_dynamic_info(file_info &out, double &timestampDelta) {
    return m_decoder.is_valid() && withoutSecrets([&] { return m_decoder->get_dynamic_info(out, timestampDelta); });
}

bool TidalInputDecoder::get_dynamic_info_track(file_info &out, double &timestampDelta) {
    return m_decoder.is_valid() && withoutSecrets([&] { return m_decoder->get_dynamic_info_track(out, timestampDelta); });
}

void TidalInputDecoder::on_idle(abort_callback &abort) {
    if (m_decoder.is_valid()) withoutSecrets([&] { m_decoder->on_idle(abort); });
}

bool TidalInputDecoder::run_raw(audio_chunk &, mem_block_container &, abort_callback &) { throw pfc::exception_not_implemented(); }

// MARK: Info of what plays

void TidalInputDecoder::get_info(t_uint32 subsong, file_info &info, abort_callback &abort) {
    if (m_decoder.is_valid()) {
        try {
            m_decoder->get_info(subsong, info, abort);
        } catch (...) {
            // TIDAL's own will do.
        }
    }

    // Without the catalogue's, nothing: foobar2000 would store empty tags over
    // the decoder's own.
    if (m_track) {
        applyTrack(info, *m_track);
        metadb_info_container::ptr stored;
        if (!info.meta_exists("ALBUM ARTIST") && storedInfo(m_path, stored)) keepStoredAlbumArtist(info, stored);
    }

    // Switched off, TIDAL tracks carry none at all, whatever the decoder says.
    const bool hasGain = TidalConfig::isReplayGainEnabled();
    if (!hasGain) info.reset_replaygain();

    if (!m_playbackInfo) return;
    info.info_set(kMetadataQuality.data(), m_playbackInfo->qualityDescription().c_str());
    info.info_set(kMetadataTrackId.data(), m_trackId.c_str());
    if (hasGain) setGain(info, streamGain(*m_playbackInfo));
}

t_filestats TidalInputDecoder::get_file_stats(abort_callback &abort) {
    return m_decoder.is_valid() ? withoutSecrets([&] { return m_decoder->get_file_stats(abort); }) : unknownStats();
}

// MARK: Info of what doesn't

void TidalInfoReader::open(const char *path, abort_callback &abort) {
    logDebug(std::string("TidalInfoReader::open called with: ") + path);

    // foobar2000 stores whatever a reader that opened gives. So any failure has
    // to be an error, or Reload Info without a connection would replace good
    // tags with "Tidal Track <id>".
    const auto parsed = parseUrl(path);
    if (!parsed || parsed->type != ContentType::Track) {
        logDebug("TidalInfoReader: URL parsing failed or not a track");
        return;
    }
    m_path = path;
    m_trackId = parsed->id;
    logDebug("TidalInfoReader: track ID = " + m_trackId);

    const auto arrival = askForTrack(m_trackId);
    switch (waitFor(*arrival, kInfoLooks, [&abort] { return abort.is_aborting(); })) {
        case Waited::Aborted:
            logDebug("TidalInfoReader: aborted while fetching metadata");
            throwAborted();
        case Waited::TimedOut:
            logError(("TidalInfoReader: metadata fetch timed out for track " + m_trackId).c_str());
            throwBadData("Tidal metadata fetch timed out");
        case Waited::Arrived: break;
    }
    const TrackAnswer answer = arrival->take();
    if (answer.failure) {
        logError(("TidalInfoReader: metadata fetch failed: " + answer.failure->message).c_str());
        throwBadData("Tidal metadata unavailable: " + answer.failure->message);
    }
    m_track = answer.track;
    if (m_track) logDebug("TidalInfoReader: got metadata - title=" + m_track->title + ", artist=" + m_track->artist.value_or("(nil)"));
    else logDebug("TidalInfoReader: no metadata and no error");
}

/// Has the track's album artist looked up. Gives up after 5 seconds; the lookup
/// goes on and the next read finds its answer.
static void awaitAlbumArtist(const Track &track, abort_callback &abort) {
    if (!track.albumArtist.value_or("").empty() || track.albumId.value_or("").empty()) return;
    const auto arrival = std::make_shared<Arrival<bool>>();
    services().albumArtists.lookUpArtist(*track.albumId, [arrival](const OptionalText &) { arrival->bring(true); });
    switch (waitFor(*arrival, kAlbumArtistLooks, [&abort] { return abort.is_aborting(); })) {
        case Waited::Aborted: throwAborted();
        case Waited::TimedOut: logDebug("TidalInfoReader: album artist lookup timed out"); break;
        case Waited::Arrived: break;
    }
}

void TidalInfoReader::get_info(t_uint32, file_info &info, abort_callback &abort) {
    logDebug("TidalInfoReader::get_info called, trackID=" + m_trackId + ", hasTrackInfo=" + (m_track ? "yes" : "no"));

    if (m_track) {
        // The album is asked for only when the entry has info already, i.e. on
        // Reload Info. A first read happens while tracks are being added, and
        // the browser's Play and a pull wait for all of them.
        metadb_info_container::ptr stored;
        const bool isReload = storedInfo(m_path, stored);
        if (isReload) awaitAlbumArtist(*m_track, abort);
        applyTrack(info, *m_track, true);
        if (isReload) keepStoredAlbumArtist(info, stored);
    } else {
        logDebug("TidalInfoReader: no track info, using fallback");
        setTags(info, placeholderTags(m_trackId));
    }
    if (!m_trackId.empty()) info.info_set(kMetadataTrackId.data(), m_trackId.c_str());
}

t_filestats TidalInfoReader::get_file_stats(abort_callback &) { return unknownStats(); }

// MARK: The services

namespace {

class TidalInputEntry : public input_entry_v2 {
public:
    bool is_our_content_type(const char *) override { return false; }

    // Tracks only. An album or a playlist can't be decoded: it would look normal
    // in a playlist and fail when it is played. The browser expands those.
    bool is_our_path(const char *path, const char *) override { return path && *path && isPlayableTrackUrl(path); }

    void open_for_decoding(service_ptr_t<input_decoder> &out, service_ptr_t<file>, const char *path, abort_callback &abort) override {
        const auto made = fb2k::service_new<TidalInputDecoder>();
        made->open(path, abort);
        out = made;
    }
    void open_for_info_read(service_ptr_t<input_info_reader> &out, service_ptr_t<file>, const char *path, abort_callback &abort) override {
        const auto made = fb2k::service_new<TidalInfoReader>();
        made->open(path, abort);
        out = made;
    }
    void open_for_info_write(service_ptr_t<input_info_writer> &, service_ptr_t<file>, const char *, abort_callback &) override {
        pfc::throw_exception_with_message<exception_io_unsupported_format>("Tidal streams are read-only");
    }
    void get_extended_data(service_ptr_t<file>, const playable_location &, const GUID &, mem_block_container &, abort_callback &) override {}

    unsigned get_flags() override { return 0; }
    GUID get_guid() override { return kTidalInputGuid; }
    const char *get_name() override { return "Tidal Integration"; }
    GUID get_preferences_guid() override { return pfc::guid_null; }
    bool is_low_merit() override { return false; }
};

service_factory_single_t<TidalInputEntry> g_input;

/// Turns pasted tidal.com links into tidal://track/<id>, so that the entry has
/// its info at once and the input needn't read the link at every open. A link
/// may only point at something playable (SDK/link_resolver.h), hence tracks.
class TidalLinkResolver : public link_resolver {
public:
    bool is_our_path(const char *path, const char *) override {
        if (!path || !*path || std::string_view(path).starts_with("tidal://")) return false;
        return isPlayableTrackUrl(path);
    }
    void resolve(service_ptr_t<file>, const char *path, pfc::string_base &out, abort_callback &) override {
        const auto parsed = parseUrl(path ? path : "");
        if (!parsed || parsed->type != ContentType::Track) throwBadData("Not a Tidal track link");
        out = trackUrl(parsed->id).c_str();
    }
};

service_factory_single_t<TidalLinkResolver> g_linkResolver;

}

JL_COMPONENT_END
