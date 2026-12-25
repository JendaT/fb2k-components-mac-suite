//
//  ScrobbleEvents.mm
//  foo_jl_scrobble_mac
//
//  The core's events as notifications
//

#import "ScrobbleEvents.h"
#import "../Core/ScrobbleNotifications.h"
#import "../Core/ScrobbleTrack.h"
#import "../LastFm/LastFmAuth.h"
#import "../LastFm/LastFmNSError.h"
#import "../Services/ScrobbleCache.h"
#import "../Services/ScrobbleService.h"

using namespace jl::scrobble;
using jl::ObserverList;

namespace {
struct Tokens {
    ObserverList<>::Token account, state, queue;
    ObserverList<const LastFmReply::ScrobbleCounts &>::Token scrobbled;
    ObserverList<const ApiError &, std::size_t>::Token dropped;
    ObserverList<const Track *>::Token nowPlaying;
};

void post(NSNotificationName name, id sender, NSDictionary *info = nil) {
    [[NSNotificationCenter defaultCenter] postNotificationName:name object:sender userInfo:info];
}
}

JL_HIDDEN std::shared_ptr<void> ScrobblePostEvents(Scrobbler &s) {
    const auto tokens = std::make_shared<Tokens>();
    tokens->account = s.auth.changed.add([] { post(LastFmAuthStateDidChangeNotification, [LastFmAuth shared]); });
    tokens->state = s.submitter.stateChanged.add([] { post(ScrobbleServiceStateDidChangeNotification, [ScrobbleService shared]); });
    tokens->queue = s.queue.changed.add([] { post(ScrobbleCacheDidChangeNotification, [ScrobbleCache shared]); });
    tokens->scrobbled = s.submitter.scrobbled.add([](const LastFmReply::ScrobbleCounts &counts) {
        post(ScrobbleServiceDidScrobbleNotification, [ScrobbleService shared], @{@"accepted": @(counts.accepted), @"ignored": @(counts.ignored)});
        // The widget counts today's play before Last.fm shows it
        post(ScrobbleDidSubmitNotification, [ScrobbleService shared]);
    });
    tokens->dropped = s.submitter.dropped.add([](const ApiError &error, std::size_t count) {
        post(ScrobbleServiceDidFailNotification, [ScrobbleService shared], @{@"error": LastFmNSError(error), @"droppedCount": @(count)});
    });
    tokens->nowPlaying = s.submitter.nowPlayingChanged.add([](const Track *track) {
        post(ScrobbleServiceNowPlayingDidChangeNotification, [ScrobbleService shared], track ? @{@"track": [ScrobbleTrack trackWithCoreTrack:*track]} : nil);
    });
    return tokens;
}
