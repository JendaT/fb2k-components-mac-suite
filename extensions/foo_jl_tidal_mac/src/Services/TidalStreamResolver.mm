//
//  TidalStreamResolver.mm
//  foo_jl_tidal_mac
//

#import "TidalStreamResolver.h"
#import "../Core/TidalErrors.h"
#import "TidalSharedServices.h"

static const tidal::StreamResolver &streams() { return tidal::sharedServices().streams; }

static NSError *errorOrNil(const std::optional<tidal::Failure> &failure) {
    return failure ? JLTidalErrorFrom(*failure) : nil;
}

static JLTidalTrack *trackOrNil(const tidal::Shared<tidal::Track> &track) {
    return track ? [[JLTidalTrack alloc] initWithCore:track] : nil;
}

static tidal::StreamDone streamDone(JLTidalStreamResolverCompletion completion) {
    const JLTidalStreamResolverCompletion kept = [completion copy];
    return [kept](const tidal::Shared<tidal::PlaybackInfo> &info, const std::optional<tidal::Failure> &failure) {
        kept(info ? [[JLTidalPlaybackInfo alloc] initWithCore:info] : nil, errorOrNil(failure));
    };
}

@implementation JLTidalStreamResolver

+ (instancetype)shared {
    static JLTidalStreamResolver *const resolver = [[JLTidalStreamResolver alloc] init];
    return resolver;
}

- (void)resolveStreamForTrackID:(NSString *)trackID completion:(JLTidalStreamResolverCompletion)completion {
    streams().resolveStream(jl::str(trackID), streamDone(completion));
}

- (void)resolveStreamForTrackID:(NSString *)trackID
                        quality:(JLTidalQuality)quality
                     completion:(JLTidalStreamResolverCompletion)completion {
    streams().resolveStream(jl::str(trackID), JLTidalCoreQuality(quality), streamDone(completion));
}

- (void)invalidateCacheForTrackID:(NSString *)trackID {
    streams().forgetStreams(jl::str(trackID));
}

- (void)getMetadataForTrackID:(NSString *)trackID completion:(JLTidalMetadataCompletion)completion {
    const JLTidalMetadataCompletion kept = [completion copy];
    streams().fetchTrack(jl::str(trackID), [kept](const tidal::Shared<tidal::Track> &track,
                                                  const std::optional<tidal::Failure> &failure) {
        kept(trackOrNil(track), errorOrNil(failure));
    });
}

- (void)seedMetadataForTracks:(NSArray<JLTidalTrack *> *)tracks {
    tidal::ListOf<tidal::Track> list;
    for (JLTidalTrack *track in tracks) list.push_back(track.core);
    streams().seedTracks(list);
}

- (JLTidalTrack *)cachedTrackForID:(NSString *)trackID {
    return trackOrNil(streams().cachedTrack(jl::str(trackID)));
}

@end
