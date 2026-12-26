//
//  AnswerParser.h
//
//  Models from the answers of the Tidal API. All readers take a missing or
//  malformed answer (nullptr, another type); lists are then empty.
//

#pragma once

#include "tidal/Models.h"
#include "tidal/Session.h"

JL_COMPONENT_BEGIN(tidal)

/// One page of a v2 `my-collection/playlists/folders` listing.
struct FolderListing {
    /// Folders on this page, in response order. Subfolders and playlists of
    /// these folders are not part of the page; each folder is listed separately.
    std::vector<PlaylistFolder> folders;
    std::vector<std::string> playlistUuids;  // in response order

    /// Cursor for the next page; missing when this is the last page.
    OptionalText cursor;

    /// FOLDER items without a derivable id and PLAYLIST items without a
    /// derivable UUID. Such an item cannot be placed, so the caller must treat
    /// the listing as incomplete.
    std::int64_t malformedItemCount = 0;
};

/// One page of a paged listing.
template <class Model> struct ListingPage {
    ListOf<Model> entries;       // those that could be read
    std::int64_t itemCount = 0;  // entries the response had, read or not. Paging goes by this count
    std::int64_t total = -1;     // the response's totalNumberOfItems; -1 when absent
};

/// `data[].id` of a JSON:API collection document (openapi.tidal.com).
/// Non-string ids and malformed entries are skipped.
std::vector<std::string> readDataIds(const Json *data);

// OAuth token responses. A token or lifetime of a type it can't have throws
// std::invalid_argument, except in a refresh response.

/// A token response (device-code poll or PKCE code exchange). The session
/// carries `kind`, the client that was granted the tokens. Missing without an
/// access_token or refresh_token.
std::optional<Session> readTokenAnswer(const Json &json, ClientKind kind, WallTime now);

/// A refresh response, handling refresh-token rotation: Tidal issues a new
/// refresh token with each refresh, revoking the old one; when the response
/// carries none, the current session's token is kept. `kind` is the client that
/// actually answered the refresh (the invalid_client fallback may have used the
/// other one). Missing without an access_token.
std::optional<Session> readRefreshAnswer(const Json &json, const Session &current, ClientKind kind, WallTime now);

/// `GET /v1/sessions`: `session` with userId and countryCode where it has none.
/// Missing when the response adds nothing.
std::optional<Session> readSessionsAnswer(const Json *json, const Session &session);

// Plain item lists (search results, album/artist/playlist tracks)
ListOf<Track> readTracks(const Json *items);
ListOf<Album> readAlbums(const Json *items);
ListOf<Artist> readArtists(const Json *items);
ListOf<Playlist> readPlaylists(const Json *items);

/// Favorites and playlist-tracks responses wrap each entry in an "item" key;
/// entries without the wrapper are read directly.
ListOf<Track> readWrappedTracks(const Json *items);
ListOf<Album> readWrappedAlbums(const Json *items);

/// ISRC lookup goes through the search API, which returns fuzzy matches; only
/// tracks whose ISRC equals the requested one exactly.
ListOf<Track> readTracksWithIsrc(const Json *items, std::string_view isrc);

/// Listing pages, entries wrapped in "item" or not. A video is no track and is
/// left out of a track page. With `strict` the result is missing when `items`
/// is, or when any other entry can't be read: sync removes what a listing
/// doesn't have, so a gap must not pass for a removal. A withdrawn track still
/// has its id and reads as a track.
std::optional<ListingPage<Track>> readTrackPage(const Json *json, bool strict);
std::optional<ListingPage<Album>> readAlbumPage(const Json *json, bool strict);
std::optional<ListingPage<Playlist>> readPlaylistPage(const Json *json, bool strict);

/// Folders of v2 listing items: entries with itemType FOLDER that carry an id.
std::vector<PlaylistFolder> readFolders(const Json *items);

/// UUIDs of v2 listing items with itemType PLAYLIST, from `data.uuid`, else the
/// suffix of `trn` "trn:playlist:<uuid>".
std::vector<std::string> readPlaylistUuids(const Json *items);

/// A whole v2 folders listing page. Missing when the response is no object with
/// an `items` array: an error payload must never read as an empty folder.
std::optional<FolderListing> readFolderListing(const Json *json);

JL_COMPONENT_END
