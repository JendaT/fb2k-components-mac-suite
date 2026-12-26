//
//  SimPlaylistDropPayload.h
//  foo_simplaylist_mac
//
//  What a drop on a playlist view brings, read from its pasteboard and the parts of the source view a drag in this
//  process has, and the payload a drag from a playlist view carries for other readers. The view passes the source
//  view's parts and the Option state, so neither a view nor a keyboard is needed to read one. Moved from
//  SimPlaylistView.mm (B7). Which of it is taken, and what is printed: core/simplaylist/DropPlan.h.
//
//  AppKit only, no foobar2000 SDK. Unit tested in Tests/SimPlaylistDropPayloadTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// A drag from a playlist view: the archived payload (+dragDataWithSourcePlaylist:...). The queue manager and plorg
// hard-code this string.
extern NSPasteboardType const SimPlaylistPasteboardType;
// The TIDAL browser's rows: an archived dictionary whose "urls" are strings, in the order it chose. Read from item 0 by
// shared/jl_pasteboard.h's readLegacyTidal, until TIDAL writes the JL entity list (D219).
extern NSPasteboardType const TidalBrowserPasteboardType;
// foobar2000's native drag types (album list): one [path, subsong] pair, or an array of them.
extern NSPasteboardType const Fb2kLocationPasteboardType;
extern NSPasteboardType const Fb2kLocationsPasteboardType;

typedef NS_ENUM(NSInteger, SimPlaylistDropKind) {
    // Taken, with nothing to do: a payload with no capture and no paths, a file-URL or URL type with no URL on it, or a
    // string that isn't a URL of a supported scheme or has none that reads. The view still says it took the drop.
    SimPlaylistDropKindNothing,
    // A drag from a view of this process: the capture its drag start took, moved, or copied with Option held.
    SimPlaylistDropKindCapture,
    // A payload with no capture, another process's or one whose capture failed: its paths, copied.
    SimPlaylistDropKindPaths,
    // The TIDAL browser's URLs, in the order it gave them, or a JL entity list's locations, in its order, when not all of
    // them are on this Mac.
    SimPlaylistDropKindOrderedURLs,
    // Files and folders from Finder or a library, web URLs, or the URLs of a string.
    SimPlaylistDropKindURLs,
    // foobar2000 locations: paths, already in its form, and their subsongs: the album list's, or a JL entity list's in its
    // order when every one is on this Mac (file or mac-volume).
    SimPlaylistDropKindLocations,
    // Not taken, with notes to print: what the pasteboard had couldn't be read, and nothing after it in the priority
    // order could be either. The view says it didn't take the drop, as it does for nil.
    SimPlaylistDropKindRefused,
};

@interface SimPlaylistDropPayload : NSObject

// What a drop brings, in this priority order (D219): the capture; the JL entity list (shared/jl_pasteboard.h), as
// Locations when every location is on this Mac, otherwise as OrderedURLs (on to the next if none reads); the source view's
// payload, else the archived payload on the pasteboard; TIDAL's legacy rows, item 0's (on to the next if none reads);
// foobar2000 locations (on to the next if their shape is wrong); file URLs; web URLs; a string. localCapture and
// localDragData are the source view's, when the drag began in a playlist view of this process: the capture, never
// archived, and the payload it built. optionHeld is read only with a capture. nil when the pasteboard has none of these
// types and there's nothing to print: the view doesn't take the drop.
+ (nullable instancetype)payloadFromPasteboard:(NSPasteboard *)pasteboard
                                  localCapture:(nullable id)localCapture
                                 localDragData:(nullable NSDictionary *)localDragData
                                    optionHeld:(BOOL)optionHeld;

// The payload's shape, checked: the unarchived object if it is exactly {sourcePlaylist: NSNumber >= 0, sourceRef:
// NSString, indices: [NSNumber >= 0], paths: [NSString]}, every key optional but indices without sourcePlaylist, and no
// array longer than a million. Otherwise nil.
+ (nullable NSDictionary *)validatedInternalData:(nullable id)unarchived;

// The payload a drag of these playlist indices carries: sourcePlaylist, the host's number for the source playlist or -1;
// sourceRef, its identity as text, when there is one; indices, as given; paths, when there are any.
+ (NSDictionary *)dragDataWithSourcePlaylist:(NSInteger)sourcePlaylist
                                   sourceRef:(nullable NSString *)sourceRef
                                     indices:(NSIndexSet *)indices
                                       paths:(nullable NSArray<NSString *> *)paths;
// The same, with archivesIndices NO giving indices as an empty array and every other key as above (D220): a drag from a
// bound panel whose playlist isn't the active one (-[PlaylistCommands dragIndicesNameActivePlaylist]). plorg reads the
// indices against the active playlist and takes nothing from an empty array; the queue manager takes nothing either, until
// it reads sourceRef. YES is the four-argument form, byte for byte.
+ (NSDictionary *)dragDataWithSourcePlaylist:(NSInteger)sourcePlaylist
                                   sourceRef:(nullable NSString *)sourceRef
                                     indices:(NSIndexSet *)indices
                                       paths:(nullable NSArray<NSString *> *)paths
                             archivesIndices:(BOOL)archivesIndices;

// That payload archived for the pasteboard, under SimPlaylistPasteboardType. nil, with the error, if it doesn't archive.
+ (nullable NSData *)internalDataForDragData:(NSDictionary *)dragData error:(NSError *_Nullable *_Nullable)error;

// Whether a plain-text drop is a URL of a scheme a drop takes. Hover and drop ask the same.
+ (BOOL)isSupportedURLString:(nullable NSString *)string;

- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) SimPlaylistDropKind kind;
// Capture: the source view delegate's capture, opaque here. nil for any other kind.
@property (nonatomic, readonly, strong, nullable) id capture;
// Capture: YES moves, NO copies (Option held).
@property (nonatomic, readonly) BOOL move;
// Paths and Locations: the paths. Empty for any other kind.
@property (nonatomic, readonly, strong) NSArray<NSString *> *paths;
// Locations: each path's subsong, in the same order. Empty for any other kind.
@property (nonatomic, readonly, strong) NSArray<NSNumber *> *subsongs;
// OrderedURLs and URLs. Empty for any other kind.
@property (nonatomic, readonly, strong) NSArray<NSURL *> *urls;
// The console lines the read made, in order, for the receiver to print before it acts. A web URL's line carries its
// scheme only: a full URL may carry signed query parameters.
@property (nonatomic, readonly, strong) NSArray<NSString *> *notes;
// Lines for the receiver to print only with debug rendering on, after the notes.
@property (nonatomic, readonly, strong) NSArray<NSString *> *debugNotes;

@end

NS_ASSUME_NONNULL_END
