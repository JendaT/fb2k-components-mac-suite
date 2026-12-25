//
//  LastFmClient.mm
//  foo_scrobble_mac
//
//  Last.fm API client implementation
//

#import "LastFmClient.h"
#import "../Services/ScrobbleHTTP.h"
#import "LastFmClient+Private.h"
#import "LastFmConstants.h"
#import "LastFmRequestBuilder.h"
#import "LastFmResponseParser.h"
#import "../Core/ScrobbleTrack.h"
#import "../Core/TopAlbum.h"
#import "../Core/RecentTrack.h"
#import "../Core/ScrobbleConfig.h"
#import "../Core/StreakWalker.h"

// Discovery state implementation; the pure walk lives in the walker
@implementation LastFmStreakDiscoveryState {
@public
    scrobble::StreakWalker walker;
}
@end

@interface LastFmClient ()
@property (nonatomic, strong) NSURLSession* urlSession;
@end

@implementation LastFmClient

#pragma mark - Singleton

+ (instancetype)shared {
    static LastFmClient* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LastFmClient alloc] initWithEndpoint:[LastFmEndpoint lastFm]];
    });
    return instance;
}

- (instancetype)initWithEndpoint:(LastFmEndpoint*)endpoint {
    self = [super init];
    if (self) {
        _endpoint = endpoint;
        NSURLSessionConfiguration* config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = LastFm::kRequestTimeout;
        config.timeoutIntervalForResource = LastFm::kRequestTimeout * 2;
        // Another server's address is typed by the user; a redirect would lose
        // the request body or carry the session key elsewhere
        _urlSession = endpoint.isLastFm ? [NSURLSession sessionWithConfiguration:config]
                                        : ScrobbleSessionWithoutRedirects(config);
        _activeDiscoveries = [NSMutableDictionary dictionary];
        _artistImageCache = [[NSCache alloc] init];
        _artistImageCache.countLimit = 200;
    }
    return self;
}

#pragma mark - Request Execution

- (void)executeSignedRequest:(NSDictionary<NSString*, NSString*>*)baseParams
                  completion:(void(^)(NSDictionary* _Nullable response, NSError* _Nullable error))completion {

    // Add common parameters
    NSMutableDictionary* params = [baseParams mutableCopy];
    params[@"api_key"] = _endpoint.apiKey;
    params[@"format"] = @"json";

    // Add signature
    NSString* signature = [LastFmRequestBuilder signatureForParameters:params
                                                                secret:_endpoint.apiSecret];
    params[@"api_sig"] = signature;

    // Build POST request
    NSURL* url = [NSURL URLWithString:_endpoint.apiURL];
    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [[LastFmRequestBuilder postBodyFromParameters:params]
                           dataUsingEncoding:NSUTF8StringEncoding];
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"foo_scrobble_mac/1.0" forHTTPHeaderField:@"User-Agent"];

    // Execute
    [[_urlSession dataTaskWithRequest:request
                    completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, error);
            });
            return;
        }

        // Parse JSON response
        NSDictionary* json = [NSJSONSerialization JSONObjectWithData:data
                                                             options:0
                                                               error:nil];
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? ((NSHTTPURLResponse*)response).statusCode : 200;
        if (![json isKindOfClass:[NSDictionary class]]) {
            NSString* message = ScrobbleRedirectMessage(status, ((NSHTTPURLResponse*)response).allHeaderFields);
            if (!message) message = status == 200 ? @"Unexpected reply from the server"
                                              : [NSString stringWithFormat:@"HTTP %ld", (long)status];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, LastFmMakeError(LastFmErrorOperationFailed, message));
            });
            return;
        }

        // Check for API error
        NSError* apiError = [LastFmResponseParser apiErrorFromResponse:json];
        if (apiError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, apiError);
            });
            return;
        }

        // An HTTP failure without an API error code is a server problem
        if (status < 200 || status > 299) {
            NSError* httpError = LastFmMakeError(LastFmErrorOperationFailed,
                [NSString stringWithFormat:@"HTTP %ld", (long)status]);
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, httpError);
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            completion(json, nil);
        });
    }] resume];
}

