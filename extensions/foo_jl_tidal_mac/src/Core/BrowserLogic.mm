//
//  BrowserLogic.mm
//  foo_jl_tidal_mac
//

#import "BrowserLogic.h"
#import "URLUtils.h"

@interface JLTidalPastedLink ()
- (instancetype)initWithKind:(JLTidalPastedLinkKind)kind
                     trackID:(nullable NSString *)trackID
                     albumID:(nullable NSString *)albumID;
@end

@implementation JLTidalPastedLink

- (instancetype)initWithKind:(JLTidalPastedLinkKind)kind
                     trackID:(NSString *)trackID
                     albumID:(NSString *)albumID {
    self = [super init];
    if (self) {
        _kind = kind;
        _trackID = [trackID copy];
        _albumID = [albumID copy];
    }
    return self;
}

@end

// Only tidal:// and https:// text can be a link. Checking first keeps
// ordinary search text away from the URL parser, which logs (at debug level)
// every string it cannot read.
static BOOL hasLinkScheme(NSString *text) {
    NSRange head = NSMakeRange(0, MIN(text.length, (NSUInteger)8));
    return [text rangeOfString:@"tidal:" options:NSCaseInsensitiveSearch | NSAnchoredSearch range:head].location != NSNotFound ||
           [text rangeOfString:@"https:" options:NSCaseInsensitiveSearch | NSAnchoredSearch range:head].location != NSNotFound;
}

// "https://listen.tidal.com/album/<A>/track/<T>": tidal::parseURL stops at
// the album, so the track segment right after the album ID is read here. It
// goes through the parser as tidal://track/<T>, which applies the same ID
// validation as every other link. nil when there is no valid track segment.
static NSString *trackIDAfterAlbumInLink(NSString *text) {
    NSURL *url = [NSURL URLWithString:text];
    NSArray<NSString *> *parts = [url.path componentsSeparatedByString:@"/"];
    for (NSUInteger i = 0; i + 3 < parts.count; i++) {
        if (![[parts[i] lowercaseString] isEqualToString:@"album"]) continue;
        if (![[parts[i + 2] lowercaseString] isEqualToString:@"track"]) return nil;
        NSString *candidate = [@"tidal://track/" stringByAppendingString:parts[i + 3]];
        auto parsed = tidal::parseURL(std::string(candidate.UTF8String ?: ""));
        if (!parsed.has_value() || parsed->type != tidal::TidalContentType::Track) return nil;
        return [NSString stringWithUTF8String:parsed->id.c_str()];
    }
    return nil;
}

@implementation JLTidalBrowserLogic

#pragma mark - Pasted links

+ (JLTidalPastedLink *)pastedLinkForQuery:(NSString *)query {
    NSString *text = [query stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text.length == 0 || !hasLinkScheme(text)) return nil;

    std::string url(text.UTF8String ?: "");
    auto parsed = tidal::parseURL(url);
    if (parsed.has_value()) {
        NSString *contentID = [NSString stringWithUTF8String:parsed->id.c_str()];
        switch (parsed->type) {
            case tidal::TidalContentType::Track:
                return [[JLTidalPastedLink alloc] initWithKind:JLTidalPastedLinkKindTrack
                                                       trackID:contentID
                                                       albumID:nil];
            case tidal::TidalContentType::Album: {
                NSString *trackID = trackIDAfterAlbumInLink(text);
                return [[JLTidalPastedLink alloc] initWithKind:trackID ? JLTidalPastedLinkKindTrack
                                                                       : JLTidalPastedLinkKindAlbum
                                                       trackID:trackID
                                                       albumID:contentID];
            }
            default:
                break;
        }
        return [[JLTidalPastedLink alloc] initWithKind:JLTidalPastedLinkKindUnsupported
                                               trackID:nil
                                               albumID:nil];
    }

    // A TIDAL address the parser cannot read (a mix, a video, a malformed ID)
    // is still a link: searching for its text finds nothing.
    if (tidal::isTidalURL(url.c_str())) {
        return [[JLTidalPastedLink alloc] initWithKind:JLTidalPastedLinkKindUnsupported
                                               trackID:nil
                                               albumID:nil];
    }
    return nil;
}

#pragma mark - Active-list selection

+ (BOOL)isShowingTracksInBrowseMode:(JLTidalBrowseMode)browseMode
                         searchType:(JLTidalSearchType)searchType
                     librarySection:(JLTidalLibrarySection)librarySection {
    if (browseMode == JLTidalBrowseModeAlbumTracks ||
        browseMode == JLTidalBrowseModeArtistTopTracks ||
        browseMode == JLTidalBrowseModePlaylistTracks) {
        return YES;
    }
    if (browseMode == JLTidalBrowseModeLibraryList &&
        librarySection == JLTidalLibrarySectionFavTracks) {
        return YES;
    }
    return browseMode == JLTidalBrowseModeSearchResults &&
           searchType == JLTidalSearchTypeTracks;
}

