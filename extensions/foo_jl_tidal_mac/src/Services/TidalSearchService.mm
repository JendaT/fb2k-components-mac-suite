//
//  TidalSearchService.mm
//  foo_jl_tidal_mac
//

#import "TidalSearchService.h"
#import "../API/TidalAPI.h"
#import "../Core/TidalErrors.h"
#include "../Core/TidalNamespace.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"

typedef void (^JLTidalSearchFinish)(JLTidalSearchResults * _Nullable results, NSError * _Nullable error);

static const JLTidalSearchKinds kKindOrder[] = {
    JLTidalSearchKindTracks, JLTidalSearchKindAlbums, JLTidalSearchKindArtists, JLTidalSearchKindPlaylists,
};

@implementation JLTidalSearchService {
    JLTidalAPI *_api;
    JLTidalSessionCheck _hasSession;
    JLTidalTrackSeeder _seed;
}

- (instancetype)initWithAPI:(JLTidalAPI *)api
               sessionCheck:(JLTidalSessionCheck)sessionCheck
                trackSeeder:(JLTidalTrackSeeder)trackSeeder {
    if ((self = [super init])) {
        _api = api;
        _hasSession = [sessionCheck copy];
        _seed = [trackSeeder copy];
    }
    return self;
}

- (JLTidalOperationHandle *)searchText:(NSString *)text
                                 kinds:(JLTidalSearchKinds)kinds
                                 limit:(NSInteger)limit
                                offset:(NSInteger)offset
                            generation:(NSUInteger)generation
                            completion:(JLTidalSearchServiceCompletion)completion {
    // The one way out: a main-queue hop that drops the answer during quit.
    JLTidalSearchServiceCompletion callerCompletion = [completion copy];
    void (^deliver)(JLTidalSearchResults *, NSError *) = ^(JLTidalSearchResults *results, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (tidal::isQuitting()) return;
            callerCompletion(results, error, generation);
        });
    };
    JLTidalOperationHandle *operation = [[JLTidalOperationHandle alloc] initWithCancelHandler:^{
        deliver(nil, JLTidalError(JLTidalErrorCancelled, @"Cancelled"));
    }];
    JLTidalTrackSeeder seed = _seed;
    JLTidalSearchFinish finish = ^(JLTidalSearchResults *results, NSError *error) {
        if (![operation finishAsCancelled:NULL]) return;  // a cancel answered already
        if (results.tracks.count > 0 && seed) seed(results.tracks);
        deliver(results, error);
    };

    if (!_hasSession()) {
        finish(nil, JLTidalError(JLTidalErrorNotAuthenticated, @"Not authenticated"));
        return operation;
    }
    if (text.length == 0 || JLTidalSearchKindCount(kinds) == 0) {
        finish([JLTidalSearchResults emptyResultsForKinds:kinds], nil);
        return operation;
    }

    BOOL severalKinds = JLTidalSearchKindCount(kinds) > 1;
    JLTidalRequestHandle *request =
        [_api searchWithQuery:text kinds:kinds limit:limit offset:offset
                   completion:^(JLTidalSearchResults *results, NSError *error) {
        if (operation.isCancelled) return;
        if (severalKinds && error && [error.domain isEqualToString:JLTidalErrorDomain] &&
            error.code == JLTidalErrorInvalidResponse) {
            tidal::logInfo("TIDAL search: the multi-kind request was refused; asking per kind");
            [self searchEachKind:kinds text:text limit:limit offset:offset
                            base:[JLTidalSearchResults emptyResultsForKinds:kinds]
                       operation:operation finish:finish];
            return;
        }
        if (error) {
            finish(nil, error);
            return;
        }
        JLTidalSearchKinds missing = kinds & ~results.presentKinds;
        if (severalKinds && missing) {
            tidal::logDebug([[NSString stringWithFormat:
                @"TIDAL search: the answer left out %lu of %lu kinds; asking for those per kind",
                (unsigned long)JLTidalSearchKindCount(missing),
                (unsigned long)JLTidalSearchKindCount(kinds)] UTF8String]);
            [self searchEachKind:missing text:text limit:limit offset:offset
                            base:results operation:operation finish:finish];
            return;
        }
        finish(results, nil);
    }];
    [operation addChild:request];
    return operation;
}

// One request per kind, as the browser has always searched, merged onto
// `base`. Any failure fails the whole search: a partial answer never passes
// for a complete one.
- (void)searchEachKind:(JLTidalSearchKinds)kinds
                  text:(NSString *)text
                 limit:(NSInteger)limit
                offset:(NSInteger)offset
                  base:(JLTidalSearchResults *)base
             operation:(JLTidalOperationHandle *)operation
                finish:(JLTidalSearchFinish)finish {
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t mergeQueue = dispatch_queue_create("com.foobar2000.tidal.search.merge", DISPATCH_QUEUE_SERIAL);
    __block JLTidalSearchResults *merged = base;
    __block NSError *firstError = nil;
    for (JLTidalSearchKinds kind : kKindOrder) {
        if (!(kinds & kind)) continue;
        if (operation.isCancelled) break;
        dispatch_group_enter(group);
        JLTidalRequestHandle *request =
            [_api searchWithQuery:text kinds:kind limit:limit offset:offset
                       completion:^(JLTidalSearchResults *results, NSError *error) {
            dispatch_async(mergeQueue, ^{
                if (error) {
                    if (!firstError) firstError = error;
                } else {
                    merged = [merged resultsByMergingResults:results];
                }
                dispatch_group_leave(group);
            });
        }];
        [operation addChild:request];
    }
    dispatch_group_notify(group, mergeQueue, ^{
        if (firstError) {
            finish(nil, firstError);
        } else {
            finish(merged, nil);
        }
    });
}

@end
