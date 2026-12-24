//
//  LastFmNSError.h
//  foo_jl_scrobble_mac
//
//  NSError for Last.fm API errors
//

#pragma once

#import <Foundation/Foundation.h>

#include "scrobble/LastFmErrors.h"

// Error domain for Last.fm errors
static NSString* const LastFmErrorDomain = @"com.foobar2000.foo_scrobble.lastfm";

// Create NSError from Last.fm error code and message
inline NSError* LastFmMakeError(jl::scrobble::LastFmErrorCode code, NSString* message) {
    NSDictionary* userInfo = @{
        NSLocalizedDescriptionKey: message ?: @"Unknown error"
    };
    return [NSError errorWithDomain:LastFmErrorDomain
                               code:code
                           userInfo:userInfo];
}
