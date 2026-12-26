//
//  TidalAPITesting.h
//  foo_jl_tidal_mac
//
//  Test seams of JLTidalAPI. Import only from Tests/: the component uses
//  +shared and never builds a client of its own.
//

#pragma once

#import "TidalAPI.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLTidalAPI (Testing)

/// A client whose requests go through `configuration`, e.g. one whose
/// protocolClasses hold an NSURLProtocol stub. Shares the process-wide
/// request gates with every other client.
- (instancetype)initWithSessionConfiguration:(NSURLSessionConfiguration *)configuration;

/// Any request, through the pipeline of all others.
- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                              completion:(JLTidalDataCompletion)completion;

/// Slots of the shared request gate (4) taken and not yet given back, across
/// all clients but source clients.
+ (NSInteger)requestSlotsInUse;

/// The same for the source gate (2), across all -sourceClient clients.
+ (NSInteger)sourceRequestSlotsInUse;

@end

NS_ASSUME_NONNULL_END
