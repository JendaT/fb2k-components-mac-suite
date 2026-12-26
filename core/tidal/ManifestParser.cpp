//
//  ManifestParser.cpp
//

#include "tidal/ManifestParser.h"

#include "common/Codec.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"
#include "tidal/CharacterSets.h"
#include "tidal/JsonValues.h"
#include "tidal/TextRules.h"
#include "tidal/TidalLog.h"
#include "tidal/URLUtils.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

constexpr auto npos = std::string_view::npos;

static std::size_t skipSpace(std::string_view s, std::size_t at) {
    while (at < s.size()) {
        std::size_t next = at;
        if (!isPatternSpace(readCharacter(s, next))) break;
        at = next;
    }
    return at;
}

// <BaseURL>\s*(https?://[^<]+?)\s*</BaseURL>, its group.
static std::optional<std::string_view> baseUrl(std::string_view xml) {
    constexpr std::string_view open = "<BaseURL>";
    for (std::size_t at = xml.find(open); at != npos; at = xml.find(open, at + 1)) {
        const std::size_t begin = skipSpace(xml, at + open.size());
        std::string_view rest = xml.substr(begin);
        const std::size_t scheme = rest.starts_with("http://") ? 7 : rest.starts_with("https://") ? 8 : 0;
        const std::size_t end = rest.find('<');
        if (scheme == 0 || end == npos || end == scheme || !rest.substr(end).starts_with("</BaseURL>")) continue;
        // The group has at least one character behind the scheme, a space too.
        std::size_t first = scheme;
        readCharacter(rest, first);
        return rest.substr(0, first + trimPatternSpace(rest.substr(first, end - first)).size());
    }
    return std::nullopt;
}

// \bNAME\s*=\s*"([^"]*)", its group: the value of an attribute of a tag.
static std::optional<std::string> attribute(std::string_view tag, std::string_view name) {
    for (std::size_t at = tag.find(name); at != npos; at = tag.find(name, at + 1)) {
        if (!isWordBoundary(tag, at)) continue;
        std::size_t next = skipSpace(tag, at + name.size());
        if (next >= tag.size() || tag[next] != '=') continue;
        next = skipSpace(tag, next + 1);
        if (next >= tag.size() || tag[next] != '"') continue;
        const std::size_t end = tag.find('"', next + 1);
        if (end != npos) return std::string(tag.substr(next + 1, end - next - 1));
    }
    return std::nullopt;
}

// Calls `visit` with each match of <S\b[^/>]*/?> until it returns false.
template <class Visit> static void forEachSegmentRun(std::string_view timeline, Visit visit) {
    std::size_t at = 0;
    while ((at = timeline.find("<S", at)) != npos) {
        std::size_t end = isWordBoundary(timeline, at + 2) ? timeline.find_first_of("/>", at + 2) : npos;
        if (end != npos && timeline[end] == '/') ++end;
        if (end == npos || end >= timeline.size() || timeline[end] != '>') {
            ++at;
            continue;
        }
        if (!visit(timeline.substr(at, end + 1 - at))) return;
        at = end + 1;
    }
}

// The text between `open` and the end tag of the timeline.
static std::optional<std::string_view> timelineAfter(std::string_view xml, std::string_view open) {
    const auto begin = text::find(xml, open, 0);
    if (!begin) return std::nullopt;
    const std::size_t from = begin->at + begin->length;
    const auto end = text::find(xml, "</SegmentTimeline>", 0, from);
    return end ? std::optional(xml.substr(from, end->at - from)) : std::nullopt;
}

// Hard ceiling on the declared segment count. A hostile manifest with e.g.
// <S r="2000000000"/> would otherwise drive ~2 billion URL strings and one
// giant assembly buffer; real tracks are a few hundred segments at most.
constexpr std::int64_t kMaxDashSegmentCount = 10000;

static std::int64_t repeats(std::string_view run) {
    const auto r = attribute(run, "r");
    return r ? num::leadingInt(*r) : 0;
}

