//
//  Models.cpp
//

#include "tidal/Models.h"

#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"
#include "tidal/JsonValues.h"
#include "tidal/ManifestParser.h"
#include "tidal/ReleaseDate.h"
#include "tidal/TextRules.h"
#include "tidal/TidalLog.h"

JL_COMPONENT_BEGIN(tidal)

std::string Track::displayTitle() const {
    if (!version || version->empty() || text::find(title, *version, text::FoldCase)) return title;
    return title + " (" + *version + ")";
}

static OptionalText idOrNone(const Json *value) {
    std::string id = idOf(value);
    return id.empty() ? std::nullopt : std::optional(std::move(id));
}

// Tempo, key: "UNKNOWN" means the catalogue has none.
static OptionalText knownText(const Json *value) {
    auto s = nonEmptyTextOf(value);
    return s && *s == "UNKNOWN" ? std::nullopt : s;
}

static bool flagOr(const Json *value, bool fallback) {
    return isNumber(value) ? flagOf(value) : fallback;
}

// A gain and its peak, when the response carries the gain.
static bool readGain(const Json *gain, const Json *peak, double &gainOut, double &peakOut) {
    if (!isNumber(gain)) return false;
    gainOut = *gain->numberAsDouble();
    peakOut = isNumber(peak) ? *peak->numberAsDouble() : 1.0;
    return true;
}

// {"name": ...}, or the name itself.
static OptionalText artistName(const Json *artist) {
    return artist && artist->asObject() ? textOf(artist->find("name")) : textOf(artist);
}

static const Json *firstOf(const Json *array) {
    const Json::Array *items = array ? array->asArray() : nullptr;
    return items && !items->empty() ? &items->front() : nullptr;
}

std::optional<Track> readTrack(const Json &json) {
    Track t;
    t.id = idOf(json.find("id"));
    if (t.id.empty()) return std::nullopt;
    t.title = textOf(json.find("title")).value_or("Unknown Title");
    t.duration = countOf(json.find("duration"));
    t.trackNumber = countOf(json.find("trackNumber"));
    t.discNumber = countOf(json.find("volumeNumber"));
    t.isExplicit = flagOf(json.find("explicit"));

    // Absent means "no reason to think otherwise": only an explicit false marks
    // a track unplayable.
    t.allowStreaming = flagOr(json.find("allowStreaming"), true);
    t.streamReady = flagOr(json.find("streamReady"), true);
    t.version = nonEmptyTextOf(json.find("version"));
    t.hasReplayGain = readGain(json.find("replayGain"), json.find("peak"), t.replayGain, t.peakAmplitude);
    t.audioQuality = textOf(json.find("audioQuality"));

    const Json *tags = member(json.find("mediaMetadata"), "tags");
    if (const Json::Array *list = tags ? tags->asArray() : nullptr) {
        t.mediaTags.emplace();
        for (const Json &tag : *list) {
            if (auto s = textOf(&tag)) t.mediaTags->push_back(*std::move(s));
        }
    }
    if (isDebugLoggingCached()) {
        logDebug("Track " + t.id + " quality fields: audioQuality=" + t.audioQuality.value_or("(nil)") +
                 " mediaTags=" + (t.mediaTags ? text::join(*t.mediaTags, ",") : "(absent)"));
    }

    const Json *artist = json.find("artist");
    t.artist = artistName(artist);
    t.artistId = idOrNone(member(artist, "id"));

    // Every credited name, in response order. A collaboration otherwise loses
    // its featured artists entirely.
    const Json *artists = json.find("artists");
    if (const Json::Array *list = artists ? artists->asArray() : nullptr) {
        for (const Json &entry : *list) {
            if (auto name = nonEmptyTextOf(entry.find("name"))) t.allArtists.push_back(*std::move(name));
        }
        if (!t.artistId) t.artistId = idOrNone(member(firstOf(artists), "id"));
    }
    if (!t.artist || t.artist->empty()) {
        t.artist = t.allArtists.empty() ? std::nullopt : std::optional(t.allArtists.front());
    }

    if (const Json *album = json.find("album"); album && album->asObject()) {
        t.album = textOf(album->find("title"));
        t.albumId = idOrNone(album->find("id"));
        t.coverId = nonEmptyTextOf(album->find("cover"));
        if (t.coverId) {
            t.albumArtUrl = url::cleanLikeNSURL("https://resources.tidal.com/images/" +
                                                replaceText(*t.coverId, "-", "/") + "/640x640.jpg");
        }
        t.albumArtist = textOf(member(album->find("artist"), "name"));
        t.totalTracks = countOf(album->find("numberOfTracks"));
        if (const auto date = textOf(album->find("releaseDate"))) t.releaseDate = albumReleaseDate(*date);
    }

    // The track's own date if the album didn't provide one
    if (!t.releaseDate) {
        const Json *date = json.find("releaseDate");
        if (!date) date = json.find("streamStartDate");
        if (const auto s = textOf(date)) t.releaseDate = trackReleaseDate(*s);
    }

    t.isrc = nonEmptyTextOf(json.find("isrc"));
    if (const Json *bpm = json.find("bpm"); isNumber(bpm) && *bpm->numberAsDouble() > 0) t.bpm = *bpm->numberAsDouble();
    t.key = knownText(json.find("key"));
    t.keyScale = knownText(json.find("keyScale"));
    t.copyright = nonEmptyTextOf(json.find("copyright"));
    return t;
}