- (void)executeUnsignedGETRequest:(NSDictionary<NSString*, NSString*>*)baseParams
                       completion:(void(^)(NSDictionary* _Nullable response, NSError* _Nullable error))completion {
    // Build URL with query parameters (no signing needed for public API methods)
    NSMutableDictionary* params = [baseParams mutableCopy];
    params[@"api_key"] = _endpoint.apiKey;
    params[@"format"] = @"json";

    NSURLComponents* components = [NSURLComponents componentsWithString:_endpoint.apiURL];
    NSMutableArray* queryItems = [NSMutableArray array];
    for (NSString* key in params) {
        [queryItems addObject:[NSURLQueryItem queryItemWithName:key value:params[key]]];
    }
    components.queryItems = queryItems;

    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:components.URL];
    request.HTTPMethod = @"GET";
    [request setValue:@"foo_scrobble_mac/1.0" forHTTPHeaderField:@"User-Agent"];

    [[_urlSession dataTaskWithRequest:request
                    completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, error);
            });
            return;
        }

        NSError* jsonError = nil;
        NSDictionary* json = [NSJSONSerialization JSONObjectWithData:data
                                                             options:0
                                                               error:&jsonError];
        if (jsonError || ![json isKindOfClass:[NSDictionary class]]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, jsonError ?: [NSError errorWithDomain:LastFmErrorDomain
                                                                 code:LastFmErrorOperationFailed
                                                             userInfo:@{NSLocalizedDescriptionKey: @"Invalid response"}]);
            });
            return;
        }

        NSError* apiError = [LastFmResponseParser apiErrorFromResponse:json];
        if (apiError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, apiError);
            });
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            completion(json, nil);
        });
    }] resume];
}

#pragma mark - Authentication

- (void)requestAuthTokenWithCompletion:(LastFmTokenCompletion)completion {
    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetToken)
    };

    [self executeSignedRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(nil, error);
            return;
        }

        NSString* token = [LastFmResponseParser tokenFromResponse:response];
        if (token) {
            completion(token, nil);
        } else {
            completion(nil, LastFmMakeError(LastFmErrorOperationFailed, @"No token in response"));
        }
    }];
}

- (void)requestSessionWithToken:(NSString*)token
                     completion:(LastFmSessionCompletion)completion {
    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetSession),
        @"token": token
    };

    [self executeSignedRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(nil, error);
            return;
        }

        LastFmSession* session = [LastFmSession sessionFromResponse:response];
        if (session) {
            completion(session, nil);
        } else {
            completion(nil, LastFmMakeError(LastFmErrorOperationFailed, @"Invalid session response"));
        }
    }];
}

- (NSURL*)authorizationURLWithToken:(NSString*)token {
    NSString* urlString = [NSString stringWithFormat:@"%@?api_key=%@&token=%@",
                           _endpoint.authURL,
                           _endpoint.apiKey,
                           [LastFmRequestBuilder urlEncode:token]];
    return [NSURL URLWithString:urlString];
}

- (void)validateSessionWithCompletion:(LastFmValidationCompletion)completion {
    if (!_session || !_session.isValid) {
        completion(NO, nil, nil);
        return;
    }

    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetUserInfo),
        @"sk": _session.sessionKey
    };

    [self executeSignedRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            // Check if session is invalid
            if (error.code == LastFmErrorInvalidSessionKey ||
                error.code == LastFmErrorAuthenticationFailed) {
                completion(NO, nil, error);
            } else {
                // Other errors (network, etc) - don't invalidate session
                completion(YES, self.session.username, error);
            }
            return;
        }

        completion(YES, [LastFmResponseParser usernameFromUserInfoResponse:response], nil);
    }];
}

- (void)fetchUserInfoWithCompletion:(LastFmUserInfoCompletion)completion {
    if (!_session || !_session.isValid) {
        completion(nil, nil, LastFmMakeError(LastFmErrorAuthenticationFailed, @"Not authenticated"));
        return;
    }

    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetUserInfo),
        @"sk": _session.sessionKey
    };

    [self executeSignedRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(nil, nil, error);
            return;
        }

        completion([LastFmResponseParser usernameFromUserInfoResponse:response],
                   [LastFmResponseParser userImageURLFromUserInfoResponse:response],
                   nil);
    }];
}

#pragma mark - Recent Tracks

