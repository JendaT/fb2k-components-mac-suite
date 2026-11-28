//
//  SVArtistPhotoResolver.h
//  foo_jl_shellvanced_mac
//
//  SDK-free artist photo decisions (Spotify and Deezer), shared by the plug-in and the
//  Tools/photo-check command-line tool. Takes the library evidence as plain data, talks to the clients,
//  and returns an outcome with a human-readable decision trace. Never import fb2k_sdk.h here.
//  Objective-C++ header: import from .mm only.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SVSpotifyClient.h"

NS_ASSUME_NONNULL_BEGIN

/// What the user's library knows about one artist (raw strings; cleaning happens in the resolver).
@interface SVArtistEvidence : NSObject
@property (copy) NSString *name;
@property (copy) NSArray<NSString *> *albumTitles;
@property (copy) NSArray<NSString *> *userTitles;     // albums + tracks
@property (copy) NSArray<NSString *> *coArtistKeys;
@property (copy) NSArray<NSString *> *collabStrings;
+ (nullable instancetype)evidenceFromDictionary:(NSDictionary *)dict;
- (NSDictionary *)dictionary;
@end

typedef NS_ENUM(NSInteger, SVPhotoKind) { SVPhotoNone, SVPhotoReal, SVPhotoCoverLike };

@interface SVPhotoOutcome : NSObject
@property SVPhotoKind kind;
@property (nullable, strong) NSData *data;
@property (nullable, strong) NSImage *image;
/// The service answered and there is no acceptable photo: safe to cache as a miss.
@property BOOL verifiedMiss;
/// Spotify: the client status (SVSpotifyStatusUnavailable = skipped). Deezer: OK or Failed.
@property SVSpotifyStatus status;
/// One human-readable line per decision step. Never contains credentials.
@property (strong) NSMutableArray<NSString *> *trace;
@end

/// Decodes and downscales (long side <= 512 px); nil when not an image.
NSImage *_Nullable SVDecodeImage(NSData *_Nullable data);
NSImage *SVDownscaledImage(NSImage *img);

@interface SVArtistPhotoResolver : NSObject
+ (instancetype)shared;

/// Main thread. `completion` runs on the main queue.
- (void)resolveSpotify:(SVArtistEvidence *)evidence urgent:(BOOL)urgent
            completion:(void (^)(SVPhotoOutcome *outcome))completion;
- (void)resolveDeezer:(SVArtistEvidence *)evidence
           completion:(void (^)(SVPhotoOutcome *outcome))completion;
@end

NS_ASSUME_NONNULL_END
