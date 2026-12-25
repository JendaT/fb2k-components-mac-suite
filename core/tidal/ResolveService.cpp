//
//  TidalResolveService.mm
//  foo_jl_tidal_mac
//

#import "TidalResolveService.h"
#import "TidalAlbumArtistStore.h"
#import "../API/TidalAPI.h"
#import "../Core/TidalErrors.h"
#import "../Core/TidalConvert.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"
#include "tidal/TidalRelated.h"
#include "tidal/URLUtils.h"

// Artist refs resolve to this many top tracks, as the browser's artist view.
static const NSInteger kArtistTopTracks = 50;
// All TIDAL has for a track's radio.
static const NSInteger kRadioTracks = 100;
// How long an album's tracks wait for its record, which names the album artist.
static const NSTimeInterval kAlbumRecordGrace = 2;
// Search page size for query refs, as the browser's search.
static const NSInteger kQueryPageSize = 50;

typedef void (^JLTidalRefDone)(NSArray<JLTidalTrack *> * _Nullable tracks, NSError * _Nullable error);

@implementation JLTidalResolveRef

+ (instancetype)refWithKind:(tidal::ts_kind)kind identifier:(NSString *)identifier {
    JLTidalResolveRef *ref = [[self alloc] init];
    ref->_kind = kind;
    ref->_identifier = [identifier copy] ?: @"";
    return ref;
}

@end

@implementation JLTidalResolveResult

- (instancetype)initWithLocations:(NSArray<NSString *> *)locations
                 tracksByLocation:(NSDictionary<NSString *, JLTidalTrack *> *)tracksByLocation
                   failedRefCount:(NSUInteger)failed
                         refCount:(NSUInteger)total {
    if ((self = [super init])) {
        _locations = [locations copy];
        _tracksByLocation = [tracksByLocation copy];
        _failedRefCount = failed;
        if (failed > 0) {
            _message = [NSString stringWithFormat:@"%lu of %lu %@ could not be resolved",
                        (unsigned long)failed, (unsigned long)total, total == 1 ? @"item" : @"items"];
        }
    }
    return self;
}

@end

static NSString *trackLocation(NSString *trackID) {
    return jl::ns(tidal::trackUrl(jl::str(trackID)));
}

@implementation JLTidalResolveService {
    JLTidalAPI *_api;
    JLTidalSessionCheck _hasSession;
    JLTidalTrackSeeder _seed;
    JLTidalAlbumArtistStore *_albumArtists;
}

- (instancetype)initWithAPI:(JLTidalAPI *)api
               sessionCheck:(JLTidalSessionCheck)sessionCheck
                trackSeeder:(JLTidalTrackSeeder)trackSeeder
               albumArtists:(JLTidalAlbumArtistStore *)albumArtists {
    if ((self = [super init])) {
        _api = api;
        _hasSession = [sessionCheck copy];
        _seed = [trackSeeder copy];
        _albumArtists = albumArtists;
    }
    return self;
}

