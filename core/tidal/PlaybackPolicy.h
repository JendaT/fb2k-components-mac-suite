//
//  PlaybackPolicy.h
//
//  How a stream is opened: which decoder may take it, whether it comes from an
//  address of its own or in segments, and what an answer or an end that isn't
//  right looks like
//

#pragma once

#include "tidal/Models.h"

JL_COMPONENT_BEGIN(tidal)

/// Tidal's signed CDN URLs end in "....mp4?token=...". foobar2000 derives a
/// file's extension from everything after the last dot, so the query string must
/// be stripped before the URL touches any SDK path API: a lookup by path sees
/// the extension "mp4?token=...", and the selected decoder runs the same check
/// again and rejects the stream.
std::string withoutQuery(std::string_view address);

/// A message without the queries of the addresses in it. foobar2000 and its
/// decoders word their errors as they like, and whoever has the query of a
/// signed address has the file.
std::string withoutSignatures(std::string_view message);

/// What decoders are looked up by, best guess first: the address's extension on
/// a synthetic local file name, so only extensions match and no input that takes
/// whole URL schemes, then the content type of the codec, then the containers
/// Tidal actually serves.
struct DecoderHints {
    OptionalText fileName;                // "track.mp4"
    const char *contentType = nullptr;    // null for a codec without one
    std::vector<const char *> otherFileNames;
};
DecoderHints decoderHints(std::string_view address, const OptionalText &codec);

/// Whether the stream is put together from segments (LOSSLESS and up), rather
/// than read from its address (HIGH, LOW, legacy).
bool isInSegments(const PlaybackInfo &info, bool isDashEnabled);

/// The address decoders are looked up by: the stream's, or that of its first
/// segment. Missing when the answer has neither.
OptionalText logicalAddress(const PlaybackInfo &info, bool isInSegments);

/// A track in segments can play while it downloads. FLAC only: the remux unwraps
/// FLAC frames, and FLAC is what Tidal serves in segments.
bool canStartEarly(const PlaybackInfo &info);

/// The type of all segments in one file, so that foobar2000 takes the FLAC
/// decoder for LOSSLESS instead of a generic MP4 demuxer (python-tidal's
/// MimeType.from_audio_codec map, tidalapi/media.py:138-157).
const char *assembledContentType(const OptionalText &codec);

/// A 5-minute track has ~50 MB in LOSSLESS and ~12 MB in HIGH. Anything under
/// ~500 KB is almost certainly a preview clip.
bool isPreviewSize(std::uint64_t bytes);

/// The end came although the catalogue promised more seconds.
bool isCutOff(double declaredSeconds, double playedSeconds);

/// Whether an error says that the signed address has run out.
bool isExpiredLink(std::string_view error);

// MARK: What the log says

std::string streamLine(const std::string &trackId, const PlaybackInfo &info);
std::string sizeLine(std::uint64_t bytes);
std::string assembledLine(const PlaybackInfo &info, std::size_t bytes);
std::string cutOffLine(double playedSeconds, double declaredSeconds);

JL_COMPONENT_END
