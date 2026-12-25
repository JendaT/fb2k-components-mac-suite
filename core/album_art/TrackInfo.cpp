#include "album_art/TrackInfo.h"
#include "album_art/HostText.h"
#include "common/Text.h"

JL_COMPONENT_BEGIN(album_art)

std::optional<std::string> localFile(std::string_view location, path::Style style) {
    std::string_view file = location;
    if (const auto separator = text::find(location, "://", 0)) {
        if (!text::equalsAsciiCase(location.substr(0, separator->at), "file")) return std::nullopt;
        file = location.substr(separator->at + separator->length);
    }
    if (!path::isAbsolute(file, style)) return std::nullopt;
    return std::string(file);
}

TrackInfo completed(TrackInfo info, std::string_view location, path::Style style, const std::optional<std::string>& nativePath) {
    if (info.albumArtist.empty()) info.albumArtist = info.artist;
    info.location = location;
    const bool found = nativePath && path::isAbsolute(*nativePath, style) && text::isValidUtf8(*nativePath);   // else maybe the location again
    info.file = found ? nativePath : localFile(location, style);
    info.folder = info.file ? std::optional(path::parent(*info.file, style)) : std::nullopt;
    return info;
}

TrackInfo readTrackInfo(const std::function<const char*(const char* field)>& firstValue, const char* location, path::Style style,
                        const std::optional<std::string>& nativePath) {
    const auto read = [&](std::initializer_list<const char*> names) -> std::optional<std::string> {
        for (const char* name : names) {
            const char* value = firstValue(name);
            if (value && *value) return hostText(value);
        }
        return std::nullopt;
    };
    TrackInfo info;
    info.artist = read({"ARTIST"}).value_or("");
    info.albumArtist = read({"ALBUM ARTIST", "ALBUMARTIST"}).value_or("");
    info.album = read({"ALBUM"}).value_or("");
    info.title = read({"TITLE"}).value_or("");
    info.releaseId = read({"MUSICBRAINZ_RELEASEID", "MUSICBRAINZ RELEASE ID", "MUSICBRAINZ_ALBUMID", "MUSICBRAINZ ALBUM ID"});
    info.releaseGroupId = read({"MUSICBRAINZ_RELEASEGROUPID", "MUSICBRAINZ RELEASE GROUP ID", "MUSICBRAINZ_ALBUMGROUPID"});
    info.discogsReleaseId = read({"DISCOGS_RELEASE_ID", "DISCOGS RELEASE ID", "DISCOGSID"});
    info = completed(std::move(info), location ? hostText(location).value_or("") : std::string(), style, nativePath);
    info.location = location ? location : "";
    return info;
}

JL_COMPONENT_END