- (void)fetchRecentTracks:(NSString*)username
                    limit:(NSInteger)limit
               completion:(LastFmRecentTracksCompletion)completion {
    [self fetchRecentTracksPage:username from:0 to:0 page:1 limit:limit
                     completion:^(NSArray *trackDicts, NSInteger totalPages, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        NSMutableArray<RecentTrack *> *tracks = [NSMutableArray array];
        for (NSDictionary *dict in trackDicts) {
            RecentTrack *track = [RecentTrack trackFromDictionary:dict];
            if (track) {
                [tracks addObject:track];
            }
        }
        completion(tracks, nil);
    }];
}

#pragma mark - Artist Image Scraping

- (void)scrapeArtistImageURL:(NSString*)artistName
                  completion:(LastFmArtistImageCompletion)completion {

    if (!artistName || artistName.length == 0) {
        completion(nil, nil);
        return;
    }

    // Check cache first (using lowercase key for case-insensitive matching)
    NSString *cacheKey = [artistName lowercaseString];
    id cached = [_artistImageCache objectForKey:cacheKey];
    if (cached) {
        if ([cached isKindOfClass:[NSURL class]]) {
            completion((NSURL*)cached, nil);
        } else {
            // NSNull means we tried and found nothing
            completion(nil, nil);
        }
        return;
    }

    // Build artist page URL
    // URL encode the artist name for the path
    NSString *encodedArtist = [artistName stringByAddingPercentEncodingWithAllowedCharacters:
        [NSCharacterSet URLPathAllowedCharacterSet]];
    NSString *urlString = [NSString stringWithFormat:@"https://www.last.fm/music/%@", encodedArtist];
    NSURL *url = [NSURL URLWithString:urlString];

    if (!url) {
        [_artistImageCache setObject:[NSNull null] forKey:cacheKey];
        completion(nil, nil);
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"GET";
    [request setValue:@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)" forHTTPHeaderField:@"User-Agent"];
    request.timeoutInterval = 10.0;

    [[_urlSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data) {
            // Don't cache network errors - might be temporary
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, error);
            });
            return;
        }

        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!html) {
            [self->_artistImageCache setObject:[NSNull null] forKey:cacheKey];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, nil);
            });
            return;
        }

        // Look for header-new-background-image with background-image style
        // Pattern: class="header-new-background-image"... style="background-image: url(https://...)"
        NSURL *imageURL = nil;

        // Pre-compiled regex patterns (compiled once, reused)
        static NSArray<NSRegularExpression*> *regexPatterns = nil;
        static dispatch_once_t regexOnce;
        dispatch_once(&regexOnce, ^{
            NSArray *patternStrings = @[
                @"header-new-background-image[^>]*style=\"[^\"]*background-image:\\s*url\\(([^)]+)\\)",
                @"<meta[^>]+property=\"og:image\"[^>]+content=\"([^\"]+)\"",
                @"<meta[^>]+content=\"([^\"]+)\"[^>]+property=\"og:image\"",
                @"\"(https://lastfm\\.freetls\\.fastly\\.net/i/u/avatar[^\"]+)\"",
                @"\"(https://lastfm\\.freetls\\.fastly\\.net/i/u/ar0/[^\"]+)\""
            ];
            NSMutableArray *compiled = [NSMutableArray arrayWithCapacity:patternStrings.count];
            for (NSString *p in patternStrings) {
                NSRegularExpression *r = [NSRegularExpression regularExpressionWithPattern:p
                                                                                   options:NSRegularExpressionCaseInsensitive
                                                                                     error:nil];
                if (r) [compiled addObject:r];
            }
            regexPatterns = [compiled copy];
        });

        for (NSRegularExpression *regex in regexPatterns) {
            NSTextCheckingResult *match = [regex firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
            if (match && match.numberOfRanges > 1) {
                NSString *urlStr = [html substringWithRange:[match rangeAtIndex:1]];
                // Clean up URL (remove escapes, trim whitespace)
                urlStr = [urlStr stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                urlStr = [urlStr stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"];

                // Skip placeholder images
                if ([urlStr containsString:@"2a96cbd8b46e442fc41c2b86b821562f"]) {
                    continue;
                }

                // Upgrade to larger size if it's an avatar URL
                if ([urlStr containsString:@"avatar170s"]) {
                    urlStr = [urlStr stringByReplacingOccurrencesOfString:@"avatar170s" withString:@"avatar300s"];
                }

                imageURL = [NSURL URLWithString:urlStr];
                if (imageURL) {
                    NSLog(@"[LastFmClient] Scraped artist image for '%@': %@", artistName, urlStr);
                    break;
                }
            }
        }

        // Cache the result (or NSNull if not found)
        if (imageURL) {
            [self->_artistImageCache setObject:imageURL forKey:cacheKey];
        } else {
            [self->_artistImageCache setObject:[NSNull null] forKey:cacheKey];
            NSLog(@"[LastFmClient] No artist image found for '%@'", artistName);
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            completion(imageURL, nil);
        });
    }] resume];
}

