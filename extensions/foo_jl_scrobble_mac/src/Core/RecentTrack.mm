//
//  RecentTrack.mm
//  foo_jl_scrobble_mac
//
//  A recent play of the core for the widget, with Foundation types
//

#import "RecentTrack.h"
#import "CoreBridge.h"
#import "ScrobbleTrack.h"

@implementation RecentTrack

+ (instancetype)trackWithPlay:(const jl::scrobble::RecentPlay &)play {
    RecentTrack *track = [[RecentTrack alloc] init];
    track.name = jl::ns(play.name);
    track.artist = jl::ns(play.artist);
    track.albumName = play.albumName ? jl::ns(*play.albumName) : nil;
    track.imageURL = ScrobbleURL(play.imageUrl);
    track.lastfmURL = ScrobbleURL(play.pageUrl);
    track.scrobbleDate = ScrobbleDate(play.playedAt);
    track.isNowPlaying = play.isNowPlaying;
    return track;
}

+ (instancetype)trackFromScrobbleTrack:(ScrobbleTrack *)scrobbleTrack {
    return [self trackWithPlay:jl::scrobble::nowPlayingLine(scrobbleTrack.coreTrack)];
}

- (NSString *)relativeTimeString {
    jl::scrobble::RecentPlay play;
    play.playedAt = ScrobbleWallTime(self.scrobbleDate);
    play.isNowPlaying = self.isNowPlaying;
    return jl::ns(jl::scrobble::relativeTimeText(play, *ScrobbleWallTime([NSDate date])));
}

@end
