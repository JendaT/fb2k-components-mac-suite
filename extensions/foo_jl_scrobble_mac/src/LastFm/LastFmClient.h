//
//  LastFmClient.h
//  foo_scrobble_mac
//
//  Last.fm's statistics for the widget: the core's calls with Foundation types
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class TopAlbum;
@class RecentTrack;

/// Completion handler for top albums request
typedef void (^LastFmTopAlbumsCompletion)(NSArray* _Nullable albums, NSError* _Nullable error);

/// Completion handler for recent tracks count request
typedef void (^LastFmRecentTracksCountCompletion)(NSInteger count, NSError* _Nullable error);

/// Progress callback for streak discovery
/// @param currentStreak Current known streak length
/// @param isComplete YES when discovery finished (gap found or cancelled)
/// @param daysChecked Number of days checked so far
typedef void (^LastFmStreakProgressBlock)(NSInteger currentStreak, BOOL isComplete, NSInteger daysChecked);

/// Completion handler for streak calculation
/// @param streakDays Final streak length (0 if no streak)
/// @param scrobbledToday YES if user has scrobbled today
/// @param isComplete YES if discovery finished (gap found), NO if cancelled/error
/// @param calculatedAt Timestamp when streak was calculated
/// @param error Error if calculation failed
typedef void (^LastFmStreakCompletion)(NSInteger streakDays, BOOL scrobbledToday, BOOL isComplete,
                                        NSDate* _Nullable calculatedAt, NSError* _Nullable error);


@interface LastFmClient : NSObject

/// Shared client instance
+ (instancetype)shared;

#pragma mark - Statistics

/// Fetch top albums for a user
- (void)fetchTopAlbums:(NSString*)username
                period:(NSString*)period
                 limit:(NSInteger)limit
            completion:(LastFmTopAlbumsCompletion)completion;

/// Fetch top artists for a user
- (void)fetchTopArtists:(NSString*)username
                 period:(NSString*)period
                  limit:(NSInteger)limit
             completion:(LastFmTopAlbumsCompletion)completion;

/// Fetch top tracks for a user
- (void)fetchTopTracks:(NSString*)username
                period:(NSString*)period
                 limit:(NSInteger)limit
            completion:(LastFmTopAlbumsCompletion)completion;

/// Fetch count of recent tracks since a timestamp
- (void)fetchRecentTracksCount:(NSString*)username
                          from:(NSTimeInterval)fromTimestamp
                    completion:(LastFmRecentTracksCountCompletion)completion;

/// Completion handler for track info request (returns album name and image URL)
typedef void (^LastFmTrackInfoCompletion)(NSString* _Nullable albumName, NSURL* _Nullable imageURL, NSError* _Nullable error);

/// Fetch track info including album name and image URL
/// @param artist Artist name
/// @param track Track name
/// @param completion Called with album name and image URL (may be nil)
- (void)fetchTrackInfo:(NSString*)artist
                 track:(NSString*)track
            completion:(LastFmTrackInfoCompletion)completion;

#pragma mark - Recent Tracks

/// Completion handler for recent tracks request
typedef void (^LastFmRecentTracksCompletion)(NSArray<RecentTrack *>* _Nullable tracks, NSError* _Nullable error);

/// Fetch recent tracks for a user
/// @param username Last.fm username
/// @param limit Number of tracks to fetch (max 200)
/// @param completion Called with parsed RecentTrack objects
- (void)fetchRecentTracks:(NSString*)username
                    limit:(NSInteger)limit
               completion:(LastFmRecentTracksCompletion)completion;

#pragma mark - Artist Image Scraping

/// Completion handler for artist image URL scraping
/// @param imageURL The scraped image URL, or nil if not found
/// @param error Error if scraping failed
typedef void (^LastFmArtistImageCompletion)(NSURL* _Nullable imageURL, NSError* _Nullable error);

/// Scrape artist image URL from Last.fm website (API doesn't provide this)
/// Results are cached to avoid repeated scraping.
/// @param artistName The artist name to look up
/// @param completion Called with the image URL or nil
- (void)scrapeArtistImageURL:(NSString*)artistName
                  completion:(LastFmArtistImageCompletion)completion;

#pragma mark - Streak Discovery

/// Start streak discovery (long-running background operation)
/// @param username Last.fm username
/// @param progress Called periodically with discovery progress (can be nil). The last one says complete, also after an error.
/// @param completion Called when discovery completes or is cancelled
/// @return NSUUID token for cancellation
/// @note Progress and completion blocks are always called on the main thread.
- (NSUUID*)startStreakDiscovery:(NSString*)username
                       progress:(LastFmStreakProgressBlock _Nullable)progress
                     completion:(LastFmStreakCompletion)completion;

/// Cancel an in-progress streak discovery
/// @param token The NSUUID returned by startStreakDiscovery. No-op if nil or already cancelled.
/// @note On cancellation, completion block is called with isComplete=NO and error set to
///       NSCocoaErrorDomain/NSUserCancelledError. If already completed, completion is not called again.
- (void)cancelStreakDiscovery:(NSUUID* _Nullable)token;

@end

NS_ASSUME_NONNULL_END