std::optional<Album> readAlbum(const Json &json) {
    Album a;
    a.id = idOf(json.find("id"));
    if (a.id.empty()) return std::nullopt;
    a.title = textOf(json.find("title")).value_or("Unknown Album");
    a.numberOfTracks = countOf(json.find("numberOfTracks"));
    a.duration = countOf(json.find("duration"));
    a.audioQuality = textOf(json.find("audioQuality"));
    a.artist = artistName(json.find("artist"));
    if (!a.artist || a.artist->empty()) {
        if (auto name = textOf(member(firstOf(json.find("artists")), "name"))) a.artist = std::move(name);
    }
    a.coverId = nonEmptyTextOf(json.find("cover"));
    if (const auto date = textOf(json.find("releaseDate"))) a.releaseDate = albumReleaseDate(*date);
    return a;
}

std::optional<Artist> readArtist(const Json &json) {
    Artist a;
    a.id = idOf(json.find("id"));
    if (a.id.empty()) return std::nullopt;
    a.name = textOf(json.find("name")).value_or("Unknown Artist");
    a.pictureId = nonEmptyTextOf(json.find("picture"));
    return a;
}

std::optional<Playlist> readPlaylist(const Json &json) {
    Playlist p;
    const auto uuid = textOf(json.find("uuid"));
    p.uuid = uuid ? *uuid : idOf(json.find("id"));
    if (p.uuid.empty()) return std::nullopt;
    p.title = textOf(json.find("title")).value_or("Untitled Playlist");
    p.description = textOf(json.find("description"));
    p.numberOfTracks = countOf(json.find("numberOfTracks"));
    p.duration = countOf(json.find("duration"));
    p.coverId = nonEmptyTextOf(json.find("squareImage"));
    if (!p.coverId) p.coverId = nonEmptyTextOf(json.find("image"));
    if (const auto date = textOf(json.find("lastUpdated"))) p.lastUpdated = updatedDate(*date);
    return p;
}

std::optional<PlaylistFolder> readPlaylistFolder(const Json &json) {
    // Live shape (docs/research/2026-11-14-v2-folders-redirect.md): the item
    // carries itemType, trn, name, parent and data{id, name, ...}. There is
    // no "type" key and no nested "items" -- each level is its own listing.
    const Json *data = json.find("data");
    PlaylistFolder folder;
    folder.id = idOf(member(data, "id"));
    if (folder.id.empty()) {
        // "trn:folder:<id>"
        const auto trn = textOf(json.find("trn"));
        const std::size_t colon = trn ? trn->rfind(':') : std::string::npos;
        if (colon != std::string::npos) folder.id = trn->substr(colon + 1);
    }
    if (folder.id.empty()) return std::nullopt;
    auto name = nonEmptyTextOf(member(data, "name"));
    if (!name) name = nonEmptyTextOf(json.find("name"));
    folder.name = name.value_or("Untitled Folder");
    return folder;
}

