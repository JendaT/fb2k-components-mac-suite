//
//  BrowserText.cpp
//

#include "tidal/BrowserText.h"

#include "tidal/BrowserLogic.h"
#include "tidal/ReleaseDate.h"
#include "tidal/TidalSettings.h"
#include <cstdio>

JL_COMPONENT_BEGIN(tidal)

using Field = BrowserField;
using CellFont = BrowserCell::Font;
using Tone = BrowserCell::Tone;

// MARK: Lists

static constexpr BrowserColumn kPicture{Field::Picture, browser::kPictureColumn, "", 40, 40, 40};
static constexpr BrowserColumn kArtist{Field::Artist, "artist", "Artist", 150, 80};
static constexpr BrowserColumn kTitle{Field::Title, "title", "Title", 200, 100};
static constexpr BrowserColumn kTrackQuality{Field::Quality, "trackquality", "Quality", 60, 50, 80};
static constexpr BrowserColumn kDuration{Field::Duration, "duration", "Duration", 50, 50, 60};

static constexpr std::array kTracks{kPicture, kArtist, kTitle, kTrackQuality, kDuration};
static constexpr std::array kAlbumTracks{kPicture, BrowserColumn{Field::TrackNumber, "tracknum", "#", 30, 30, 40}, kArtist, kTitle, kTrackQuality, kDuration};
static constexpr std::array kAlbums{kPicture,
                                    BrowserColumn{Field::Artist, "albumartist", "Artist", 150, 80},
                                    BrowserColumn{Field::Title, "albumtitle", "Album", 200, 100},
                                    BrowserColumn{Field::Year, "albumyear", "Year", 50, 40, 60},
                                    BrowserColumn{Field::TrackCount, "albumtracks", "Tracks", 50, 40, 60},
                                    BrowserColumn{Field::Quality, "albumquality", "Quality", 60, 50, 80}};
static constexpr std::array kArtists{kPicture, BrowserColumn{Field::Title, "artistname", "Artist", 300, 100}};
static constexpr std::array kPlaylists{kPicture, BrowserColumn{Field::Title, "playlisttitle", "Playlist", 250, 100},
                                       BrowserColumn{Field::TrackCount, "playlisttracks", "Tracks", 50, 40, 60}};

std::span<const BrowserColumn> browserColumns(BrowserList list) {
    switch (list) {
        case BrowserList::Tracks: return kTracks;
        case BrowserList::AlbumTracks: return kAlbumTracks;
        case BrowserList::Albums: return kAlbums;
        case BrowserList::Artists: return kArtists;
        case BrowserList::Playlists: return kPlaylists;
    }
    return {};
}

static BrowserCell primary(std::string words) { return {.words = std::move(words), .tone = Tone::Primary}; }
static BrowserCell secondary(std::string words) { return {.words = std::move(words)}; }
static BrowserCell digits(std::string words) { return {.words = std::move(words), .font = CellFont::Digits}; }

static BrowserCell badge(const OptionalText &quality) {
    const std::string token = quality.value_or("");
    if (token == "HI_RES_LOSSLESS" || token == "HI_RES") return {.words = "Hi-Res", .font = CellFont::Small, .tone = Tone::HiRes};
    if (token == "LOSSLESS") return {.words = "Lossless", .font = CellFont::Small, .tone = Tone::Lossless};
    return {.words = token == "HIGH" ? "High" : token, .font = CellFont::Small};
}

/// Minutes and seconds: tracks have no hours of their own here.
static std::string minutes(std::int64_t seconds) {
    char out[48];
    std::snprintf(out, sizeof out, "%lld:%02lld", static_cast<long long>(seconds / 60), static_cast<long long>(seconds % 60));
    return out;
}

BrowserCell browserCell(const Track &track, Field field) {
    switch (field) {
        case Field::TrackNumber: return digits(std::to_string(track.trackNumber));
        case Field::Title: return primary(track.displayTitle());
        case Field::Artist: return secondary(track.artist.value_or(""));
        case Field::Quality: return badge(displayQuality(track.audioQuality, track.mediaTags));
        case Field::Duration: return digits(minutes(track.duration));
        default: return {};
    }
}

