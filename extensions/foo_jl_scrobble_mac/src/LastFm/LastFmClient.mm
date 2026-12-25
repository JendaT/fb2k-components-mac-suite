//
//  LastFmClient.mm
//  foo_jl_scrobble_mac
//
//  Last.fm's statistics for the widget
//

#import "LastFmClient.h"
#import "LastFmNSError.h"
#import "../Core/CoreBridge.h"
#import "../Core/RecentTrack.h"
#import "../Core/TopAlbum.h"

#include "scrobble/Scrobbler.h"

using namespace jl::scrobble;

@implementation LastFmClient {
    NSMutableDictionary<NSUUID*, NSNumber*>* _discoveries;      // the core's number of each that runs
}

+ (instancetype)shared {
    static LastFmClient* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LastFmClient alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _discoveries = [NSMutableDictionary dictionary];
    }
    return self;
}

#pragma mark - Statistics

static void FetchChart(ChartKind kind, NSString* username, NSString* period, NSInteger limit, LastFmTopAlbumsCompletion completion) {
    scrobbler().api.fetchChart(kind, jl::str(username), jl::str(period ?: @"7day"), limit, [completion](const ApiReply<std::vector<ChartItem>>& reply) {
        if (reply.error) {
            completion(nil, LastFmNSError(reply.error));
            return;
        }
        NSMutableArray<TopAlbum*>* items = [NSMutableArray array];
        for (const ChartItem& item : reply.value) [items addObject:[TopAlbum albumWithItem:item]];
        completion(items, nil);
    });
}

- (void)fetchTopAlbums:(NSString*)username
                period:(NSString*)period
                 limit:(NSInteger)limit
            completion:(LastFmTopAlbumsCompletion)completion {
    FetchChart(ChartKind::Albums, username, period, limit, completion);
}

- (void)fetchTopArtists:(NSString*)username
                 period:(NSString*)period
                  limit:(NSInteger)limit
             completion:(LastFmTopAlbumsCompletion)completion {
    FetchChart(ChartKind::Artists, username, period, limit, completion);
}

- (void)fetchTopTracks:(NSString*)username
                period:(NSString*)period
                 limit:(NSInteger)limit
            completion:(LastFmTopAlbumsCompletion)completion {
    FetchChart(ChartKind::Tracks, username, period, limit, completion);
}

- (void)fetchRecentTracksCount:(NSString*)username
                          from:(NSTimeInterval)fromTimestamp
                    completion:(LastFmRecentTracksCountCompletion)completion {
    scrobbler().api.fetchRecentCount(jl::str(username), fromTimestamp, [completion](const ApiReply<std::int64_t>& reply) {
        completion((NSInteger)reply.value, LastFmNSError(reply.error));
    });
}

- (void)fetchTrackInfo:(NSString*)artist
                 track:(NSString*)track
            completion:(LastFmTrackInfoCompletion)completion {
    scrobbler().api.fetchTrackInfo(jl::str(artist), jl::str(track), [completion](const ApiReply<LastFmReply::TrackInfo>& reply) {
        const LastFmReply::TrackInfo& info = reply.value;
        completion(info.albumName ? jl::ns(*info.albumName) : nil, ScrobbleURL(info.imageUrl), LastFmNSError(reply.error));
    });
}

#pragma mark - Recent Tracks

- (void)fetchRecentTracks:(NSString*)username
                    limit:(NSInteger)limit
               completion:(LastFmRecentTracksCompletion)completion {
    scrobbler().api.fetchRecentPlays(jl::str(username), limit, [completion](const ApiReply<std::vector<RecentPlay>>& reply) {
        if (reply.error) {
            completion(nil, LastFmNSError(reply.error));
            return;
        }
        NSMutableArray<RecentTrack*>* tracks = [NSMutableArray array];
        for (const RecentPlay& play : reply.value) [tracks addObject:[RecentTrack trackWithPlay:play]];
        completion(tracks, nil);
    });
}

#pragma mark - Artist Image Scraping

- (void)scrapeArtistImageURL:(NSString*)artistName
                  completion:(LastFmArtistImageCompletion)completion {
    scrobbler().artistImages.find(jl::str(artistName), [completion](const ApiReply<ArtistImages::Image>& reply) {
        completion(reply.value ? [NSURL URLWithString:jl::ns(*reply.value)] : nil, LastFmNSError(reply.error));
    });
}

#pragma mark - Streak Discovery

- (NSUUID*)startStreakDiscovery:(NSString*)username
                       progress:(LastFmStreakProgressBlock)progress
                     completion:(LastFmStreakCompletion)completion {
    NSUUID* token = [NSUUID UUID];
    const std::uint64_t number = scrobbler().streaks.start(jl::str(username), [progress](std::int64_t streak, bool complete, std::int64_t daysChecked) {
        if (progress) progress((NSInteger)streak, complete, (NSInteger)daysChecked);
    }, [self, token, completion](const StreakDiscovery::Outcome& o) {
        [self->_discoveries removeObjectForKey:token];
        completion((NSInteger)o.days, o.scrobbledToday, o.complete, ScrobbleDate(o.calculatedAt), LastFmNSError(o.error));
    });
    _discoveries[token] = @(number);
    return token;
}

- (void)cancelStreakDiscovery:(NSUUID*)token {
    NSNumber* number = token ? _discoveries[token] : nil;
    if (number) scrobbler().streaks.cancel(number.unsignedLongLongValue);
}

@end
