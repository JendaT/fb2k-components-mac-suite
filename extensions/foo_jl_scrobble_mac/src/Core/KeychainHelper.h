//
//  KeychainHelper.h
//  foo_scrobble_mac
//
//  Secure storage for session keys and tokens in the macOS Keychain
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface KeychainHelper : NSObject

/// Save a password for an account
+ (BOOL)savePassword:(NSString *)password forAccount:(NSString *)account;

/// Load a password for an account
+ (nullable NSString *)loadPassword:(NSString *)account;

/// Delete a password for an account
+ (BOOL)deletePassword:(NSString *)account;

@end

NS_ASSUME_NONNULL_END
