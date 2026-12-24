//
//  ScrobbleConnectPrompt.h
//  foo_jl_scrobble_mac
//
//  Asks for what a service needs to connect: address, handle, token
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class ScrobbleAccount;

@interface ScrobbleConnectPrompt : NSObject
/// Asks again, with the reason, until connected or cancelled
+ (void)connect:(ScrobbleAccount *)account;

/// Asks what to do with unsent scrobbles, if there are any
+ (void)disconnect:(ScrobbleAccount *)account;
@end

NS_ASSUME_NONNULL_END
