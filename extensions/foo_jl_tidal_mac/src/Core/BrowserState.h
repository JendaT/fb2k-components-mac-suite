//
//  BrowserState.h
//  foo_jl_tidal_mac
//
//  The enums of tidal/BrowserState.h for Objective-C
//

#pragma once

#import <Foundation/Foundation.h>
#include "tidal/BrowserState.h"

/// Top-level panel mode
typedef NS_ENUM(NSInteger, JLTidalPanelMode) {
    JLTidalPanelModeSearch = (NSInteger)jl::tidal::PanelMode::Search,
    JLTidalPanelModeLibrary = (NSInteger)jl::tidal::PanelMode::Library,
};

/// Search type for the browser
typedef NS_ENUM(NSInteger, JLTidalSearchType) {
    JLTidalSearchTypeTracks = (NSInteger)jl::tidal::SearchType::Tracks,
    JLTidalSearchTypeAlbums = (NSInteger)jl::tidal::SearchType::Albums,
    JLTidalSearchTypeArtists = (NSInteger)jl::tidal::SearchType::Artists,
};

/// Library section
typedef NS_ENUM(NSInteger, JLTidalLibrarySection) {
    JLTidalLibrarySectionFavTracks = (NSInteger)jl::tidal::LibrarySection::FavTracks,
    JLTidalLibrarySectionFavAlbums = (NSInteger)jl::tidal::LibrarySection::FavAlbums,
    JLTidalLibrarySectionPlaylists = (NSInteger)jl::tidal::LibrarySection::Playlists,
};

/// Browse mode - what the table is currently showing
typedef NS_ENUM(NSInteger, JLTidalBrowseMode) {
    JLTidalBrowseModeSearchResults = (NSInteger)jl::tidal::BrowseMode::SearchResults,    // Top-level search results
    JLTidalBrowseModeAlbumTracks = (NSInteger)jl::tidal::BrowseMode::AlbumTracks,      // Tracks within an album
    JLTidalBrowseModeArtistTopTracks = (NSInteger)jl::tidal::BrowseMode::ArtistTopTracks,  // Top tracks for an artist
    JLTidalBrowseModeArtistAlbums = (NSInteger)jl::tidal::BrowseMode::ArtistAlbums,     // Albums by an artist
    JLTidalBrowseModeLibraryList = (NSInteger)jl::tidal::BrowseMode::LibraryList,      // Library section list (favs, playlists)
    JLTidalBrowseModePlaylistTracks = (NSInteger)jl::tidal::BrowseMode::PlaylistTracks,   // Tracks within a playlist
};

static inline jl::tidal::PanelMode JLTidalCore(JLTidalPanelMode v) { return static_cast<jl::tidal::PanelMode>(v); }
static inline jl::tidal::SearchType JLTidalCore(JLTidalSearchType v) { return static_cast<jl::tidal::SearchType>(v); }
static inline jl::tidal::LibrarySection JLTidalCore(JLTidalLibrarySection v) { return static_cast<jl::tidal::LibrarySection>(v); }
static inline jl::tidal::BrowseMode JLTidalCore(JLTidalBrowseMode v) { return static_cast<jl::tidal::BrowseMode>(v); }
