//
//  TrackTags.cpp
//

#include "tidal/TrackTags.h"

#include "tidal/ReleaseDate.h"
#include <cmath>

JL_COMPONENT_BEGIN(tidal)

std::vector<Tag> trackTags(const Track &track, const OptionalText &albumArtist) {
    std::vector<Tag> out;
    const auto add = [&out](const char *name, std::string value) { out.push_back({name, {std::move(value)}}); };
    const auto addIf = [&add](const char *name, const OptionalText &value) {
        if (value) add(name, *value);
    };
    const auto addCount = [&add](const char *name, std::int64_t count) {
        if (count > 0) add(name, std::to_string(count));
    };

    add("TITLE", track.displayTitle());
    // Every credited artist: a collaboration otherwise loses its featured names.
    if (!track.allArtists.empty()) out.push_back({"ARTIST", track.allArtists});
    else addIf("ARTIST", track.artist);
    addIf("ALBUM", track.album);
    const OptionalText &artist = track.albumArtist.value_or("").empty() ? albumArtist : track.albumArtist;
    if (!artist.value_or("").empty()) add("ALBUM ARTIST", *artist);
    addCount("TRACKNUMBER", track.trackNumber);
    addCount("DISCNUMBER", track.discNumber);
    addCount("TOTALTRACKS", track.totalTracks);
    addIf("ISRC", track.isrc);
    if (track.bpm > 0) add("BPM", std::to_string(std::llround(track.bpm)));
    if (track.releaseDate) add("DATE", dateText(*track.releaseDate));
    addIf("COPYRIGHT", track.copyright);
    if (track.isExplicit) add("EXPLICIT", "1");
    return out;
}

std::vector<Tag> placeholderTags(const std::string &trackId) {
    return {{"TITLE", {trackId.empty() ? "Unknown Tidal Track" : "Tidal Track " + trackId}}, {"ARTIST", {"Tidal"}}};
}

std::optional<double> trackLength(const Track &track, double known) {
    if (track.duration <= 0 || known > 0) return std::nullopt;
    return static_cast<double>(track.duration);
}

static void setGain(double gain, double peak, std::optional<float> &gainTag, std::optional<float> &peakTag) {
    gainTag = static_cast<float>(gain);
    if (peak > 0) peakTag = static_cast<float>(peak);
}

GainTags catalogueGain(const Track &track) {
    GainTags out;
    if (track.hasReplayGain) setGain(track.replayGain, track.peakAmplitude, out.trackGain, out.trackPeak);
    return out;
}

GainTags streamGain(const PlaybackInfo &info) {
    GainTags out;
    if (info.hasReplayGain) setGain(info.trackReplayGain, info.trackPeakAmplitude, out.trackGain, out.trackPeak);
    if (info.hasAlbumReplayGain) setGain(info.albumReplayGain, info.albumPeakAmplitude, out.albumGain, out.albumPeak);
    return out;
}

JL_COMPONENT_END
