//
//  PlayerDatabases.cpp
//  foo_plorg
//

#include "plorg/PlayerDatabases.h"

#include "common/Text.h"
#include "common/Url.h"

#include <memory>
#include <optional>
#include <string_view>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

constexpr std::string_view kFileUrl = "file://";

// SQLite's text ends at a zero byte for the players too.
std::optional<std::string> decoded(const std::string &column) {
    return text::decodeLikeNSString(std::string_view(column.c_str()));
}

bool isRow(const Result<bool> &step) {
    return step && step.value();
}

std::optional<std::string> strawberryTrack(const std::string &column, path::Style style) {
    const auto address = decoded(column);
    if (!address) return std::nullopt;
    if (style == path::Style::Windows) {
        if (address->starts_with(kFileUrl)) {
            // As on the Mac: a raw "#" or "?" is part of the name, and a broken escape makes it no address.
            if (!url::decode(*address)) return std::nullopt;
            return url::pathOfFileUrl(text::replaceAll(text::replaceAll(*address, "#", "%23"), "?", "%3F"), style);
        }
        return path::isAbsolute(*address, style) ? address : std::nullopt;
    }
    if (address->starts_with(kFileUrl)) return url::decode(std::string_view(*address).substr(kFileUrl.size()));
    return address->starts_with('/') ? address : std::nullopt;
}

} // namespace

Result<StrawberryPlaylists> strawberryPlaylists(Database &db, const std::set<std::string> &known, path::Style style, Log &log) {
    const auto all = db.prepare("SELECT rowid, name, ui_path FROM playlists WHERE name != '' ORDER BY ui_order");
    if (!all) return all.error();
    StrawberryPlaylists out;
    Database::Statement &row = *all.value();
    while (isRow(row.step())) {
        const int64_t id = row.integer(0);
        const auto name = decoded(row.text(1));
        if (!name || name->empty()) {
            log.line("Strawberry import: skipping playlist rowid " + std::to_string(id) + " (name failed to decode as UTF-8)");
            continue;
        }
        if (known.contains(*name)) {
            out.known++;
            continue;
        }
        FoundPlaylist playlist{*name, decoded(row.text(2)).value_or(""), {}};
        const auto tracks = db.prepare("SELECT s.url FROM playlist_items pi "
                                       "JOIN songs s ON s.rowid = pi.collection_id "
                                       "WHERE pi.playlist = ? ORDER BY pi.rowid");
        if (tracks) {
            Database::Statement &track = *tracks.value();
            track.bind(1, id);
            while (isRow(track.step())) {
                auto path = strawberryTrack(track.text(0), style);
                if (path && !path->empty()) playlist.tracks.push_back(*std::move(path));
            }
        } else {
            log.line("Strawberry import: failed to read tracks for playlist \"" + *name + "\": " + tracks.error().message);
        }
        out.playlists.push_back(std::move(playlist));
    }
    return out;
}

Status eachVoxPlaylist(Database &db, Log &log, const std::function<void(int64_t id, const std::string &name)> &each) {
    const auto all = db.prepare("SELECT Z_PK, ZNAME FROM ZVXLOCALOBJECT WHERE Z_ENT = 8 AND ZNAME != 'Playlist'");
    if (!all) return all.error();
    Database::Statement &row = *all.value();
    while (isRow(row.step())) {
        const int64_t id = row.integer(0);
        const auto name = decoded(row.text(1));
        if (name && !name->empty()) each(id, *name);
        else log.line("Vox import: skipping playlist " + std::to_string(id) + " (name failed to decode as UTF-8)");
    }
    return std::monostate{};
}

std::vector<std::string> voxTracks(Database &db, int64_t id) {
    std::vector<std::string> out;
    const auto tracks = db.prepare("SELECT T.ZURL FROM ZVXLOCALOBJECT T JOIN Z_7TRACKS R ON T.Z_PK = R.Z_10TRACKS WHERE R.Z_7PLAYLISTS = ?");
    if (!tracks) return out;
    Database::Statement &track = *tracks.value();
    track.bind(1, id);
    while (isRow(track.step())) {
        const auto address = decoded(track.text(0));
        if (!address || !address->starts_with(kFileUrl)) continue;
        if (auto path = url::pathOfFileUrl(*address, path::Style::Posix)) out.push_back(*std::move(path));
    }
    return out;
}

JL_COMPONENT_END