// The media segments of the timeline. Counting stops once
// kMaxDashSegmentCount is exceeded.
static std::int64_t countSegments(std::string_view xml) {
    std::int64_t count = 0;
    const auto timeline = timelineAfter(xml, "<SegmentTimeline");
    if (!timeline) return 0;
    forEachSegmentRun(*timeline, [&](std::string_view run) {
        // Per DASH (ISO/IEC 23009-1), an <S> describes r+1 segments: r is the
        // count of ADDITIONAL repeats, not the total. r="-1" means "repeat to
        // the end of the period", which a static Tidal manifest never uses and
        // cannot be resolved without a period duration -- treat it as one.
        const std::int64_t r = std::clamp<std::int64_t>(repeats(run), 0, kMaxDashSegmentCount + 1);
        count += r + 1;
        return count <= kMaxDashSegmentCount;
    });
    return count;
}

// Total timeline length in timescale units: each <S> covers d*(r+1). Returns 0
// when any <S> lacks a usable d, since a partial sum would understate it.
static std::int64_t sumDuration(std::string_view xml) {
    const auto timeline = timelineAfter(xml, "<SegmentTimeline>");
    if (!timeline) return 0;
    std::uint64_t total = 0;  // wraps for lengths no track has
    bool valid = true;
    forEachSegmentRun(*timeline, [&](std::string_view run) {
        const auto length = attribute(run, "d");
        const std::int64_t d = length ? num::leadingInt(*length) : 0;
        const std::int64_t r = repeats(run);
        valid = d > 0 && r >= 0 && r <= kMaxDashSegmentCount;
        if (valid) total += static_cast<std::uint64_t>(d) * static_cast<std::uint64_t>(r + 1);
        return valid;
    });
    return valid ? static_cast<std::int64_t>(total) : 0;
}

// One codec vocabulary for both manifest flavours: without it a BTS response
// would leave the codec unknown, and the library export would write a FLAC
// stream to a .m4a file.
static std::optional<std::string> canonicalCodec(const std::optional<std::string> &token) {
    if (!token) return std::nullopt;
    const std::string s = text::lower(*token);
    const auto has = [&](std::string_view part) { return containsText(s, part); };
    if (has("flac")) return "FLAC";
    if (has("mp4a") || has("aac") || has("m4a")) return "MP4A";
    if (has("ec-3") || has("eac3")) return "EAC3";
    if (has("ac-4") || has("ac4")) return "AC4";
    if (has("alac")) return "ALAC";
    if (has("mqa")) return "MQA";
    return std::nullopt;
}

static void parseJsonManifest(const std::string &data, const std::string &type, Manifest &result) {
    const auto parsed = parseJson(data);
    if (!parsed) {
        logError(("Failed to parse " + type + " manifest as JSON: " + parsed.error().message).c_str());
        return;
    }
    const Json &manifest = parsed.value();
    if (!manifest.asObject()) refuseValue("a manifest that is no object");

    // Check for actual DRM encryption; encryptionType "NONE" means no DRM.
    const auto keyId = requiredTextOf(manifest.find("keyId"));
    if (keyId && !keyId->empty()) {
        result.drmProtected = true;
        logDebug("Manifest has DRM: keyId=" + *keyId);
    } else if (const auto type = requiredTextOf(manifest.find("encryptionType")); type && *type != "NONE") {
        result.drmProtected = true;
        logDebug("Manifest has DRM: encryptionType=" + *type);
    } else {
        logDebug("Manifest: no DRM");
    }

    // The BTS manifest names its own codec; playbackinfopostpaywall does not
    // return a top-level "codec" key, so this is the only source for it.
    const auto codecs = textOf(manifest.find("codecs"));
    const auto mime = textOf(manifest.find("mimeType"));
    result.codec = canonicalCodec(codecs);
    if (!result.codec) result.codec = canonicalCodec(mime);
    if (result.codec) logDebug("BTS manifest codec: " + codecs.value_or(mime.value_or("")) + " -> " + *result.codec);

    const Json *urls = manifest.find("urls");
    const Json::Array *list = urls ? urls->asArray() : nullptr;
    if (list && !list->empty()) {
        if (const auto address = textOf(&list->front())) result.streamUrl = url::cleanLikeNSURL(*address);
    }
    if (!result.streamUrl) logError(("No URLs in " + type + " manifest").c_str());
}

