//
//  RemoteArtworkTypes.h
//  foo_jl_album_art_mac
//
//  Type definitions for remote artwork fetching
//  Separated from local ArtworkType to avoid conflicts
//
//  The Objective-C names of album_art/RemoteArtwork.h's types. Foundation-only:
//  keep free of SDK imports so the remote-search Core compiles standalone for
//  unit tests.
//

#pragma once

#import <Foundation/Foundation.h>
#include "Bridge.h"
#include "album_art/RemoteArtwork.h"

NS_ASSUME_NONNULL_BEGIN

#pragma mark - Remote Artwork Type Enum

/// Artwork types returned from remote sources
typedef NS_ENUM(NSInteger, RemoteArtworkType) {
    RemoteArtworkTypeFront = 0,
    RemoteArtworkTypeBack,
    RemoteArtworkTypeDisc,
    RemoteArtworkTypeIcon,
    RemoteArtworkTypeArtist,
    RemoteArtworkTypeBooklet,   // Extended - not in local SDK enum
    RemoteArtworkTypeOther
};

static inline jl::album_art::RemoteType CoreRemoteType(RemoteArtworkType type) {
    return static_cast<jl::album_art::RemoteType>(type);
}
static_assert(RemoteArtworkTypeFront == (NSInteger)jl::album_art::RemoteType::Front &&
              RemoteArtworkTypeOther == (NSInteger)jl::album_art::RemoteType::Other);

/// Get short name for remote artwork type (for filter buttons)
static inline NSString *RemoteArtworkTypeName(RemoteArtworkType type) {
    return jl::ns(jl::album_art::remoteTypeName(CoreRemoteType(type)));
}

/// Get display name for remote artwork type (full name for info labels)
static inline NSString *RemoteArtworkTypeDisplayName(RemoteArtworkType type) {
    return jl::ns(jl::album_art::remoteTypeDisplayName(CoreRemoteType(type)));
}

/// Get short name for filenames (front.jpg, back.jpg, etc.)
static inline NSString *RemoteArtworkTypeFilename(RemoteArtworkType type) {
    return jl::ns(jl::album_art::remoteTypeFileName(CoreRemoteType(type)));
}

#pragma mark - Error Domain

/// Error domain for artwork fetch operations
extern NSString *const ArtworkFetchErrorDomain;

/// Error codes for artwork fetch operations
typedef NS_ENUM(NSInteger, ArtworkFetchError) {
    // Network errors (1xxx)
    ArtworkFetchErrorNetworkUnavailable = (NSInteger)jl::album_art::ArtworkError::NetworkUnavailable,
    ArtworkFetchErrorTimeout = (NSInteger)jl::album_art::ArtworkError::Timeout,
    ArtworkFetchErrorAPIError = (NSInteger)jl::album_art::ArtworkError::ApiError,
    ArtworkFetchErrorRateLimited = (NSInteger)jl::album_art::ArtworkError::RateLimited,
    ArtworkFetchErrorNoResults = (NSInteger)jl::album_art::ArtworkError::NoResults,
    ArtworkFetchErrorInvalidMetadata = (NSInteger)jl::album_art::ArtworkError::InvalidMetadata,

    // Save errors (2xxx)
    ArtworkFetchErrorSaveFailed = (NSInteger)jl::album_art::ArtworkError::SaveFailed,
    ArtworkFetchErrorFileReadOnly = (NSInteger)jl::album_art::ArtworkError::FileReadOnly,
    ArtworkFetchErrorEmbedFailed = (NSInteger)jl::album_art::ArtworkError::EmbedFailed,
    ArtworkFetchErrorImageTooLarge = (NSInteger)jl::album_art::ArtworkError::ImageTooLarge,
};

NS_ASSUME_NONNULL_END