- (JLTidalOperationHandle *)resolveRefs:(NSArray<JLTidalResolveRef *> *)refs
                             completion:(JLTidalResolveCompletion)completion {
    JLTidalResolveCompletion callerCompletion = [completion copy];
    void (^deliver)(JLTidalResolveResult *, NSError *) = ^(JLTidalResolveResult *result, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (tidal::isQuitting()) return;
            callerCompletion(result, error);
        });
    };
    JLTidalOperationHandle *operation = [[JLTidalOperationHandle alloc] initWithCancelHandler:^{
        deliver(nil, JLTidalError(JLTidalErrorCancelled, @"Cancelled"));
    }];

    if (!_hasSession()) {
        if ([operation finishAsCancelled:NULL]) {
            deliver(nil, JLTidalError(JLTidalErrorNotAuthenticated, @"Not authenticated"));
        }
        return operation;
    }

    // One slot per ref, filled from any thread through the serial queue, read
    // in ref order once every fetch has answered.
    NSArray<JLTidalResolveRef *> *ordered = [refs copy];
    NSUInteger count = ordered.count;
    NSMutableArray *outcomes = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; ++i) [outcomes addObject:[NSNull null]];
    dispatch_queue_t collectQueue = dispatch_queue_create("com.foobar2000.tidal.resolve", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t group = dispatch_group_create();

    for (NSUInteger i = 0; i < count; ++i) {
        if (operation.isCancelled) break;
        dispatch_group_enter(group);
        [self fetchRef:ordered[i] operation:operation done:^(NSArray<JLTidalTrack *> *tracks, NSError *error) {
            dispatch_async(collectQueue, ^{
                outcomes[i] = error ?: (tracks ?: @[]);
                dispatch_group_leave(group);
            });
        }];
    }

    JLTidalTrackSeeder seed = _seed;
    dispatch_group_notify(group, collectQueue, ^{
        if (![operation finishAsCancelled:NULL]) return;  // a cancel answered already
        NSMutableArray<NSString *> *locations = [NSMutableArray array];
        NSMutableArray<JLTidalTrack *> *fetched = [NSMutableArray array];
        NSMutableDictionary<NSString *, JLTidalTrack *> *byLocation = [NSMutableDictionary dictionary];
        NSUInteger failed = 0;
        NSError *firstError = nil;
        for (NSUInteger i = 0; i < count; ++i) {
            id outcome = outcomes[i];
            if ([outcome isKindOfClass:[NSError class]]) {
                ++failed;
                if (!firstError) firstError = outcome;
                continue;
            }
            if (ordered[i].kind == tidal::ts_kind_track) {
                [locations addObject:trackLocation(ordered[i].identifier)];
                continue;
            }
            for (JLTidalTrack *track in (NSArray<JLTidalTrack *> *)outcome) {
                NSString *location = trackLocation(track.trackID);
                [locations addObject:location];
                byLocation[location] = track;
                [fetched addObject:track];
            }
        }
        if (fetched.count > 0 && seed) seed(fetched);
        tidal::logDebug([[NSString stringWithFormat:@"Resolve: %lu ref(s) -> %lu track(s), %lu failed",
                          (unsigned long)count, (unsigned long)locations.count,
                          (unsigned long)failed] UTF8String]);
        JLTidalResolveResult *result = [[JLTidalResolveResult alloc] initWithLocations:locations
                                                                      tracksByLocation:byLocation
                                                                        failedRefCount:failed
                                                                              refCount:count];
        deliver(result, (count > 0 && failed == count) ? firstError : nil);
    });
    return operation;
}

// Calls `done` exactly once. A track ref answers with no tracks: its location
// comes from the ref itself.
- (void)fetchRef:(JLTidalResolveRef *)ref
       operation:(JLTidalOperationHandle *)operation
            done:(JLTidalRefDone)done {
    NSString *identifier = ref.identifier;
    if (identifier.length == 0) {
        done(nil, JLTidalError(JLTidalErrorInvalidURL, @"Empty TIDAL id"));
        return;
    }
    if ((ref.kind == tidal::ts_kind_album || ref.kind == tidal::ts_kind_artist) &&
        tidal::isOfTrackId(jl::str(identifier))) {
        [self fetchKind:ref.kind ofTrack:identifier operation:operation done:done];
        return;
    }
    switch (ref.kind) {
        case tidal::ts_kind_track:
            if (tidal::isNumericId(jl::str(identifier))) {
                done(@[], nil);
            } else {
                done(nil, JLTidalError(JLTidalErrorInvalidURL, @"Not a TIDAL track id"));
            }
            return;
        case tidal::ts_kind_album:
            [self fetchAlbum:identifier operation:operation done:done];
            return;
        case tidal::ts_kind_playlist:
            [operation addChild:[_api getAllPlaylistTracksForPlaylistID:identifier completion:done]];
            return;
        case tidal::ts_kind_artist:
            [operation addChild:[_api getArtistTopTracksForArtistID:identifier
                                                              limit:kArtistTopTracks
                                                         completion:done]];
            return;
        case tidal::ts_kind_mix:
            [self fetchRadio:identifier operation:operation done:done];
            return;
        case tidal::ts_kind_query:
            [self fetchQuery:identifier offset:0 accumulated:[NSMutableArray array]
                   operation:operation done:done];
            return;
        default:
            done(nil, JLTidalError(JLTidalErrorUnsupportedURLType, @"TIDAL cannot resolve this kind"));
            return;
    }
}

// The album's tracks and, for their ALBUM ARTIST, its record when the artist
// isn't known. The client notes the record before its completion runs, so the
// artist is there when the tracks are delivered. A record still missing
// kAlbumRecordGrace after the tracks came is given up: it must not cost the
// album.
- (void)fetchAlbum:(NSString *)albumID
         operation:(JLTidalOperationHandle *)operation
              done:(JLTidalRefDone)done {
    if (!_albumArtists || [_albumArtists hasAnswerForAlbumID:albumID]) {
        [operation addChild:[_api getAlbumTracksForAlbumID:albumID completion:done]];
        return;
    }
    // Written once each, read when both have answered.
    __block NSArray<JLTidalTrack *> *albumTracks = nil;
    __block NSError *tracksError = nil;
    dispatch_group_t both = dispatch_group_create();
    dispatch_group_enter(both);
    JLTidalRequestHandle *record =
        [_api getAlbumForAlbumID:albumID completion:^(JLTidalAlbum *album, NSError *error) {
        if (error) {
            tidal::logDebug([[NSString stringWithFormat:@"Album %@ artist not fetched: %@",
                              albumID, error.localizedDescription] UTF8String]);
        }
        dispatch_group_leave(both);
    }];
    [operation addChild:record];
    dispatch_group_enter(both);
    [operation addChild:[_api getAlbumTracksForAlbumID:albumID
                                            completion:^(NSArray<JLTidalTrack *> *tracks, NSError *error) {
        albumTracks = tracks;
        tracksError = error;
        dispatch_group_leave(both);
        const NSTimeInterval grace = error ? 0 : kAlbumRecordGrace;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(grace * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [record cancel];  // nothing when it has answered; else it answers as cancelled
        });
    }]];
    dispatch_group_notify(both, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        done(albumTracks, tracksError);
    });
}