#pragma mark - Scrobbling

- (void)sendNowPlaying:(ScrobbleTrack*)track
            completion:(LastFmNowPlayingCompletion)completion {
    if (!_session || !_session.isValid) {
        completion(NO, LastFmMakeError(LastFmErrorAuthenticationFailed, @"Not authenticated"));
        return;
    }

    if (!track || !track.isValid) {
        completion(NO, LastFmMakeError(LastFmErrorInvalidParameters, @"Invalid track"));
        return;
    }

    NSDictionary* params = [LastFmRequestBuilder nowPlayingParamsForTrack:track
                                                               sessionKey:_session.sessionKey];

    [self executeSignedRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(NO, error);
            return;
        }

        completion([LastFmResponseParser nowPlayingConfirmedInResponse:response], nil);
    }];
}

- (void)scrobbleTracks:(NSArray<ScrobbleTrack*>*)tracks
            completion:(LastFmScrobbleCompletion)completion {
    if (!_session || !_session.isValid) {
        completion(0, 0, LastFmMakeError(LastFmErrorAuthenticationFailed, @"Not authenticated"));
        return;
    }

    if (tracks.count == 0) {
        completion(0, 0, nil);
        return;
    }

    // Limit to max batch size
    NSArray* batch = tracks;
    if (batch.count > LastFm::kMaxScrobblesPerBatch) {
        batch = [tracks subarrayWithRange:NSMakeRange(0, LastFm::kMaxScrobblesPerBatch)];
    }

    NSDictionary* params = [LastFmRequestBuilder scrobbleParamsForTracks:batch
                                                              sessionKey:_session.sessionKey];

    [self executeSignedRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(0, 0, error);
            return;
        }

        NSInteger accepted = 0;
        NSInteger ignored = 0;
        if (![LastFmResponseParser scrobbleResponse:response accepted:&accepted ignored:&ignored]) {
            completion(0, 0, LastFmMakeError(LastFmErrorOperationFailed, @"Unexpected scrobble response"));
            return;
        }
        completion(accepted, ignored, nil);
    }];
}

#pragma mark - Statistics

- (void)fetchTopAlbums:(NSString*)username
                period:(NSString*)period
                 limit:(NSInteger)limit
            completion:(LastFmTopAlbumsCompletion)completion {

    if (!username || username.length == 0) {
        completion(nil, LastFmMakeError(LastFmErrorInvalidParameters, @"Username required"));
        return;
    }

    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetTopAlbums),
        @"user": username,
        @"period": period ?: @"7day",
        @"limit": [NSString stringWithFormat:@"%ld", (long)MIN(limit, 50)]
    };

    [self executeUnsignedGETRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(nil, error);
            return;
        }

        completion([LastFmResponseParser topItemsFromResponse:response
                                                      rootKey:@"topalbums"
                                                      itemKey:@"album"
                                                    asArtists:NO], nil);
    }];
}

- (void)fetchTopArtists:(NSString*)username
                 period:(NSString*)period
                  limit:(NSInteger)limit
             completion:(LastFmTopAlbumsCompletion)completion {

    if (!username || username.length == 0) {
        completion(nil, LastFmMakeError(LastFmErrorInvalidParameters, @"Username required"));
        return;
    }

    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetTopArtists),
        @"user": username,
        @"period": period ?: @"7day",
        @"limit": [NSString stringWithFormat:@"%ld", (long)MIN(limit, 50)]
    };

    [self executeUnsignedGETRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(nil, error);
            return;
        }

        completion([LastFmResponseParser topItemsFromResponse:response
                                                      rootKey:@"topartists"
                                                      itemKey:@"artist"
                                                    asArtists:YES], nil);
    }];
}

