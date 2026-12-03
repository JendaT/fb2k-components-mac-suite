//
//  BCCredentials.h
//  Bandcamp Subsonic username and password in the macOS Keychain (service "foo_jl_bandcamp").
//  Values are never logged or written anywhere else. Thread-safe; reads are cached in memory.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BCCredentials : NSObject

+ (nullable NSString *)username;
+ (nullable NSString *)password;
+ (BOOL)isConfigured;
/// Bumped by every save and clear, so a running job can tell the login changed.
+ (NSUInteger)version;

/// Returns NO if the Keychain write failed.
+ (BOOL)saveUsername:(NSString *)username password:(NSString *)password;
/// Deletes both Keychain items. Returns NO if either could not be deleted.
+ (BOOL)clear;

@end

NS_ASSUME_NONNULL_END
