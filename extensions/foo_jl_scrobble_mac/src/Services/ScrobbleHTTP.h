//
//  ScrobbleHTTP.h
//  foo_jl_scrobble_mac
//
//  JSON over HTTP for services that take a token
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// `status` is 0 when there was no reply; `error` says why
typedef void (^ScrobbleHTTPCompletion)(NSInteger status, NSData *_Nullable body,
                                       NSDictionary *_Nullable headers, NSError *_Nullable error);

/// POST `json`, or GET when it is nil. Completes once, on the main thread.
/// Redirects are not followed: the token must not travel to another address.
void ScrobbleHTTPSend(NSString *url, NSString *_Nullable authorization,
                      NSDictionary *_Nullable json, ScrobbleHTTPCompletion completion);

/// Session that hands a redirect back as the reply instead of following it
NSURLSession *ScrobbleSessionWithoutRedirects(NSURLSessionConfiguration *config);

/// Message for a redirect reply; nil for any other status
NSString *_Nullable ScrobbleRedirectMessage(NSInteger status, NSDictionary *_Nullable headers);

NS_ASSUME_NONNULL_END