- (void)fetchTopTracks:(NSString*)username
                period:(NSString*)period
                 limit:(NSInteger)limit
            completion:(LastFmTopAlbumsCompletion)completion {

    if (!username || username.length == 0) {
        completion(nil, LastFmMakeError(LastFmErrorInvalidParameters, @"Username required"));
        return;
    }

    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetTopTracks),
        @"user": username,
        @"period": period ?: @"7day",
        @"limit": [NSString stringWithFormat:@"%ld", (long)MIN(limit, 50)]
    };

    [self executeUnsignedGETRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(nil, error);
            return;
        }

        completion([LastFmResponseParser topItemsFromResponse:response
                                                      rootKey:@"toptracks"
                                                      itemKey:@"track"
                                                    asArtists:NO], nil);
    }];
}

- (void)fetchRecentTracksCount:(NSString*)username
                          from:(NSTimeInterval)fromTimestamp
                    completion:(LastFmRecentTracksCountCompletion)completion {

    if (!username || username.length == 0) {
        completion(0, LastFmMakeError(LastFmErrorInvalidParameters, @"Username required"));
        return;
    }

    // Request just 1 track to get total count from pagination info
    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetRecentTracks),
        @"user": username,
        @"from": [NSString stringWithFormat:@"%.0f", fromTimestamp],
        @"limit": @"1"
    };

    [self executeUnsignedGETRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(0, error);
            return;
        }

        // Total count is in the @attr pagination info
        completion([LastFmResponseParser totalFromRecentTracksResponse:response], nil);
    }];
}

- (void)fetchAlbumInfo:(NSString*)artist
                 album:(NSString*)album
            completion:(LastFmAlbumInfoCompletion)completion {

    if (!artist || artist.length == 0 || !album || album.length == 0) {
        completion(nil, LastFmMakeError(LastFmErrorInvalidParameters, @"Artist and album required"));
        return;
    }

    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetAlbumInfo),
        @"artist": artist,
        @"album": album
    };

    [self executeUnsignedGETRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(nil, error);
            return;
        }

        completion([LastFmResponseParser albumImageURLFromAlbumInfoResponse:response], nil);
    }];
}

- (void)fetchTrackInfo:(NSString*)artist
                 track:(NSString*)track
            completion:(LastFmTrackInfoCompletion)completion {

    if (!artist || artist.length == 0 || !track || track.length == 0) {
        completion(nil, nil, LastFmMakeError(LastFmErrorInvalidParameters, @"Artist and track required"));
        return;
    }

    NSDictionary* params = @{
        @"method": @(LastFm::kMethodGetTrackInfo),
        @"artist": artist,
        @"track": track
    };

    [self executeUnsignedGETRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(nil, nil, error);
            return;
        }

        NSString* albumName = nil;
        NSURL* imageURL = nil;
        [LastFmResponseParser trackInfoFromResponse:response
                                          albumName:&albumName
                                           imageURL:&imageURL];
        completion(albumName, imageURL, nil);
    }];
}

#pragma mark - Streak Discovery

- (void)estimateDailyScrobbleRate:(NSString*)username
                       completion:(LastFmDailyRateCompletion)completion {
    if (!username || username.length == 0) {
        completion(-1.0, LastFmMakeError(LastFmErrorInvalidParameters, @"Username required"));
        return;
    }

    // Fetch scrobble count for last 7 days using existing method
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSDate *now = [NSDate date];
    NSDate *sevenDaysAgo = [calendar dateByAddingUnit:NSCalendarUnitDay value:-7 toDate:now options:0];
    NSTimeInterval fromTimestamp = [sevenDaysAgo timeIntervalSince1970];

    [self fetchRecentTracksCount:username from:fromTimestamp completion:^(NSInteger count, NSError* error) {
        if (error) {
            completion(-1.0, error);
            return;
        }

        CGFloat avgPerDay = (CGFloat)count / 7.0;
        completion(avgPerDay, nil);
    }];
}