// The tag that begins at `at`, up to and with `close`.
static std::optional<std::string_view> tagAt(std::string_view xml, std::size_t at, std::string_view close) {
    const auto end = text::find(xml, close, 0, at);
    return end ? std::optional(xml.substr(at, end->at + end->length - at)) : std::nullopt;
}

// SegmentTemplate: segmented fMP4 (Tidal LOSSLESS / HiRes path). $Number$
// iterates from 0; media[0] IS the init segment (no separate download).
static void parseSegmentTemplate(std::string_view xml, Manifest &result) {
    const auto begin = text::find(xml, "<SegmentTemplate", 0);
    if (!begin) return;
    auto tag = tagAt(xml, begin->at, "/>");
    if (!tag) tag = tagAt(xml, begin->at, ">");
    if (!tag) return;
    const auto media = attribute(*tag, "media");

    // One init segment (Tidal serves it at $Number$=0) plus every media segment
    // the timeline describes. One too many costs a GET that 404s and with it
    // the whole blob; one too few truncates the tail.
    std::int64_t segments = 1 + countSegments(xml);
    if (segments > kMaxDashSegmentCount) {
        logError(("DASH manifest declares more than " + std::to_string(kMaxDashSegmentCount) +
                  " segments; treating as invalid").c_str());
        segments = 0;
    }

    // Only the init segment means a template with no timeline behind it, which
    // is not playable.
    if (media && containsText(*media, "$Number$") && segments > 1) {
        result.dashMediaTemplate = media;
        result.dashSegmentCount = segments;
        const auto timescale = attribute(*tag, "timescale");
        result.dashTimescale = timescale ? num::leadingInt(*timescale) : 0;
        result.dashTotalDuration = sumDuration(xml);
        logInfo(("DASH SegmentTemplate: " + std::to_string(segments) + " segments (incl. init at $Number$=0)").c_str());
    } else {
        logDebug("DASH SegmentTemplate parse incomplete: media=" + (media ? loggedHost(*media) : "(nil)") +
                 " count=" + std::to_string(segments));
    }
}

static void parseDashManifest(std::string data, Manifest &result) {
    if (!text::isValidUtf8(data)) {
        logDebug("DASH manifest: no DRM");
        return;
    }
    result.rawDashManifest = std::string(withoutByteOrderMark(data));
    const std::string_view xml = *result.rawDashManifest;

    result.drmProtected = containsText(xml, "<ContentProtection");
    logDebug(result.drmProtected ? "DASH manifest has DRM (ContentProtection)" : "DASH manifest: no DRM");

    // A direct playable URL (oldest Tidal format)
    if (const auto address = baseUrl(xml)) {
        result.streamUrl = url::cleanLikeNSURL(*address);
        logDebug("DASH BaseURL on " + loggedHost(*address));  // the address is signed
    }

    if (!result.streamUrl && !result.drmProtected) {
        parseSegmentTemplate(xml, result);
        if (const auto begin = text::find(xml, "<Representation", 0)) {
            if (const auto tag = tagAt(xml, begin->at, ">")) result.codec = canonicalCodec(attribute(*tag, "codecs"));
        }
    }

    if (!result.streamUrl && result.dashSegmentCount == 0) {
        logDebug("DASH manifest: no playable URL or SegmentTemplate, will fall back");
    }
}

Manifest parseManifest(std::string_view base64Manifest, const std::optional<std::string> &mimeType) {
    Manifest result;
    const auto data = decodeBase64(base64Manifest);
    if (!data) {
        logError(("Failed to base64-decode manifest (type=" + mimeType.value_or("(nil)") + ")").c_str());
        return result;
    }
    std::string content(reinterpret_cast<const char *>(data->data()), data->size());

    // BTS (application/vnd.tidal.bts) and plain JSON manifests are JSON with a
    // "urls" array. DASH manifests are XML.
    if (!mimeType || *mimeType == "application/vnd.tidal.bts" || containsText(*mimeType, "json")) {
        parseJsonManifest(content, mimeType.value_or("(null)"), result);
    } else if (containsText(*mimeType, "dash") || containsText(*mimeType, "xml")) {
        parseDashManifest(std::move(content), result);
    } else {
        logError(("Unknown manifest type: " + *mimeType).c_str());
    }
    return result;
}

JL_COMPONENT_END
