//
//  TidalSourceMapping.mm
//  foo_jl_tidal_mac
//

#import "TidalSourceMapping.h"
#import "BrowserLogic.h"
#import "TidalErrors.h"
#include "URLUtils.h"

namespace tidal {

namespace {

std::string utf8(NSString *s) {
    return s.length ? std::string(s.UTF8String ?: "") : std::string();
}

// TIDAL's release dates are calendar dates parsed in UTC (TidalModels.mm),
// so the year is read in UTC too.
NSString *yearOf(NSDate *date) {
    if (!date) return nil;
    static NSCalendar *calendar;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    });
    return [NSString stringWithFormat:@"%04ld", (long)[calendar component:NSCalendarUnitYear fromDate:date]];
}

NSString *trackCount(NSInteger n) {
    if (n <= 0) return nil;
    return [NSString stringWithFormat:@"%ld %@", (long)n, n == 1 ? @"track" : @"tracks"];
}

// The non-empty parts joined with a middle dot.
std::string joined(NSArray<NSString *> *parts) {
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (NSString *part in parts) {
        if (part.length) [kept addObject:part];
    }
    return utf8([kept componentsJoinedByString:@" · "]);
}

bool isAtmos(NSArray<NSString *> *mediaTags) {
    return [mediaTags containsObject:@"DOLBY_ATMOS"];
}

// The quality the browser's badge shows is hi-res.
bool shownHiRes(NSString *audioQuality, NSArray<NSString *> *mediaTags) {
    NSString *shown = [JLTidalBrowserLogic displayQualityForAudioQuality:audioQuality mediaTags:mediaTags];
    return [shown isEqualToString:@"HI_RES_LOSSLESS"] || [shown isEqualToString:@"HI_RES"];
}

// A network failure whose transport error, carried under
// NSUnderlyingErrorKey (TidalAPI.mm), was NSURLSession's timeout.
bool timedOut(NSError *error) {
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    return [underlying isKindOfClass:[NSError class]] && [underlying.domain isEqualToString:NSURLErrorDomain] &&
           underlying.code == NSURLErrorTimedOut;
}

} // namespace

std::string artworkURL(NSString *imageID) {
    if (imageID.length == 0) return std::string();
    static NSCharacterSet *invalid;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        invalid = [[NSCharacterSet characterSetWithCharactersInString:
                    @"0123456789abcdefABCDEF-"] invertedSet];
    });
    if ([imageID rangeOfCharacterFromSet:invalid].location != NSNotFound) return std::string();
    NSString *path = [imageID stringByReplacingOccurrencesOfString:@"-" withString:@"/"];
    return utf8([NSString stringWithFormat:@"https://resources.tidal.com/images/%@/320x320.jpg", path]);
}

std::string qualityBadge(NSString *audioQuality, NSArray<NSString *> *mediaTags) {
    if (isAtmos(mediaTags)) return "ATMOS";
    if (shownHiRes(audioQuality, mediaTags)) return "HI-RES";
    return std::string();
}

std::string qualityBadgeNote(NSString *audioQuality, NSArray<NSString *> *mediaTags) {
    if (!isAtmos(mediaTags)) return std::string();
    if (shownHiRes(audioQuality, mediaTags)) return "Dolby Atmos mix on TIDAL. Plays here in stereo, Hi-Res.";
    return "Dolby Atmos mix on TIDAL. Plays here in stereo.";
}

TidalEntityView entityViewForTrack(JLTidalTrack *track) {
    TidalEntityView view;
    view.kind = ts_kind_track;
    view.id = utf8(track.trackID);
    view.location = track.trackID.length ? makeTrackURL(view.id) : std::string();
    view.title = utf8(track.displayTitle);
    view.subtitle = utf8(track.artist);
    view.detail = joined(@[track.album ?: @"", yearOf(track.releaseDate) ?: @""]);
    view.duration = (double)track.duration;
    view.isrc = utf8(track.isrc);
    view.badge = qualityBadge(track.audioQuality, track.mediaTags);
    view.badgeNote = qualityBadgeNote(track.audioQuality, track.mediaTags);
    view.artwork = artworkURL(track.coverID);
    view.isExplicit = track.isExplicit;
    // The test playback uses (TidalStreamResolver.mm).
    view.isUnavailable = track && (!track.allowStreaming || !track.streamReady);
    return view;
}

