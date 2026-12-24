//
//  LastFmBackend.mm
//  foo_jl_scrobble_mac
//

#import "LastFmBackend.h"
#import "LastFmAuth.h"
#import "LastFmClient.h"
#import "LastFmConstants.h"

@implementation LastFmBackend

- (instancetype)initWithAuth:(LastFmAuth *)auth {
    self = [super init];
    if (self) _auth = auth;
    return self;
}

- (NSUInteger)maxBatch { return LastFm::kMaxScrobblesPerBatch; }
- (NSTimeInterval)maxTrackAge { return 0; }

- (void)submitTracks:(NSArray<ScrobbleTrack *> *)tracks completion:(ScrobbleSubmitCompletion)completion {
    [_auth.client scrobbleTracks:tracks completion:^(NSInteger accepted, NSInteger ignored, NSError *error) {
        completion(error ? [ScrobbleSubmitResult resultForLastFmError:error]
                         : [ScrobbleSubmitResult acceptedCount:accepted ignored:ignored]);
    }];
}

- (void)sendNowPlaying:(ScrobbleTrack *)track completion:(ScrobbleSubmitCompletion)completion {
    [_auth.client sendNowPlaying:track completion:^(BOOL success, NSError *error) {
        completion(error ? [ScrobbleSubmitResult resultForLastFmError:error]
                         : [ScrobbleSubmitResult acceptedCount:0 ignored:0]);
    }];
}

@end