BrowserCell browserCell(const Album &album, Field field) {
    switch (field) {
        case Field::Title: return primary(album.title);
        case Field::Artist: return secondary(album.artist.value_or(""));
        case Field::TrackCount: return digits(album.numberOfTracks > 0 ? std::to_string(album.numberOfTracks) : "");
        case Field::Year: {
            const int year = album.releaseDate ? calendarYear(*album.releaseDate) : 0;
            return digits(year > 0 ? std::to_string(year) : "");
        }
        case Field::Quality: return badge(album.audioQuality);
        default: return {};
    }
}

BrowserCell browserCell(const Artist &artist, Field field) { return field == Field::Title ? primary(artist.name) : BrowserCell{}; }

BrowserCell browserCell(const Playlist &playlist, Field field) {
    if (field == Field::TrackCount) return digits(std::to_string(playlist.numberOfTracks));
    return field == Field::Title ? primary(playlist.title) : BrowserCell{};
}

// MARK: Menu

std::vector<MenuItem> browserMenu(std::optional<BrowserList> list, bool canGoToAlbum) {
    const bool isTracks = list == BrowserList::Tracks || list == BrowserList::AlbumTracks;
    const bool isList = list == BrowserList::Albums || list == BrowserList::Playlists;
    const auto item = [](BrowserCommand command, const char *title, bool isEnabled) {
        return MenuItem{.id = static_cast<int>(command), .title = title, .enabled = isEnabled};
    };
    const MenuItem separator{.kind = MenuItem::Kind::Separator};
    const bool canAdd = isTracks || isList;
    // These pin a tier on the entries they add; the others follow the
    // preference when they play.
    const MenuItem withQuality{.kind = MenuItem::Kind::Submenu,
                               .title = "Add to Playlist with Quality",
                               .children = {item(BrowserCommand::AddHiResLossless, "Hi-Res Lossless", canAdd), item(BrowserCommand::AddLossless, "Lossless", canAdd),
                                            item(BrowserCommand::AddHigh, "High (AAC 320)", canAdd), item(BrowserCommand::AddLow, "Low (AAC 96)", canAdd)}};
    return {item(BrowserCommand::Play, "Play", canAdd),
            item(BrowserCommand::Add, "Add to Playlist", canAdd),
            withQuality,
            item(BrowserCommand::Queue, "Queue", canAdd),
            item(BrowserCommand::ImportAsPlaylist, "Import as New Playlist", isList),
            separator,
            item(BrowserCommand::GoToAlbum, "Go to Album", isTracks && canGoToAlbum),
            separator,
            item(BrowserCommand::AddFavorite, "Add to Favorites", isTracks),
            item(BrowserCommand::RemoveFavorite, "Remove from Favorites", isTracks),
            separator,
            item(BrowserCommand::CopyUrl, "Copy URL", isTracks),
            item(BrowserCommand::CopyShareLink, "Copy Share Link", isTracks)};
}

std::optional<Quality> pinnedQuality(BrowserCommand command) {
    switch (command) {
        case BrowserCommand::AddHiResLossless: return Quality::HiResLossless;
        case BrowserCommand::AddLossless: return Quality::Lossless;
        case BrowserCommand::AddHigh: return Quality::High;
        case BrowserCommand::AddLow: return Quality::Low;
        default: return std::nullopt;
    }
}

// MARK: Status line

std::string plural(std::size_t count, std::string_view noun) { return std::to_string(count) + " " + std::string(noun) + (count == 1 ? "" : "s"); }

std::string countText(std::size_t count, std::string_view noun, bool hasMore) { return plural(count, noun) + (hasMore ? " (scroll for more)" : ""); }

std::string signedInText(int display, const Session *session) {
    if (display == SignInDisplayHidden) return "";
    // Accounts made with an email have it as their username, and the answer to
    // a refresh names nobody: so each stands in for the other.
    const std::string name = session ? session->username.value_or("") : "", email = session ? session->email.value_or("") : "";
    const std::string &wanted = display == SignInDisplayEmail ? email : name, &other = display == SignInDisplayEmail ? name : email;
    const std::string &identity = wanted.empty() ? other : wanted;
    return "Signed in as " + (identity.empty() ? "Tidal User" : identity);
}

JL_COMPONENT_END