- (void)fetchRecentTracksPage:(NSString*)username
                         from:(NSTimeInterval)fromTimestamp
                           to:(NSTimeInterval)toTimestamp
                         page:(NSInteger)page
                        limit:(NSInteger)limit
                   completion:(void(^)(NSArray* _Nullable tracks, NSInteger totalPages, NSError* _Nullable error))completion {

    if (!username || username.length == 0) {
        completion(nil, 0, LastFmMakeError(LastFmErrorInvalidParameters, @"Username required"));
        return;
    }

    NSMutableDictionary* params = [NSMutableDictionary dictionary];
    params[@"method"] = @(LastFm::kMethodGetRecentTracks);
    params[@"user"] = username;
    params[@"limit"] = [NSString stringWithFormat:@"%ld", (long)MIN(limit, 200)];
    params[@"page"] = [NSString stringWithFormat:@"%ld", (long)page];

    if (fromTimestamp > 0) {
        params[@"from"] = [NSString stringWithFormat:@"%.0f", fromTimestamp];
    }
    if (toTimestamp > 0) {
        params[@"to"] = [NSString stringWithFormat:@"%.0f", toTimestamp];
    }

    [self executeUnsignedGETRequest:params completion:^(NSDictionary* response, NSError* error) {
        if (error) {
            completion(nil, 0, error);
            return;
        }

        completion([LastFmResponseParser recentTrackDictsFromResponse:response],
                   [LastFmResponseParser totalPagesFromRecentTracksResponse:response],
                   nil);
    }];
}

- (void)checkDayHasScrobbles:(NSString*)username
                        date:(NSDate*)date
                  completion:(void(^)(BOOL hasScrobbles, NSError* _Nullable error))completion {

    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSDate *dayStart = [calendar startOfDayForDate:date];
    NSDate *dayEnd = [calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:dayStart options:0];

    NSTimeInterval fromTimestamp = [dayStart timeIntervalSince1970];
    NSTimeInterval toTimestamp = [dayEnd timeIntervalSince1970];

    // Request just 1 track to check if any exist
    [self fetchRecentTracksPage:username from:fromTimestamp to:toTimestamp page:1 limit:1
                     completion:^(NSArray* tracks, NSInteger totalPages, NSError* error) {
        if (error) {
            completion(NO, error);
            return;
        }

        // Ignore "now playing" entries (no timestamp)
        completion([LastFmResponseParser containsActualScrobbles:tracks], nil);
    }];
}

- (NSUUID*)startStreakDiscovery:(NSString*)username
                       progress:(LastFmStreakProgressBlock _Nullable)progress
                     completion:(LastFmStreakCompletion)completion {

    NSUUID *token = [NSUUID UUID];

    // Create discovery state
    LastFmStreakDiscoveryState *state = [[LastFmStreakDiscoveryState alloc] init];
    state.username = username;
    state.token = token;
    state.cancelled = NO;
    state.useBatchStrategy = YES;  // Will be determined after sampling
    state.estimatedDailyRate = 0;
    state.progressBlock = progress;
    state.completionBlock = completion;

    _activeDiscoveries[token] = state;

    // Start by estimating daily rate to choose strategy
    [self estimateDailyScrobbleRate:username completion:^(CGFloat avgPerDay, NSError* error) {
        if (state.cancelled) {
            [self handleStreakDiscoveryCancelled:state];
            return;
        }

        if (error) {
            // If sampling fails, default to batch strategy and continue
            state.estimatedDailyRate = 50;  // Assume moderate user
            state.useBatchStrategy = YES;
        } else {
            state.estimatedDailyRate = avgPerDay;
            // Use batch strategy for light users (<100/day), daily queries for heavy users
            state.useBatchStrategy = (avgPerDay < 100);
        }

        // Check if scrobbled today
        NSDate *today = [NSDate date];
        [self checkDayHasScrobbles:username date:today completion:^(BOOL hasScrobbles, NSError* error) {
            if (state.cancelled) {
                [self handleStreakDiscoveryCancelled:state];
                return;
            }

            // If scrobbled today, streak includes today. Otherwise we start from yesterday.
            state->walker.begin(hasScrobbles);

            // Report initial progress
            if (state.progressBlock) {
                state.progressBlock(state->walker.currentStreak(), NO, state->walker.daysChecked());
            }

            // Schedule first discovery request with rate limiting
            [self scheduleNextRequest:state];
        }];
    }];

    return token;
}

- (void)cancelStreakDiscovery:(NSUUID* _Nullable)token {
    if (!token) return;

    LastFmStreakDiscoveryState *state = _activeDiscoveries[token];
    if (!state || state.cancelled) return;

    state.cancelled = YES;
    [self handleStreakDiscoveryCancelled:state];
}

