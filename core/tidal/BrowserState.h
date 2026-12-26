//
//  BrowserState.h
//
//  Browser panel state enums. The numbers are stored and are the segments of the panel's controls.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

/// Top-level panel mode
enum class PanelMode : int {
    Search = 0,
    Library = 1,
};

/// Search type for the browser
enum class SearchType : int {
    Tracks = 0,
    Albums = 1,
    Artists = 2,
};

/// Library section
enum class LibrarySection : int {
    FavTracks = 0,
    FavAlbums = 1,
    Playlists = 2,
};

/// Browse mode - what the table is currently showing
enum class BrowseMode : int {
    SearchResults,    // Top-level search results
    AlbumTracks,      // Tracks within an album
    ArtistTopTracks,  // Top tracks for an artist
    ArtistAlbums,     // Albums by an artist
    LibraryList,      // Library section list (favs, playlists)
    PlaylistTracks,   // Tracks within a playlist
};

/// Which picture set an id belongs to: TIDAL has other sizes for each
enum class ArtKind : int {
    Album = 0,
    Artist = 1,
    Playlist = 2,
};

JL_COMPONENT_END
