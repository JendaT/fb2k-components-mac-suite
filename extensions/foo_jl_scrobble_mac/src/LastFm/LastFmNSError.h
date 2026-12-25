//
//  LastFmNSError.h
//  foo_jl_scrobble_mac
//
//  NSError for the errors of the core
//

#pragma once

#import <Foundation/Foundation.h>

#include "Bridge.h"
#include "scrobble/ApiReply.h"

static NSString* _Nonnull const LastFmErrorDomain = @"com.foobar2000.foo_scrobble.lastfm";

/// nil without an error
static inline NSError* _Nullable LastFmNSError(const std::optional<jl::scrobble::ApiError>& error) {
    if (!error) return nil;
    NSErrorDomain domain = LastFmErrorDomain;
    switch (error->source) {
        case jl::scrobble::ApiError::Source::LastFm: break;
        case jl::scrobble::ApiError::Source::Network: domain = NSURLErrorDomain; break;
        case jl::scrobble::ApiError::Source::Reply:
        case jl::scrobble::ApiError::Source::Cancelled: domain = NSCocoaErrorDomain; break;
    }
    return [NSError errorWithDomain:domain code:(NSInteger)error->code userInfo:@{NSLocalizedDescriptionKey: jl::ns(error->message)}];
}
