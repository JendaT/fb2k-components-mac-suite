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
/// request gate with every other client.
- (instancetype)initWithSessionConfiguration:(NSURLSessionConfiguration *)configuration;

/// Request slots taken and not yet given back, across all clients.
+ (NSInteger)requestSlotsInUse;

@end

NS_ASSUME_NONNULL_END
