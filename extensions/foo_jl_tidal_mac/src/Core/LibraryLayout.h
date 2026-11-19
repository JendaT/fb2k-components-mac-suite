//
//  LibraryLayout.h
//  foo_jl_tidal_mac
//
//  Pure path/naming logic for the personal "save to library" feature.
//  Builds paths matching the music.hq layout:
//
//    [Genre Collection]/Artist/Artist [YYYY] Title/01 - Track Title.flac
//    [Genre Collection]/[Releases]/Artist [YYYY] Title/...
//    [Genre Collection]/[Compilations]/VA [YYYY] Title/...
//
//  Foundation-only — no foobar2000 SDK — so it compiles standalone for
//  unit tests. All naming decisions live here; TidalLibrarySaver does I/O.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Slot names inside a genre collection.
extern NSString *const JLTidalLibraryReleasesSlot;      // "[Releases]"
extern NSString *const JLTidalLibraryCompilationsSlot;  // "[Compilations]"

@interface JLTidalLibraryLayout : NSObject

/// File-system-safe path component: replaces / : \ * ? " < > | and control
/// characters, collapses whitespace runs, trims leading/trailing whitespace
/// and trailing dots, caps length. nil/empty input yields "Unknown".
+ (NSString *)sanitizeComponent:(nullable NSString *)name;

/// "1997" from a release date (UTC), or nil when date is nil.
+ (nullable NSString *)yearStringFromDate:(nullable NSDate *)date;

/// YES for "Various Artists" / "VA" / "V.A." / "Various" (case-insensitive).
+ (BOOL)isVariousArtists:(nullable NSString *)albumArtist;

/// "Artist [YYYY] Title". Unknown year renders as "[0000]" so the canonical
/// shape (and sort order) is preserved. Label/cat# are omitted — the Tidal
/// API does not expose them.
+ (NSString *)releaseFolderNameForArtist:(nullable NSString *)artist
                                    year:(nullable NSString *)year
                                   title:(nullable NSString *)title;

/// "VA [YYYY] Title" for compilations.
+ (NSString *)compilationFolderNameForYear:(nullable NSString *)year
                                     title:(nullable NSString *)title;

/// The album folder's own name, with no slot or artist level above it:
/// "Artist [YYYY] Title", or "VA [YYYY] Title" for a compilation. Used when
/// the user picks the destination folder by hand ("Save to folder...").
+ (NSString *)albumFolderNameForArtist:(nullable NSString *)artist
                                  year:(nullable NSString *)year
                            albumTitle:(nullable NSString *)title
                         isCompilation:(BOOL)isCompilation;

/// Relative album path below a genre-collection folder, per the slot rules:
///   compilation           -> "[Compilations]/VA [YYYY] Title"
///   artistFolder non-nil  -> "<artistFolder>/Artist [YYYY] Title"
///   otherwise             -> "[Releases]/Artist [YYYY] Title"
/// artistFolder is the existing on-disk folder name (may differ in case
/// from the sanitized artist); promotion to a named artist folder is a
/// manual curation act, so this never invents one.
+ (NSString *)albumPathForArtist:(nullable NSString *)artist
                            year:(nullable NSString *)year
                      albumTitle:(nullable NSString *)title
                   isCompilation:(BOOL)isCompilation
                    artistFolder:(nullable NSString *)artistFolder;

/// "01 - Title.flac"; disc numbers >= 2 prefix the disc: "2-01 - Title.flac".
/// trackNumber <= 0 drops the numeric prefix entirely.
+ (NSString *)trackFileNameForNumber:(NSInteger)trackNumber
                          discNumber:(NSInteger)discNumber
                               title:(nullable NSString *)title
                           extension:(NSString *)extension;

/// Digits of the position prefix in a flat batch of `count` tracks: at
/// least 2, more for 100 tracks and up.
+ (NSUInteger)flatPositionWidthForCount:(NSUInteger)count;

/// "NN - Artist - Title.ext" for "Save to folder..." without album folders.
/// NN is the 1-based position in the batch, zero-padded to `width`, which
/// also keeps two tracks with the same artist and title apart. Artist and
/// title are sanitized like every other component, and the whole name is
/// capped like one.
+ (NSString *)flatFileNameForArtist:(nullable NSString *)artist
                              title:(nullable NSString *)title
                           position:(NSUInteger)position
                              width:(NSUInteger)width
                          extension:(NSString *)extension;

/// The hidden name a file is written under until it is complete:
/// "01 - Title.flac" -> ".01 - Title.part.flac". The leading dot keeps
/// Finder, intake (which skips dot-prefixed names) and folder watchers away
/// from a half-written file; the real extension stays last so ffmpeg still
/// picks its muxer from it. A name without an extension gets ".part".
+ (NSString *)partFileNameForFileName:(NSString *)fileName;

/// Genre-collection folder names ("[Ambient]", ...) from a root directory
/// listing: bracket-wrapped names excluding the slot folders, sorted.
+ (NSArray<NSString *> *)collectionNamesFromListing:(NSArray<NSString *> *)names;

/// Case-insensitive match of the (sanitized) artist against a collection
/// listing. Returns the actual on-disk folder name, or nil. Slot folders
/// ("[...]") never match.
+ (nullable NSString *)artistFolderInListing:(NSArray<NSString *> *)names
                                      artist:(nullable NSString *)artist;

/// ffmpeg argv (excluding the executable) for a lossless stream-copy remux
/// with tags: -y -i <in> -map_metadata -1 -vn -c:a copy -metadata k=v ... <out>.
/// Metadata keys are emitted in sorted order; entries with empty values are
/// dropped.
+ (NSArray<NSString *> *)ffmpegArgumentsForInput:(NSString *)inputPath
                                          output:(NSString *)outputPath
                                        metadata:(NSDictionary<NSString *, NSString *> *)metadata;

@end

NS_ASSUME_NONNULL_END