TidalEntityView entityViewForAlbum(JLTidalAlbum *album) {
    TidalEntityView view;
    view.kind = ts_kind_album;
    view.id = utf8(album.albumID);
    view.title = utf8(album.title);
    view.subtitle = utf8(album.artist);
    view.detail = joined(@[yearOf(album.releaseDate) ?: @"", trackCount(album.numberOfTracks) ?: @""]);
    view.duration = (double)album.duration;
    view.badge = qualityBadge(album.audioQuality, nil);
    view.artwork = artworkURL(album.coverID);
    return view;
}

TidalEntityView entityViewForArtist(JLTidalArtist *artist) {
    TidalEntityView view;
    view.kind = ts_kind_artist;
    view.id = utf8(artist.artistID);
    view.title = utf8(artist.name);
    view.artwork = artworkURL(artist.pictureID);
    return view;
}

TidalEntityView entityViewForPlaylist(JLTidalPlaylist *playlist) {
    TidalEntityView view;
    view.kind = ts_kind_playlist;
    view.id = utf8(playlist.playlistUUID);
    view.title = utf8(playlist.title);
    view.detail = joined(@[trackCount(playlist.numberOfTracks) ?: @""]);
    view.duration = (double)playlist.duration;
    view.artwork = artworkURL(playlist.coverID);
    return view;
}

static bool isSignedIn(bool hasSession, TidalRefresh lastRefresh) {
    return hasSession && lastRefresh != TidalRefresh::rejected;
}

ts_state sourceState(bool hasSession, TidalRefresh lastRefresh) {
    return isSignedIn(hasSession, lastRefresh) ? ts_state_ready : ts_state_signed_out;
}

TidalSourceStatus sourceStatus(NSError *error, bool hasSession, TidalRefresh lastRefresh) {
    TidalSourceStatus out;
    if (!error) return out;
    NSString *message = error.localizedDescription;
    if (![error.domain isEqualToString:JLTidalErrorDomain]) {
        out.status = ts_status_failed;
        out.message = utf8(message);
        return out;
    }
    switch ((JLTidalErrorCode)error.code) {
        case JLTidalErrorNotAuthenticated:
        case JLTidalErrorTokenRefreshFailed:
            if (!isSignedIn(hasSession, lastRefresh)) {
                out.status = ts_status_signed_out;
            } else if (lastRefresh == TidalRefresh::failed || error.code == JLTidalErrorTokenRefreshFailed) {
                out.status = ts_status_offline;
            } else {
                out.status = ts_status_failed;
                out.shown = "TIDAL refused the sign-in";
            }
            break;
        case JLTidalErrorInvalidGrant:
            out.status = ts_status_signed_out;
            break;
        case JLTidalErrorNetworkFailure:
            out.status = timedOut(error) ? ts_status_timeout : ts_status_offline;
            break;
        case JLTidalErrorRateLimited:
            out.status = ts_status_rate_limited;
            break;
        case JLTidalErrorCancelled:
            out.status = ts_status_cancelled;
            return out;
        case JLTidalErrorNoRadio:
            out.status = ts_status_failed;
            out.shown = utf8(message);
            break;
        default:
            out.status = ts_status_failed;
            break;
    }
    out.message = utf8(message);
    return out;
}

uint32_t sourceTotal(NSInteger reported, size_t rows) {
    static const NSInteger kSearchCountCeiling = 300;
    if (reported < 0 || (size_t)reported < rows || reported == kSearchCountCeiling ||
        reported >= (NSInteger)ts_total_unknown) {
        return ts_total_unknown;
    }
    return (uint32_t)reported;
}

std::string resolveMessage(ts_status status) {
    switch (status) {
        case ts_status_signed_out: return "Sign in to TIDAL in Preferences";
        case ts_status_offline: return "TIDAL is offline";
        case ts_status_rate_limited: return "TIDAL is busy. Try again in a moment.";
        case ts_status_timeout: return "TIDAL isn't answering";
        default: return std::string();
    }
}

} // namespace tidal
