//
//  BiographyRequest.h
//  foo_jl_biography_mac
//
//  Cancellation token for in-flight requests
//

#pragma once

#import <Foundation/Foundation.h>
#include "common/Executor.h"

NS_ASSUME_NONNULL_BEGIN

/// Create one per fetch operation to enable cooperative cancellation.
@interface BiographyRequest : NSObject

/// The artist name this request is for
@property (nonatomic, copy, readonly) NSString *artistName;

/// Whether this request has been cancelled
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithArtistName:(NSString *)artistName NS_DESIGNATED_INITIALIZER;

/// The same request for core. Every copy sees the cancelling.
- (jl::CancelToken)token;

/// Cancel this request. Safe to call multiple times.
- (void)cancel;

@end

NS_ASSUME_NONNULL_END
