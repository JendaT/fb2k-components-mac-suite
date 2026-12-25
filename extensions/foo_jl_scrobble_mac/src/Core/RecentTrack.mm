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

- (jl::scrobble::RecentPlay)play {
    jl::scrobble::RecentPlay play;
    play.name = jl::str(self.name);
    play.artist = jl::str(self.artist);
    play.albumName = jl::optStr(self.albumName);
    play.imageUrl = jl::str(self.imageURL.absoluteString);
    play.pageUrl = jl::str(self.lastfmURL.absoluteString);
    play.playedAt = ScrobbleWallTime(self.scrobbleDate);
    play.isNowPlaying = self.isNowPlaying;
    return play;
}

@end