+ (BOOL)isShowingAlbumsInBrowseMode:(JLTidalBrowseMode)browseMode
                         searchType:(JLTidalSearchType)searchType
                     librarySection:(JLTidalLibrarySection)librarySection {
    if (browseMode == JLTidalBrowseModeArtistAlbums) return YES;
    if (browseMode == JLTidalBrowseModeLibraryList &&
        librarySection == JLTidalLibrarySectionFavAlbums) {
        return YES;
    }
    return browseMode == JLTidalBrowseModeSearchResults &&
           searchType == JLTidalSearchTypeAlbums;
}

+ (BOOL)isShowingArtistsInBrowseMode:(JLTidalBrowseMode)browseMode
                          searchType:(JLTidalSearchType)searchType {
    return browseMode == JLTidalBrowseModeSearchResults &&
           searchType == JLTidalSearchTypeArtists;
}

+ (BOOL)isShowingPlaylistsInBrowseMode:(JLTidalBrowseMode)browseMode
                        librarySection:(JLTidalLibrarySection)librarySection {
    return browseMode == JLTidalBrowseModeLibraryList &&
           librarySection == JLTidalLibrarySectionPlaylists;
}

+ (BOOL)isDrillDownMode:(JLTidalBrowseMode)browseMode {
    return browseMode != JLTidalBrowseModeSearchResults &&
           browseMode != JLTidalBrowseModeLibraryList;
}

+ (JLTidalBrowseMode)rootModeForPanelMode:(JLTidalPanelMode)panelMode {
    return panelMode == JLTidalPanelModeLibrary
        ? JLTidalBrowseModeLibraryList
        : JLTidalBrowseModeSearchResults;
}

#pragma mark - Pagination

+ (BOOL)shouldTriggerLoadMoreWithHasMore:(BOOL)hasMoreResults
                           isLoadingMore:(BOOL)isLoadingMore
                             isSearching:(BOOL)isSearching
                            scrollOffset:(CGFloat)scrollOffset
                           visibleHeight:(CGFloat)visibleHeight
                           contentHeight:(CGFloat)contentHeight {
    if (!hasMoreResults || isLoadingMore || isSearching) return NO;
    // Load more when within 100pt of the bottom
    return scrollOffset + visibleHeight >= contentHeight - 100;
}

+ (NSInteger)offsetAfterSearchPageAtOffset:(NSInteger)requestOffset
                             returnedCount:(NSInteger)returnedCount {
    return requestOffset + returnedCount;
}

+ (BOOL)hasMorePagesAfterReturnedCount:(NSInteger)returnedCount
                              pageSize:(NSInteger)pageSize {
    return returnedCount >= pageSize;
}

#pragma mark - Navigation

+ (BOOL)backReturnsToArtistAlbumsFromMode:(JLTidalBrowseMode)browseMode
                                hasArtist:(BOOL)hasArtist {
    if (!hasArtist) return NO;
    // Both of these are reached *from* an artist's album list, so back belongs
    // there. Playlist tracks and library drill-downs have no artist level.
    return browseMode == JLTidalBrowseModeArtistTopTracks ||
           browseMode == JLTidalBrowseModeAlbumTracks;
}

#pragma mark - Mode-change no-op rules

+ (BOOL)searchTypeChangeIsNoOpFromType:(JLTidalSearchType)currentType
                                toType:(JLTidalSearchType)newType
                            browseMode:(JLTidalBrowseMode)browseMode {
    return newType == currentType && browseMode == JLTidalBrowseModeSearchResults;
}


+ (nullable NSString *)displayQualityForAudioQuality:(nullable NSString *)audioQuality
                                           mediaTags:(nullable NSArray<NSString *> *)mediaTags {
    // No mediaMetadata in the response: nothing better to go on.
    if (mediaTags == nil) return audioQuality;

    // mediaTags lists the formats Tidal actually holds, so it decides in both
    // directions. Previously it could only cap a lossless claim downward, and a
    // release whose audioQuality lagged behind a HIRES_LOSSLESS tag was shown
    // as merely lossless.
    BOOL hasHiRes = NO, hasLossless = NO;
    for (NSString *tag in mediaTags) {
        if ([tag isEqualToString:@"HIRES_LOSSLESS"]) hasHiRes = YES;
        else if ([tag isEqualToString:@"LOSSLESS"] || [tag isEqualToString:@"MQA"]) hasLossless = YES;
    }

    if (hasHiRes) return @"HI_RES_LOSSLESS";

    BOOL claimsLossless = [audioQuality isEqualToString:@"LOSSLESS"] ||
                          [audioQuality isEqualToString:@"HI_RES"] ||
                          [audioQuality isEqualToString:@"HI_RES_LOSSLESS"];
    if (!claimsLossless) {
        // Tags promise lossless while audioQuality says otherwise: believe the tags.
        return hasLossless ? @"LOSSLESS" : audioQuality;
    }

    // A lossless claim is only kept when a lossless format is really on offer.
    return hasLossless ? audioQuality : @"HIGH";
}

+ (BOOL)librarySectionChangeIsNoOpFromSection:(JLTidalLibrarySection)currentSection
                                    toSection:(JLTidalLibrarySection)newSection
                                   browseMode:(JLTidalBrowseMode)browseMode {
    return newSection == currentSection && browseMode == JLTidalBrowseModeLibraryList;
}

@end
