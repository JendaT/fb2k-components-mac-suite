//
//  ManifestParser.h
//
//  Parsing of Tidal playbackinfo manifests (BTS/JSON and DASH MPD)
//
//  DASH semantics mirror python-tidal DashInfo (tidalapi/media.py):
//    - Segment count = 1 (init) + sum(r + 1) over SegmentTimeline <S> elements
//    - $Number$ iterates from 0; media[$Number$=0] IS the init segment
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

/// Result of decoding one base64 playbackinfo manifest. Fields stay at their
/// defaults when the manifest is undecodable.
struct Manifest {
    std::optional<std::string> streamUrl;
    bool drmProtected = false;

    /// DASH SegmentTemplate media URL template (contains $Number$), with the
    /// total segment count including the init segment at $Number$=0.
    std::optional<std::string> dashMediaTemplate;
    std::int64_t dashSegmentCount = 0;

    /// Exact length of the timeline, in `dashTimescale` units (sum of d*(r+1)
    /// over every <S>). Tidal's timescale is the sample rate, so this is the
    /// track's sample count. 0 when the manifest does not say.
    std::int64_t dashTotalDuration = 0;
    std::int64_t dashTimescale = 0;

    /// Canonical codec (FLAC/MP4A/EAC3/AC4/ALAC/MQA); missing when absent or
    /// unrecognized.
    std::optional<std::string> codec;

    /// Decoded MPD XML, only for DASH manifests (for diagnostics).
    std::optional<std::string> rawDashManifest;
};

/// Decode and parse a manifest. `base64Manifest` is the "manifest" field of the
/// playbackinfo response, `mimeType` its "manifestMimeType". Throws
/// std::invalid_argument when a JSON manifest is no object or its encryption
/// fields are no text.
Manifest parseManifest(std::string_view base64Manifest, const std::optional<std::string> &mimeType);

JL_COMPONENT_END
