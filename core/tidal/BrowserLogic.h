//
//  BrowserLogic.h
//  foo_jl_tidal_mac
//
//  Pure decision logic for the browser panel: which result list is active
//  for a given (browseMode, searchType, librarySection), pagination gating
//  and offset/hasMore math, back-button routing, mode-change no-op
//  rules, and recognising a TIDAL link pasted into the search field.
//  Foundation-only (plus the Foundation-only URL parser) — no AppKit, no
//  SDK — unit-tested standalone (Tests/BrowserLogicTests.mm).
//
//  JLTidalBrowserController owns the state and forwards decisions here.
//

#pragma once

#import <Foundation/Foundation.h>
#import "BrowserState.h"

NS_ASSUME_NONNULL_BEGIN

/// What a TIDAL link typed or pasted into the search field points to.
typedef NS_ENUM(NSInteger, JLTidalPastedLinkKind) {
    JLTidalPastedLinkKindTrack,        // trackID set; albumID set when the link names it
    JLTidalPastedLinkKindAlbum,        // albumID set
    JLTidalPastedLinkKindUnsupported,  // a TIDAL link the browser cannot open (playlist, artist, ...)
};

@interface JLTidalPastedLink : NSObject
@property (nonatomic, readonly) JLTidalPastedLinkKind kind;
@property (nonatomic, copy, readonly, nullable) NSString *trackID;
@property (nonatomic, copy, readonly, nullable) NSString *albumID;
@end

@interface JLTidalBrowserLogic : NSObject

#pragma mark - Pasted links

/// The TIDAL link a search query is, or nil for ordinary search text.
/// The query is trimmed of whitespace and newlines first. Track and album
/// links (tidal://, tidal.com, listen.tidal.com, with or without "browse/"
/// and share suffixes such as "?u") give their numeric IDs;
/// ".../album/<A>/track/<T>" is a track link with both IDs. Playlist,
/// artist and any other TIDAL link (mix, video, malformed ID) are
/// Unsupported, so the caller does not search for the URL's text.
+ (nullable JLTidalPastedLink *)pastedLinkForQuery:(nullable NSString *)query;

#pragma mark - Active-list selection

+ (BOOL)isShowingTracksInBrowseMode:(JLTidalBrowseMode)browseMode
                         searchType:(JLTidalSearchType)searchType
                     librarySection:(JLTidalLibrarySection)librarySection;

+ (BOOL)isShowingAlbumsInBrowseMode:(JLTidalBrowseMode)browseMode
                         searchType:(JLTidalSearchType)searchType
                     librarySection:(JLTidalLibrarySection)librarySection;

+ (BOOL)isShowingArtistsInBrowseMode:(JLTidalBrowseMode)browseMode
                          searchType:(JLTidalSearchType)searchType;

+ (BOOL)isShowingPlaylistsInBrowseMode:(JLTidalBrowseMode)browseMode
                        librarySection:(JLTidalLibrarySection)librarySection;

+ (BOOL)isDrillDownMode:(JLTidalBrowseMode)browseMode;

/// The mode a drill-down collapses back to.
+ (JLTidalBrowseMode)rootModeForPanelMode:(JLTidalPanelMode)panelMode;

#pragma mark - Pagination

/// Scroll-driven load-more gate: only when more pages exist, nothing is in
/// flight, and the view is within 100pt of the bottom.
+ (BOOL)shouldTriggerLoadMoreWithHasMore:(BOOL)hasMoreResults
                           isLoadingMore:(BOOL)isLoadingMore
                             isSearching:(BOOL)isSearching
                            scrollOffset:(CGFloat)scrollOffset
                           visibleHeight:(CGFloat)visibleHeight
                           contentHeight:(CGFloat)contentHeight;

/// Search pagination is absolute: next offset = request offset + returned count.
+ (NSInteger)offsetAfterSearchPageAtOffset:(NSInteger)requestOffset
                             returnedCount:(NSInteger)returnedCount;

/// A full page implies more may exist; a short page ends pagination.
+ (BOOL)hasMorePagesAfterReturnedCount:(NSInteger)returnedCount
                              pageSize:(NSInteger)pageSize;

#pragma mark - Navigation

/// Back button: ArtistTopTracks with a live artist returns to that artist's
/// albums; every other drill-down collapses straight to the root mode.
/// Back steps one level: a drill-down entered from an artist returns to that
/// artist's album list, not all the way out to the search results. Only when
/// there is no artist context does back collapse to the root.
+ (BOOL)backReturnsToArtistAlbumsFromMode:(JLTidalBrowseMode)browseMode
                                hasArtist:(BOOL)hasArtist;

#pragma mark - Quality badge

/// Which quality label the browser should show for a track/album.
///
/// `audioQuality` reports the release's nominal quality, so a compilation whose
/// streamable master is lossy is still advertised as LOSSLESS — the list then
/// promises lossless that playback cannot deliver. `mediaTags` (Tidal's
/// mediaMetadata.tags) lists the formats that actually exist, so when it is
/// present and names no lossless format, the label is capped at "HIGH".
/// A nil `mediaTags` (field absent from the response) leaves audioQuality alone.
///
/// Returns the raw quality token ("HI_RES_LOSSLESS", "LOSSLESS", "HIGH", ...)
/// for the caller to style.
+ (nullable NSString *)displayQualityForAudioQuality:(nullable NSString *)audioQuality
                                           mediaTags:(nullable NSArray<NSString *> *)mediaTags;

#pragma mark - Mode-change no-op rules

/// Same type while already showing search results changes nothing.
+ (BOOL)searchTypeChangeIsNoOpFromType:(JLTidalSearchType)currentType
                                toType:(JLTidalSearchType)newType
                            browseMode:(JLTidalBrowseMode)browseMode;

/// Same section while already showing the library list changes nothing.
+ (BOOL)librarySectionChangeIsNoOpFromSection:(JLTidalLibrarySection)currentSection
                                    toSection:(JLTidalLibrarySection)newSection
                                   browseMode:(JLTidalBrowseMode)browseMode;

@end

NS_ASSUME_NONNULL_END