- (void)handleStreakDiscoveryCancelled:(LastFmStreakDiscoveryState*)state {
    // Remove from active discoveries
    [_activeDiscoveries removeObjectForKey:state.token];

    // Guard against double-fire: nil out the completion after first call
    LastFmStreakCompletion completion = state.completionBlock;
    state.completionBlock = nil;
    state.progressBlock = nil;

    if (!completion) return;

    NSError *cancelError = [NSError errorWithDomain:NSCocoaErrorDomain
                                               code:NSUserCancelledError
                                           userInfo:@{NSLocalizedDescriptionKey: @"Streak discovery cancelled"}];

    dispatch_async(dispatch_get_main_queue(), ^{
        completion(state->walker.currentStreak(), state->walker.scrobbledToday(),
                   NO, [NSDate date], cancelError);
    });
}

- (void)scheduleNextRequest:(LastFmStreakDiscoveryState*)state {
    if (state.cancelled) {
        [self handleStreakDiscoveryCancelled:state];
        return;
    }

    // Rate limiting: wait configured interval between requests
    NSTimeInterval interval = scrobble_config::getStreakRequestInterval();

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(interval * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (state.cancelled) {
            [self handleStreakDiscoveryCancelled:state];
            return;
        }
        [self continueStreakDiscovery:state];
    });
}

- (void)continueStreakDiscovery:(LastFmStreakDiscoveryState*)state {
    if (state.cancelled) {
        [self handleStreakDiscoveryCancelled:state];
        return;
    }

    // The walker decides which day to check; this method only does I/O
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSDate *today = [NSDate date];
    NSDate *dayToCheck = [calendar dateByAddingUnit:NSCalendarUnitDay
                                              value:-(NSInteger)state->walker.daysBack()
                                             toDate:today
                                            options:0];

    [self checkDayHasScrobbles:state.username date:dayToCheck completion:^(BOOL hasScrobbles, NSError* error) {
        if (state.cancelled) {
            [self handleStreakDiscoveryCancelled:state];
            return;
        }

        if (error) {
            switch (state->walker.onDayError()) {
                case scrobble::StreakWalker::Action::Exhausted:
                    // Max retries reached - complete with partial results
                    [self completeStreakDiscovery:state complete:NO error:error];
                    return;

                default: {
                    // Retry same day with exponential backoff (2s, 4s)
                    NSTimeInterval backoff = state->walker.retryDelay();
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(backoff * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        [self continueStreakDiscovery:state];
                    });
                    return;
                }
            }
        }

        switch (state->walker.onDayResult(hasScrobbles)) {
            case scrobble::StreakWalker::Action::CheckDay: {
                // Day had scrobbles - streak extended, keep walking
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (state.progressBlock) {
                        state.progressBlock(state->walker.currentStreak(), NO,
                                            state->walker.daysChecked());
                    }
                });
                [self scheduleNextRequest:state];
                return;
            }

            default:
                // Gap found - streak is complete
                [self completeStreakDiscovery:state complete:YES error:nil];
                return;
        }
    }];
}

- (void)completeStreakDiscovery:(LastFmStreakDiscoveryState*)state
                       complete:(BOOL)isComplete
                          error:(NSError* _Nullable)error {
    // Remove from active discoveries
    [_activeDiscoveries removeObjectForKey:state.token];

    NSDate *calculatedAt = [NSDate date];

    dispatch_async(dispatch_get_main_queue(), ^{
        // Final progress callback
        if (state.progressBlock) {
            state.progressBlock(state->walker.currentStreak(), YES, state->walker.daysChecked());
        }

        // Completion callback
        if (state.completionBlock) {
            state.completionBlock(state->walker.currentStreak(), state->walker.scrobbledToday(),
                                  isComplete, calculatedAt, error);
        }
    });
}

#pragma mark - Lifecycle

- (void)cancelAllRequests {
    // Cancel all active streak discoveries
    for (NSUUID *token in [_activeDiscoveries allKeys]) {
        [self cancelStreakDiscovery:token];
    }

    [_urlSession invalidateAndCancel];

    // Recreate session
    NSURLSessionConfiguration* config = [NSURLSessionConfiguration defaultSessionConfiguration];
    config.timeoutIntervalForRequest = LastFm::kRequestTimeout;
    config.timeoutIntervalForResource = LastFm::kRequestTimeout * 2;
    _urlSession = [NSURLSession sessionWithConfiguration:config];
}

@end