// The album or artist of a track: the track's own record names it, then it
// expands as if the host had asked for that id.
- (void)fetchKind:(tidal::ts_kind)kind
          ofTrack:(NSString *)identifier
        operation:(JLTidalOperationHandle *)operation
             done:(JLTidalRefDone)done {
    NSString *trackID = tidal::nsOrNil(tidal::trackIdOfOfTrackId(jl::str(identifier)));
    if (!trackID) {
        done(nil, JLTidalError(JLTidalErrorInvalidURL, @"Not a TIDAL track id"));
        return;
    }
    [operation addChild:[_api getTrackMetadataForTrackID:trackID
                                              completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            done(nil, error);
            return;
        }
        if (operation.isCancelled) {
            done(nil, JLTidalError(JLTidalErrorCancelled, @"Cancelled"));
            return;
        }
        JLTidalTrack *track = [[JLTidalTrack alloc] initWithDictionary:json];
        NSString *related = kind == tidal::ts_kind_album ? track.albumID : track.artistID;
        if (!tidal::isNumericId(jl::str(related))) {
            done(nil, JLTidalError(JLTidalErrorInvalidResponse, @"The track names no album or artist"));
            return;
        }
        [self fetchRef:[JLTidalResolveRef refWithKind:kind identifier:related] operation:operation done:done];
    }]];
}

// A track's radio, the only mix there is. TIDAL answers 404 for a track that has
// none; an empty list means the same.
- (void)fetchRadio:(NSString *)identifier
         operation:(JLTidalOperationHandle *)operation
              done:(JLTidalRefDone)done {
    NSString *trackID = tidal::nsOrNil(tidal::trackIdOfRadioId(jl::str(identifier)));
    if (!trackID) {
        done(nil, JLTidalError(JLTidalErrorUnsupportedURLType, @"TIDAL cannot resolve this mix"));
        return;
    }
    [operation addChild:[_api getTrackRadioForTrackID:trackID
                                                limit:kRadioTracks
                                           completion:^(NSArray<JLTidalTrack *> *tracks, NSError *error) {
        const BOOL notFound = [error.domain isEqualToString:JLTidalErrorDomain] &&
                              error.code == JLTidalErrorTrackNotFound;
        if (notFound || (!error && tracks.count == 0)) {
            done(nil, JLTidalError(JLTidalErrorNoRadio, @"No radio for this track"));
            return;
        }
        done(tracks, error);
    }]];
}

// Search pages until a short page or kTidalResolveQueryMaxTracks. A cancel
// stops before the next page; the page in flight is cancelled with the
// operation.
- (void)fetchQuery:(NSString *)text
            offset:(NSInteger)offset
       accumulated:(NSMutableArray<JLTidalTrack *> *)accumulated
         operation:(JLTidalOperationHandle *)operation
              done:(JLTidalRefDone)done {
    if (operation.isCancelled) {
        done(nil, JLTidalError(JLTidalErrorCancelled, @"Cancelled"));
        return;
    }
    NSInteger want = MIN(kQueryPageSize, (NSInteger)kTidalResolveQueryMaxTracks - (NSInteger)accumulated.count);
    JLTidalRequestHandle *page =
        [_api searchTracksWithQuery:text limit:want offset:offset
                         completion:^(NSArray<JLTidalTrack *> *tracks, NSError *error) {
        if (error) {
            done(nil, error);
            return;
        }
        [accumulated addObjectsFromArray:tracks ?: @[]];
        if ((NSInteger)tracks.count < want || accumulated.count >= kTidalResolveQueryMaxTracks) {
            done([accumulated copy], nil);
            return;
        }
        [self fetchQuery:text offset:offset + (NSInteger)tracks.count accumulated:accumulated
               operation:operation done:done];
    }];
    [operation addChild:page];
}

@end
