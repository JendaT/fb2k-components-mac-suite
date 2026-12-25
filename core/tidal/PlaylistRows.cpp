//
//  PlaylistRows.cpp
//

#include "tidal/PlaylistRows.h"

#include "common/Text.h"
#include "tidal/DownloadLink.h"
#include "tidal/TextRules.h"
#include "tidal/TidalLog.h"
#include "tidal/URLUtils.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

std::optional<std::string> trackIdOf(const PlaylistRow &row) {
    return trackIdFor(row.path, isTidalUrl(row.path) ? std::string() : row.trackIdTag);
}

std::optional<std::string> fileIsrc(const PlaylistRow &row) {
    if (isTidalUrl(row.path) || row.isrcTag.empty()) return std::nullopt;
    return comparableIsrc(row.isrcTag);
}

void readTracks(LocalPlaylist &playlist, const std::vector<PlaylistRow> &rows) {
    playlist.trackIds.emplace();
    playlist.otherRowCount = 0;
    playlist.otherRowIsrcs.clear();
    for (const PlaylistRow &row : rows) {
        if (auto trackId = trackIdOf(row)) {
            playlist.trackIds->insert(*std::move(trackId));
            continue;
        }
        ++playlist.otherRowCount;
        if (auto isrc = fileIsrc(row)) playlist.otherRowIsrcs.push_back(*std::move(isrc));
    }
}

std::optional<std::vector<std::optional<std::size_t>>> rowsToKeep(const std::vector<PlaylistRow> &rows,
                                                                  const std::vector<std::string> &arrived,
                                                                  const std::vector<std::string> &requested,
                                                                  const TextMap &idsByIsrc) {
    TextSet current;
    std::vector<std::string> fileIds;
    std::vector<std::size_t> fileRows;
    for (std::size_t i = 0; i < rows.size(); ++i) {
        auto trackId = trackIdOf(rows[i]);
        if (!trackId) {
            const auto isrc = fileIsrc(rows[i]);
            const std::string *const known = isrc ? lookUp(idsByIsrc, *isrc) : nullptr;
            if (!known) continue;
            trackId = *known;
        }
        if (!isTidalUrl(rows[i].path)) {
            fileIds.push_back(*trackId);
            fileRows.push_back(i);
        }
        current.insert(*std::move(trackId));
    }

    std::vector<std::string> arrivedIds, requestedIds;
    for (const std::string &path : arrived) arrivedIds.push_back(trackIdFor(path, {}).value_or(""));
    for (const std::string &path : requested) {
        if (auto trackId = trackIdFor(path, {})) requestedIds.push_back(*std::move(trackId));
    }
    if (!mayReplaceTracks(current, arrivedIds, requestedIds)) return std::nullopt;

    std::vector<std::optional<std::size_t>> kept = substitutions(arrivedIds, fileIds);
    kept.resize(arrived.size());
    for (auto &row : kept) {
        if (row) row = fileRows[*row];
    }
    return kept;
}

std::vector<std::string> PushedRows::found() const {
    std::vector<std::string> found;
    std::ranges::copy_if(trackIds, std::back_inserter(found), [](const std::string &id) { return !id.empty(); });
    return found;
}

PushedRows readForPush(const std::vector<PlaylistRow> &rows) {
    PushedRows out;
    std::map<std::string, std::size_t, std::less<>> known;
    for (const PlaylistRow &row : rows) {
        std::string &trackId = out.trackIds.emplace_back();
        if (const auto parsed = parseUrl(row.path); parsed && parsed->type == ContentType::Track) {
            trackId = parsed->id;
            continue;
        }
        if (!row.hasInfo) continue;
        // A file the component downloaded names its TIDAL track. Its ISRC could
        // resolve to another release of the song.
        if (const auto tagged = trackIdFor({}, row.trackIdTag)) {
            trackId = *tagged;
            continue;
        }
        const std::string isrc(text::isValidUtf8(row.isrcTag) ? withoutByteOrderMark(row.isrcTag) : std::string_view());
        if (isrc.empty()) {
            logDebug("PlaylistSync: no ISRC for local track " + row.path + ", skipping");
            continue;
        }
        const auto [lookup, isNew] = known.try_emplace(isrc, out.lookups.size());
        if (isNew) out.lookups.push_back({isrc, {}});
        out.lookups[lookup->second].second.push_back(out.trackIds.size() - 1);
        logDebug("PlaylistSync: found ISRC " + isrc + " for local track " + row.path);
    }
    return out;
}

JL_COMPONENT_END