PlaybackInfo readPlaybackInfo(const Json &json, std::string trackId, Quality requestedQuality) {
    PlaybackInfo info;
    info.trackId = std::move(trackId);
    const auto audioQuality = requiredTextOf(json.find("audioQuality"));
    info.quality = qualityFromName(audioQuality.value_or("")).value_or(requestedQuality);
    info.bitDepth = countOf(json.find("bitDepth"));
    info.sampleRate = countOf(json.find("sampleRate"));
    info.codec = textOf(json.find("codec"));

    // ReplayGain travels with the stream response; passed on, it keeps TIDAL
    // tracks at the same level as local files in a mixed playlist.
    info.hasReplayGain = readGain(json.find("trackReplayGain"), json.find("trackPeakAmplitude"),
                                  info.trackReplayGain, info.trackPeakAmplitude);
    info.hasAlbumReplayGain = readGain(json.find("albumReplayGain"), json.find("albumPeakAmplitude"),
                                       info.albumReplayGain, info.albumPeakAmplitude);

    // A tier-gated or unsubscribed track answers HTTP 200 with a ~30s sample.
    // Nothing downstream can tell that from a full track -- the metadata
    // overlay stamps the catalogue duration over the decoder's real length --
    // so it has to be caught here. Absent is treated as PREVIEW so a response
    // shape change fails closed, not silently short.
    const auto presentation = textOf(json.find("assetPresentation"));
    info.previewOnly = presentation != "FULL";
    info.previewReason = textOf(json.find("previewReason"));
    if (info.previewOnly) {
        logInfo(("Track " + info.trackId + " returned a " + presentation.value_or("(absent)") +
                 " asset (reason: " + info.previewReason.value_or("none given") + ")").c_str());
    }

    info.manifest = requiredTextOf(json.find("manifest"));
    const Json *mimeType = json.find("manifestMimeType");
    info.manifestMimeType = info.manifest ? requiredTextOf(mimeType) : textOf(mimeType);
    logDebug("Playback info: quality=" + audioQuality.value_or("(nil)") + ", codec=" + info.codec.value_or("(nil)") +
             ", manifestType=" + info.manifestMimeType.value_or("(nil)"));

    if (info.manifest) {
        Manifest parsed = parseManifest(*info.manifest, info.manifestMimeType);
        info.rawDashManifest = std::move(parsed.rawDashManifest);
        info.drmProtected = parsed.drmProtected;
        info.streamUrl = std::move(parsed.streamUrl);
        info.dashMediaTemplate = std::move(parsed.dashMediaTemplate);
        info.dashSegmentCount = parsed.dashSegmentCount;
        info.dashTotalDuration = parsed.dashTotalDuration;
        info.dashTimescale = parsed.dashTimescale;
        if (parsed.codec) info.codec = std::move(parsed.codec);
    }
    if (!info.streamUrl) {
        if (const auto address = requiredTextOf(json.find("url"))) {
            info.streamUrl = url::cleanLikeNSURL(*address);
            logDebug("Using direct URL from response (no manifest)");
        }
    }
    return info;
}

std::string PlaybackInfo::qualityDescription() const {
    // One decimal, not integer division: 44100 and 88200 otherwise render as
    // "44kHz" and "88kHz" right next to fb2k's own correct sample rate.
    const auto format = [this](std::int64_t bits) {
        return " (" + std::to_string(bits) + "-bit/" + num::fixed(static_cast<double>(sampleRate) / 1000.0, 1) + "kHz)";
    };
    switch (quality) {
        case Quality::HiResLossless: return "HiFi Plus" + format(bitDepth);
        // Retired tier; only reachable when the server still answers HI_RES.
        // Reported as plain hi-res, not as MQA.
        case Quality::HiRes: return "HiFi" + format(bitDepth);
        case Quality::Lossless:
            return sampleRate > 0 ? "Lossless" + format(bitDepth > 0 ? bitDepth : 16) : "Lossless (16-bit/44.1kHz)";
        case Quality::High: return "High (320kbps)";
        case Quality::Low: return "Normal (96kbps)";
    }
    return {};
}

JL_COMPONENT_END
