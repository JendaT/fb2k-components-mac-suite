//
//  BiographyFetcher.h
//  foo_jl_biography_mac
//
//  core's BiographyLookup for the controller
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class BiographyData;

/// Completion handler for biography fetch operations
typedef void (^BiographyCompletion)(BiographyData * _Nullable data, NSError * _Nullable error);

/// Error domain for biography fetcher errors
extern NSString * const BiographyFetcherErrorDomain;

/// Error codes for biography fetch operations
typedef NS_ENUM(NSInteger, BiographyFetcherErrorCode) {
    BiographyFetcherErrorCodeUnknown = 0,
    BiographyFetcherErrorCodeCancelled = 1,
    BiographyFetcherErrorCodeArtistNotFound = 2,
    BiographyFetcherErrorCodeNetworkError = 3,
    BiographyFetcherErrorCodeOffline = 4,
};

/// One lookup at a time: a new one cancels the one before.
@interface BiographyFetcher : NSObject

+ (instancetype)shared;

/// @param ignoreCache If YES, the services are asked even if a fresh biography is kept
/// @param completion Called on the main thread, after this returns
- (void)fetchBiographyForArtist:(NSString *)artistName
                          force:(BOOL)ignoreCache
                     completion:(BiographyCompletion)completion;

- (void)cancelCurrentRequest;

@end

NS_ASSUME_NONNULL_END
