//
//  SVArtistPhotoResolver.h
//  foo_jl_shellvanced_mac
//
//  SDK-free artist photo decisions (SoundCloud, Spotify and Deezer), shared by the plug-in and the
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
/// Which service produced (or tried to produce) this outcome: "soundcloud", "spotify" or "deezer".
@property (copy) NSString *source;
/// SoundCloud only: Followed / Confirmed / Probable / Ambiguous / Unconfirmed / None (nil = no verdict, e.g. a
/// network failure). A profile can be found while the photo is a miss (default avatar).
@property (nullable, copy) NSString *scStatus;
@property (nullable, copy) NSString *scSlug;
@property long long scId;
@property long scFollowers;
@property NSUInteger scTitleHits, scCoArtistHits;
/// A SoundCloud bio's open.spotify.com/artist/<id> (only set when the profile is Followed/Confirmed).
@property (nullable, copy) NSString *spotifyId;
/// SoundCloud only: the profile banner (visuals[0].visual_url) of the chosen profile ("" / nil = none), and the
/// downloaded banner as JPEG (long side <= 2000 px, quality 0.85; nil when absent or the download failed).
@property (nullable, copy) NSString *scBannerURL;
@property (nullable, strong) NSData *bannerData;
/// SoundCloud id refresh only: the account no longer exists (HTTP 404).
@property BOOL scNotFound;
@end

/// Decodes and downscales (long side <= 512 px); nil when not an image.
NSImage *_Nullable SVDecodeImage(NSData *_Nullable data);
NSImage *SVDownscaledImage(NSImage *img);
/// Banner: decodes `data`, downscales so the long side is <= 2000 px, returns JPEG (quality 0.85); nil when not an image.
NSData *_Nullable SVBannerJPEGData(NSData *_Nullable data);

@interface SVArtistPhotoResolver : NSObject
+ (instancetype)shared;

/// Main thread. `completion` runs on the main queue.
- (void)resolveSpotify:(SVArtistEvidence *)evidence urgent:(BOOL)urgent
            completion:(void (^)(SVPhotoOutcome *outcome))completion;
- (void)resolveDeezer:(SVArtistEvidence *)evidence
           completion:(void (^)(SVPhotoOutcome *outcome))completion;

/// The user's SoundCloud profile URL ("" / nil = none: the followed-accounts step is skipped). Set before resolving.
@property (nullable, copy) NSString *soundCloudProfileURL;
/// SoundCloud-first decision (see SoundCloudMatchCore.h). Only artist names, the profile URL and numeric
/// SoundCloud ids are sent. Needs no credentials.
- (void)resolveSoundCloud:(SVArtistEvidence *)evidence
               completion:(void (^)(SVPhotoOutcome *outcome))completion;

/// Re-fetch an already-resolved artist through its stored SoundCloud id (one GET /users/{id}, never a search):
/// avatar (-t500x500 rules; kind SVPhotoReal when downloaded, data/image set) and banner (bannerData, scBannerURL).
/// outcome.scNotFound = deleted account. A transient failure has status != OK and changes nothing.
- (void)refreshSoundCloudId:(long long)userId completion:(void (^)(SVPhotoOutcome *outcome))completion;

/// Artist photo from Spotify's public oEmbed endpoint (open.spotify.com, no auth, not part of the Web API
/// budget) for a Spotify artist id taken from a confirmed SoundCloud bio. kind SVPhotoReal on success.
- (void)resolveSpotifyOEmbed:(NSString *)spotifyArtistId
                  completion:(void (^)(SVPhotoOutcome *outcome))completion;
@end

NS_ASSUME_NONNULL_END
