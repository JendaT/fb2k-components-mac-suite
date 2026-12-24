//
//  PlaylistOrganizerController.mm
//  foo_plorg_mac
//

#import "PlaylistOrganizerController.h"
#import "LinkPickerController.h"
#import "LinkReviewController.h"
#import "PlorgNameCellView.h"
#import "PlorgOutlineView.h"
#import "PathMappingWindowController.h"
#import "StrawberryImportPreviewController.h"
#import "../Core/TreeModel.h"
#import "../Core/TreeNode.h"
#import "../Core/PlorgTreeYamlCodec.h"
#import "../Core/PlorgPathCodec.h"
#import "../Core/PlorgVolumeSyncLogic.h"
#import "../Core/ConfigHelper.h"
#import "../Integration/LinkService.h"
#import "../Integration/PlorgLinkPaths.h"
#import <objc/runtime.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <sqlite3.h>

// For playlist_manager access
#include "../fb2k_sdk.h"
#include "../../../../shared/jl_pasteboard.h"

static const char *kTreeNodeKey = "treeNode";

// Pasteboard type constants
static NSPasteboardType const PlorgNodePasteboardType = @"com.foobar2000.plorg.node";
static NSPasteboardType const SimPlaylistPasteboardType = @"com.foobar2000.simplaylist.rows";

// Hover delay for drag-expand (matches Finder behavior)
static const NSTimeInterval kHoverExpandDelay = 1.0;

// [plorg drop log] begin (temporary, revert before merge)
// What a drag brings, to find out why SimPlaylist's search results don't drop. Types only, no data and no
// location: reading types runs no file promise. In foobar2000's console and the system log.
static BOOL g_dropLogValidated = NO;
static void PlorgDropLog(NSString *line) {
    FB2K_console_formatter() << "[Plorg drop log] " << line.UTF8String;
    NSLog(@"[Plorg drop log] %@", line);
}
static NSString *PlorgDropLogTypes(id<NSDraggingInfo> info) {
    NSPasteboard *pb = info.draggingPasteboard;
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    for (NSPasteboardItem *item in pb.pasteboardItems) [items addObject:[item.types componentsJoinedByString:@","]];
    return [NSString stringWithFormat:@"mask=%lu types=[%@] items=%lu [%@]", (unsigned long)info.draggingSourceOperationMask,
                                      [pb.types componentsJoinedByString:@","], (unsigned long)items.count,
                                      [items componentsJoinedByString:@" | "]];
}
// [plorg drop log] end

#pragma mark - Tree Lines Row View

@interface PlorgTreeLinesRowView : NSTableRowView
@property (nonatomic, weak) NSOutlineView *outlineView;
@property (nonatomic, weak) id item;
@end

@implementation PlorgTreeLinesRowView

- (void)drawBackgroundInRect:(NSRect)dirtyRect {
    [super drawBackgroundInRect:dirtyRect];
    [self drawTreeLinesInRect:dirtyRect];
}

- (void)drawTreeLinesInRect:(NSRect)dirtyRect {
    if (!self.outlineView || !self.item) return;

    // Use a medium gray that's visible on both light and dark backgrounds
    NSColor *lineColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    [lineColor setStroke];

    CGFloat rowHeight = self.bounds.size.height;
    CGFloat midY = rowHeight / 2.0;

    NSInteger row = [self.outlineView rowForItem:self.item];
    if (row < 0) return;

    NSInteger level = [self.outlineView levelForItem:self.item];
    if (level < 0) return;

    // Measured values: disclosure triangle is ~16px wide, centered in its column
    // The outline view positions disclosures based on level * indentationPerLevel
    // But the actual visual layout has additional offsets from the name column

    // Get the cell frame as our ONLY reference point
    NSInteger nameColumnIndex = [self.outlineView columnWithIdentifier:@"NameColumn"];
    if (nameColumnIndex == NSNotFound) nameColumnIndex = 0;
    NSRect cellFrame = [self.outlineView frameOfCellAtColumn:nameColumnIndex row:row];
    NSRect cellInRowView = [self convertRect:cellFrame fromView:self.outlineView];
    CGFloat textStartX = NSMinX(cellInRowView);

    CGFloat indentWidth = self.outlineView.indentationPerLevel;

    // Parent's disclosure triangle center is to the LEFT of our cell by:
    // one indentation level + half the disclosure width (~7px)
    // The disclosure triangle tip points down at its center
    CGFloat parentDisclosureCenterX = textStartX - indentWidth - 7.0;

    // Draw horizontal line from parent's disclosure center to just before text
    if (level > 0) {
        CGFloat horizontalEndX = textStartX - 6;

        NSBezierPath *horizontalLine = [NSBezierPath bezierPath];
        [horizontalLine moveToPoint:NSMakePoint(parentDisclosureCenterX, midY)];
        [horizontalLine lineToPoint:NSMakePoint(horizontalEndX, midY)];
        [horizontalLine setLineWidth:1.0];
        [horizontalLine stroke];
    }

    // Draw vertical lines for each ancestor level
    id currentItem = self.item;
    for (NSInteger l = level; l > 0; l--) {
        id parentItem = [self.outlineView parentForItem:currentItem];
        if (!parentItem) break;

        // Vertical line at ancestor's disclosure center
        // Each ancestor level is one more indentWidth to the left
        CGFloat ancestorOffset = (level - l + 1) * indentWidth + 7.0;
        CGFloat verticalX = textStartX - ancestorOffset;

        // Check if this item is the last child of its parent
        NSInteger childIndex = [self indexOfItem:currentItem inParent:parentItem];
        NSInteger siblingCount = [self.outlineView numberOfChildrenOfItem:parentItem];
        BOOL isLastChild = (childIndex == siblingCount - 1);

        // For the immediate parent level, draw vertical line
        if (l == level) {
            NSBezierPath *verticalLine = [NSBezierPath bezierPath];
            [verticalLine moveToPoint:NSMakePoint(verticalX, 0)];
            // If last child, only draw to mid-point; otherwise draw full height
            CGFloat endY = isLastChild ? midY : rowHeight;
            [verticalLine lineToPoint:NSMakePoint(verticalX, endY)];
            [verticalLine setLineWidth:1.0];
            [verticalLine stroke];
        } else {
            // For ancestor levels, check if the ancestor has more siblings below
            // We need to draw a full vertical line if there are more items at that level
            id ancestorItem = currentItem;
            for (NSInteger i = level; i > l; i--) {
                ancestorItem = [self.outlineView parentForItem:ancestorItem];
            }
            if (ancestorItem) {
                id ancestorParent = [self.outlineView parentForItem:ancestorItem];
                NSInteger ancestorIndex = [self indexOfItem:ancestorItem inParent:ancestorParent];
                NSInteger ancestorSiblings = [self.outlineView numberOfChildrenOfItem:ancestorParent];
                BOOL ancestorIsLast = (ancestorIndex == ancestorSiblings - 1);

                if (!ancestorIsLast) {
                    // Draw full vertical line for this ancestor level
                    NSBezierPath *verticalLine = [NSBezierPath bezierPath];
                    [verticalLine moveToPoint:NSMakePoint(verticalX, 0)];
                    [verticalLine lineToPoint:NSMakePoint(verticalX, rowHeight)];
                    [verticalLine setLineWidth:1.0];
                    [verticalLine stroke];
                }
            }
        }

        currentItem = parentItem;
    }
}

- (NSInteger)indexOfItem:(id)item inParent:(id)parent {
    NSInteger count = [self.outlineView numberOfChildrenOfItem:parent];
    for (NSInteger i = 0; i < count; i++) {
        if ([self.outlineView child:i ofItem:parent] == item) {
            return i;
        }
    }
    return 0;
}

@end

// Import statistics tracker for summary report
@interface PlorgImportStats : NSObject
@property (nonatomic, assign) NSInteger totalPlaylists;
@property (nonatomic, assign) NSInteger totalTracksQueued;
@property (nonatomic, assign) NSInteger totalTracksFound;
@property (nonatomic, assign) NSInteger totalTracksMissing;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *missingByPlaylist;
@property (nonatomic, assign) NSInteger pendingImports;
@property (nonatomic, assign) BOOL summaryShown;
+ (instancetype)shared;
- (void)reset;
- (void)showSummary;
@end

@implementation PlorgImportStats
+ (instancetype)shared {
    static PlorgImportStats *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PlorgImportStats alloc] init];
        instance.missingByPlaylist = [NSMutableDictionary dictionary];
    });
    return instance;
}

- (void)reset {
    self.totalPlaylists = 0;
    self.totalTracksQueued = 0;
    self.totalTracksFound = 0;
    self.totalTracksMissing = 0;
    self.pendingImports = 0;
    self.summaryShown = NO;
    [self.missingByPlaylist removeAllObjects];
}

- (void)showSummary {
    if (self.summaryShown) return;
    self.summaryShown = YES;

    dispatch_async(dispatch_get_main_queue(), ^{
        // Build summary message
        NSMutableString *summary = [NSMutableString string];
        [summary appendFormat:@"Playlists processed: %ld\n", (long)self.totalPlaylists];
        [summary appendFormat:@"Tracks added: %ld\n", (long)self.totalTracksQueued];
        [summary appendFormat:@"Tracks found on disk: %ld\n", (long)self.totalTracksFound];
        [summary appendFormat:@"Tracks missing: %ld\n", (long)self.totalTracksMissing];

        if (self.totalTracksMissing > 0 && self.missingByPlaylist.count > 0) {
            [summary appendString:@"\nPlaylists with missing tracks:\n"];
            // Show top 10 playlists with most missing
            NSArray *sorted = [self.missingByPlaylist keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
                return [b compare:a]; // Descending
            }];
            NSInteger shown = 0;
            for (NSString *name in sorted) {
                if (shown >= 10) {
                    [summary appendFormat:@"  ... and %ld more playlists\n", (long)(sorted.count - 10)];
                    break;
                }
                [summary appendFormat:@"  %@: %@ missing\n", name, self.missingByPlaylist[name]];
                shown++;
            }
            [summary appendString:@"\nMissing tracks are kept in playlists - use SimPlaylist to refresh metadata after fixing paths."];
        }

        FB2K_console_formatter() << "[Plorg] Import Summary:\n" << [summary UTF8String];

        // Show alert
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = self.totalTracksMissing > 0 ? NSAlertStyleWarning : NSAlertStyleInformational;
        alert.messageText = @"Import Complete";
        alert.informativeText = summary;
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
    });
}
@end

// Corrupted playlist info for diagnostic checks
@interface PlorgCorruptedPlaylist : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) t_size index;
@property (nonatomic, copy) NSString *errorType;  // "missing_content", "empty_content", "sdk_error", "orphaned"
@property (nonatomic, copy) NSString *uuid;       // Playlist UUID if available
@property (nonatomic, weak) TreeNode *treeNode;   // For orphaned entries (tree node with no foobar2000 playlist)
@end

@implementation PlorgCorruptedPlaylist
@end

// Helper function to add tracks - creates handles directly to avoid error dialogs
// Missing files remain in playlist as dead entries so user can see what's missing
static void addTracksToPlaylistFiltered(t_size playlistIndex, const char* playlistName, NSArray<NSString*>* paths) {
    if (paths.count == 0) return;

    PlorgImportStats *stats = [PlorgImportStats shared];
    stats.totalPlaylists++;
    stats.totalTracksQueued += paths.count;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSInteger foundCount = 0;
    NSInteger missingCount = 0;

    // Create handles directly - this bypasses error dialogs
    // Missing files will show as dead entries in the playlist
    metadb_handle_list handles;
    auto mdb = metadb::get();

    // Share paths through the link when that option is on. A changed path comes back as POSIX, and handle_create
    // takes foobar2000 paths, so it gets "file://" in front.
    NSArray<NSString *> *linked = PlorgLinkPathsTranslate(paths);
    for (NSUInteger i = 0; i < paths.count; i++) {
        NSString *path = linked[i];
        NSString *location = [path isEqualToString:paths[i]] ? path : [@"file://" stringByAppendingString:path];
        metadb_handle_ptr handle;
        mdb->handle_create(handle, make_playable_location([location UTF8String], 0));

        if (handle.is_valid()) {
            handles.add_item(handle);
            if ([fm fileExistsAtPath:path]) {
                foundCount++;
            } else {
                missingCount++;
            }
        }
    }

    stats.totalTracksFound += foundCount;
    stats.totalTracksMissing += missingCount;

    if (missingCount > 0) {
        NSString *name = [NSString stringWithUTF8String:playlistName];
        stats.missingByPlaylist[name] = @(missingCount);
        FB2K_console_formatter() << "[Plorg] Playlist \"" << playlistName << "\": "
                                  << foundCount << " found, " << missingCount << " missing";
    }

    // Insert all handles directly into playlist
    if (handles.get_count() > 0) {
        auto pm = playlist_manager::get();
        pm->playlist_insert_items(playlistIndex, 0, handles, pfc::bit_array_false());
        FB2K_console_formatter() << "[Plorg] Added " << handles.get_count() << " tracks to playlist: " << playlistName;
    }
}

// Simple async track import without statistics - for Strawberry/m3u imports
class PlorgSimpleImportNotify : public process_locations_notify {
public:
    t_size m_playlistIndex;
    std::string m_playlistName;
    pfc::string_list_impl m_paths;

    PlorgSimpleImportNotify(t_size playlistIndex, const char* name)
        : m_playlistIndex(playlistIndex), m_playlistName(name) {}

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() > 0) {
            auto pm = playlist_manager::get();
            pm->playlist_insert_items(m_playlistIndex, 0, items, pfc::bit_array_false());
            FB2K_console_formatter() << "[Plorg] Added " << items.get_count() << " tracks to playlist: " << m_playlistName.c_str();
        }
    }

    void on_aborted() override {
        FB2K_console_formatter() << "[Plorg] Track import aborted for playlist: " << m_playlistName.c_str();
    }

    void startImport() {
        if (m_paths.get_count() == 0) return;

        pfc::list_t<const char*> pathPtrs;
        for (t_size i = 0; i < m_paths.get_count(); i++) {
            pathPtrs.add_item(m_paths[i]);
        }

        playlist_incoming_item_filter_v2::get()->process_locations_async(
            pathPtrs,
            playlist_incoming_item_filter_v2::op_flag_no_filter |
            playlist_incoming_item_filter_v2::op_flag_delay_ui,
            nullptr, nullptr, nullptr,
            this
        );
    }
};

// Async import for files dropped from Finder onto a playlist node.
// The target is resolved by name at completion rather than captured as an index,
// because the import runs asynchronously and playlists can be created, removed
// or reordered while it is in flight.
class PlorgFileDropNotify : public process_locations_notify {
public:
    std::string m_playlistName;
    pfc::string_list_impl m_paths;

    PlorgFileDropNotify(const char* playlistName) : m_playlistName(playlistName) {}

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() == 0) {
            FB2K_console_formatter() << "[Plorg] Drop contained no playable tracks for playlist: "
                                      << m_playlistName.c_str();
            return;
        }

        auto pm = playlist_manager::get();
        t_size target = pm->find_playlist(m_playlistName.c_str(), pfc_infinite);
        if (target == pfc_infinite) {
            FB2K_console_formatter() << "[Plorg] Drop target playlist no longer exists: "
                                      << m_playlistName.c_str();
            return;
        }

        // Append to the end, selecting the newly added tracks
        t_size insertAt = pm->playlist_get_item_count(target);
        pm->playlist_insert_items(target, insertAt, items, pfc::bit_array_true());

        FB2K_console_formatter() << "[Plorg] Added " << items.get_count()
                                  << " dropped tracks to playlist: " << m_playlistName.c_str();

        // Refresh the node's track count in any open organizer view
        NSString *name = [NSString stringWithUTF8String:m_playlistName.c_str()];
        if (name) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter]
                    postNotificationName:@"PlorgPlaylistContentsChanged"
                                  object:nil
                                userInfo:@{@"foobarName": name}];
            });
        }
    }

    void on_aborted() override {
        FB2K_console_formatter() << "[Plorg] Drop import aborted for playlist: " << m_playlistName.c_str();
    }

    void startImport() {
        if (m_paths.get_count() == 0) return;

        pfc::list_t<const char*> pathPtrs;
        for (t_size i = 0; i < m_paths.get_count(); i++) {
            pathPtrs.add_item(m_paths[i]);
        }

        // Honour the user's incoming-item filter settings (sorting, type masks);
        // delay_ui keeps the progress dialog hidden for small drops.
        playlist_incoming_item_filter_v2::get()->process_locations_async(
            pathPtrs,
            playlist_incoming_item_filter_v2::op_flag_delay_ui,
            nullptr, nullptr, nullptr,
            this
        );
    }
};

// Simple async import for Strawberry/m3u - shows error dialogs for missing files
static void addTracksToPlaylistAsync(t_size playlistIndex, const char* playlistName, NSArray<NSString*>* paths) {
    if (paths.count == 0) return;

    auto notify = fb2k::service_new<PlorgSimpleImportNotify>(playlistIndex, playlistName);

    // Share paths through the link when that option is on
    for (NSString* path in PlorgLinkPathsTranslate(paths)) {
        notify->m_paths.add_item([path UTF8String]);
    }

    notify->startImport();
}

BOOL PlorgImportDroppedPaths(NSArray<NSString *> *paths, NSString *foobarName) {
    if (paths.count == 0 || foobarName.length == 0) return NO;
    auto notify = fb2k::service_new<PlorgFileDropNotify>([foobarName UTF8String]);
    for (NSString *path in PlorgLinkPathsTranslate(paths)) {
        const char *utf8 = path.UTF8String;
        if (utf8 && *utf8) notify->m_paths.add_item(utf8);
    }
    if (notify->m_paths.get_count() == 0) return NO;
    // Import runs asynchronously; tracks are appended in on_completion
    notify->startImport();
    return YES;
}

// Helper to create unique playlist name - appends [1], [2], etc. if name exists
static NSString* makeUniquePlaylistName(NSString* baseName) {
    auto pm = playlist_manager::get();

    // Check if base name exists
    t_size existing = pm->find_playlist([baseName UTF8String], pfc_infinite);
    if (existing == pfc_infinite) {
        return baseName; // Name is unique
    }

    // Name exists - find a unique suffix
    for (int suffix = 1; suffix <= 100; suffix++) {
        NSString *candidate = [NSString stringWithFormat:@"%@ [%d]", baseName, suffix];
        existing = pm->find_playlist([candidate UTF8String], pfc_infinite);
        if (existing == pfc_infinite) {
            return candidate;
        }
    }

    // Fallback with timestamp
    return [NSString stringWithFormat:@"%@ [%ld]", baseName, (long)[[NSDate date] timeIntervalSince1970]];
}


@interface PlaylistOrganizerController () <NSTextFieldDelegate, NSMenuDelegate, NSMenuItemValidation, PathMappingWindowDelegate, StrawberryImportPreviewDelegate, UUIDRemappingWindowDelegate>
@property (nonatomic, strong) NSOutlineView *outlineView;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) TreeModel *treeModel;
@property (nonatomic, weak) TreeNode *editingNode;  // Node currently being edited inline
@property (nonatomic, strong) PathMappingWindowController *pathMappingController;
@property (nonatomic, strong) StrawberryImportPreviewController *strawberryPreviewController;
@property (nonatomic, strong) UUIDRemappingWindowController *uuidRemappingController;
@property (nonatomic, copy) NSString *pendingThemePath;
@property (nonatomic, copy) NSString *pendingPlaylistsDir;
@property (nonatomic, weak) TreeNode *pendingTargetFolder;  // Target folder for import operations
@property (nonatomic, copy) NSString *activePlaylistName;  // Currently active playlist in foobar2000
@property (nonatomic, copy) NSString *playingPlaylistName; // Playlist that is playing, nil when stopped
@property (nonatomic, assign) BOOL showTreeLines;  // Show Windows Explorer-style tree lines
@property (nonatomic, assign) BOOL transparentBackground;  // Glass effect background
@property (nonatomic, assign) BOOL isImporting;  // Suppress outline view callbacks during import

// Actions
- (void)reloadTree;
- (void)expandAll;
- (void)collapseAll;
- (void)revealNode:(TreeNode *)node;
- (void)selectActivePlaylist;
- (BOOL)isRenamingInTree;
- (BOOL)isDragInProgress;

// Context menu actions
- (IBAction)createFolder:(id)sender;
- (IBAction)createPlaylist:(id)sender;
- (IBAction)renameItem:(id)sender;
- (IBAction)deleteItem:(id)sender;
- (IBAction)sortAscending:(id)sender;
- (IBAction)sortDescending:(id)sender;

// Corruption check
- (NSArray *)checkForCorruptedPlaylists;
- (void)removeCorruptedPlaylists:(NSArray *)playlists;
- (void)showCorruptedPlaylistsDialog:(NSArray *)corrupted;
@end

@implementation PlaylistOrganizerController {
    // Drag hover state for auto-expand
    __weak TreeNode *_dragHoveredNode;
    NSTimer *_hoverTimer;
    BOOL _hasPendingExpansionSave;

    // Track source playlist for external drops (captured at drag start)
    size_t _dragSourcePlaylistIndex;
    BOOL _hasDragSource;

    // Cache pasteboard row indices at drag entry (before we change active playlist)
    // SimPlaylist may use lazy data providers that would return wrong data after playlist switch
    NSArray<NSNumber *> *_cachedDragRowIndices;

    // Save selection before drag to restore after drag ends
    NSIndexSet *_preDragSelection;

    // YES while the tree selects a node because foobar2000's active playlist changed.
    // outlineViewSelectionDidChange: then must not activate it back: that resolves by
    // name, so with two playlists of the same name it would switch to the other one.
    BOOL _followingActivePlaylist;

    // The linked playlists, by foobar2000's name; nil when there are none.
    NSDictionary<NSString *, PlorgLinkInfo *> *_links;

    // SimPlaylist's Browser and Now Playing, by foobar2000's name (nil = none).
    // Read again at most once per main-queue turn: names change in many places.
    NSDictionary<NSString *, NSNumber *> *_roles;
    BOOL _rolesFresh;

    // Context menu items for playlist links, and the row the menu is for (nil = empty area)
    NSMenuItem *_newFromTraktorItem, *_linkItem, *_linkSeparator, *_pickTraktorItem;
    __weak TreeNode *_menuNode;
}

#pragma mark - Helpers

/// Returns the leaf (display) name for a node, stripping any path-encoded prefix.
/// Nodes may have stored names like "music.hq >> Ambient" from before the cleanup fix;
/// this extracts just "Ambient" for display and editing purposes.
static NSString *leafNameForNode(TreeNode *node) {
    NSString *name = node.name;
    if (node.isFolder) return name;
    // Deliberately a lossy split: unlike PlorgPathCodec splitEncodedName:, this does
    // not unescape doubled guillemets. It is a display heuristic for dirty names.
    NSRange lastSep = [name rangeOfString:PlorgPathSeparator options:NSBackwardsSearch];
    if (lastSep.location != NSNotFound) {
        return [name substringFromIndex:lastSep.location + lastSep.length];
    }
    return name;
}

#pragma mark - Lifecycle

- (instancetype)init {
    console::info("[Plorg] Controller init");
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _treeModel = [TreeModel shared];
        // ivars start at 0, which is a valid playlist index. validateDrop: captures the
        // drag source and row indices only while this is pfc_infinite, so without this
        // the first SimPlaylist drag after launch cached nothing and the drop failed.
        _dragSourcePlaylistIndex = pfc_infinite;
        console::info("[Plorg] Controller init completed");
    }
    return self;
}

- (void)loadView {
    // Load settings from config
    self.showTreeLines = plorg_config::getConfigBool(plorg_config::kShowTreeLines, plorg_config::kDefaultShowTreeLines);
    self.transparentBackground = plorg_config::getConfigBool(plorg_config::kTransparentBackground, plorg_config::kDefaultTransparentBackground);

    // Create scroll view
    self.scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 250, 400)];
    self.scrollView.hasVerticalScroller = YES;
    self.scrollView.hasHorizontalScroller = NO;
    self.scrollView.autohidesScrollers = YES;
    self.scrollView.borderType = NSNoBorder;
    self.scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    // Create outline view (PlorgOutlineView subclass for drag lifecycle callbacks)
    self.outlineView = [[PlorgOutlineView alloc] initWithFrame:self.scrollView.bounds];
    self.outlineView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.outlineView.dataSource = self;
    self.outlineView.delegate = self;
    self.outlineView.headerView = nil;  // No header
    self.outlineView.floatsGroupRows = NO;
    self.outlineView.allowsMultipleSelection = YES;  // Enable shift/cmd-click selection
    self.outlineView.indentationPerLevel = 13.0;  // Match native sidebar indentation
    self.outlineView.rowHeight = 15.0;  // Compact row height
    self.outlineView.intercellSpacing = NSMakeSize(0, 0);  // Remove gaps between cells

    // Enable drag & drop (internal reordering + external track drops)
    [self.outlineView registerForDraggedTypes:@[
        PlorgNodePasteboardType,       // Internal drag
        SimPlaylistPasteboardType,     // SimPlaylist tracks
        jl_pb::kEntities,              // JL components' track lists (SimPlaylist's search results)
        NSPasteboardTypeFileURL        // Finder files (append to a playlist)
    ]];
    self.outlineView.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleSourceList;

    // Name column - main content
    NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"NameColumn"];
    nameColumn.resizingMask = NSTableColumnAutoresizingMask;
    [self.outlineView addTableColumn:nameColumn];
    self.outlineView.outlineTableColumn = nameColumn;

    // Count column - fixed width (just enough for 4-5 digits)
    NSTableColumn *countColumn = [[NSTableColumn alloc] initWithIdentifier:@"CountColumn"];
    countColumn.resizingMask = NSTableColumnNoResizing;
    countColumn.width = 35;
    countColumn.minWidth = 35;
    countColumn.maxWidth = 35;
    [self.outlineView addTableColumn:countColumn];

    // First column expands to fill available space
    self.outlineView.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;

    // Style as source list (the selectionHighlightStyle form is deprecated in macOS 12)
    self.outlineView.style = NSTableViewStyleSourceList;

    // Apply opaque background if transparent is disabled
    // (Source list style provides glass effect by default - only override when user wants opaque)
    if (!self.transparentBackground) {
        self.scrollView.drawsBackground = YES;
        self.scrollView.backgroundColor = [NSColor windowBackgroundColor];
        self.outlineView.backgroundColor = [NSColor windowBackgroundColor];
    }

    self.scrollView.documentView = self.outlineView;
    self.view = self.scrollView;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Load tree from config
    [self.treeModel loadFromConfig];

    // Get initial active playlist
    [self refreshActivePlaylist];
    [self refreshPlayingPlaylist];

    // Sync any missing playlists from foobar2000 (delayed to not block startup)
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf.treeModel syncWithFoobarPlaylists];
        PlorgPlaceRolePlaylists();
    });

    // Register for tree changes
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(treeModelDidChange:)
                                                 name:TreeModelDidChangeNotification
                                               object:nil];

    // Register for settings changes
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(settingsDidChange:)
                                                 name:@"PlorgSettingsChanged"
                                               object:nil];

    // Register for playing playlist changes
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playingPlaylistDidChange:)
                                                 name:@"PlorgPlayingPlaylistChanged"
                                               object:nil];

    // Follow foobar2000's active playlist, whoever activated it
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(activePlaylistDidChange:)
                                                 name:@"PlorgActivePlaylistChanged"
                                               object:nil];

    // Register for corruption check requests from preferences
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleCheckCorruptedRequest:)
                                                 name:@"PlorgCheckCorruptedPlaylists"
                                               object:nil];

    // Register for track-count refreshes after an async file drop import
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(playlistContentsDidChange:)
                                                 name:@"PlorgPlaylistContentsChanged"
                                               object:nil];

    // Badges of linked playlists
    _links = [self currentLinks];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(linksDidChange:)
                                                 name:PlorgLinksChangedNotification
                                               object:nil];

    // Badges of SimPlaylist's Browser and Now Playing
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(rolesDidChange:)
                                                 name:PlorgPlaylistRolesChangedNotification
                                               object:nil];

    // Check for corrupted playlists on startup if enabled
    if (plorg_config::getConfigBool(plorg_config::kCheckCorruptedOnStartup,
                                     plorg_config::kDefaultCheckCorruptedOnStartup)) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSArray *corrupted = [weakSelf checkForCorruptedPlaylists];
            if (corrupted.count > 0) {
                [weakSelf showCorruptedPlaylistsDialog:corrupted];
            }
        });
    }

    // Size columns after layout (delayed to ensure proper bounds)
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf.outlineView sizeLastColumnToFit];
    });

    // Set up context menu
    [self setupContextMenu];

    // Initial reload
    [self reloadTree];

    // Select and reveal active playlist on startup (delayed to ensure view is ready)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf selectActivePlaylist];
    });
}

- (void)activePlaylistDidChange:(NSNotification *)notification {
    [self refreshActivePlaylist];
    [self selectActivePlaylist];
}

/// Selects and reveals the node of foobar2000's active playlist, like foobar2000's
/// own playlist list. Starts from the active index (refreshActivePlaylist) and never
/// calls set_active_playlist, so a duplicate name cannot switch to another playlist.
/// Leaves first responder and window focus alone.
- (void)selectActivePlaylist {
    NSString *activeName = self.activePlaylistName;
    if (activeName.length == 0) return;

    // Selecting another row would end a rename (committing it) or fight a drag,
    // whose hover activates playlists on purpose; the tree is rebuilt during imports
    if (self.isImporting || [self isRenamingInTree] || [self isDragInProgress]) return;

    TreeNode *node = [self.treeModel findPlaylistForFoobarName:activeName];

    // A selected row that already stands for this playlist stays: keeps a
    // multi-selection, and of two nodes with the same foobar2000 name, the one picked
    __block BOOL alreadySelected = NO;
    [self.outlineView.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        TreeNode *item = [self.outlineView itemAtRow:(NSInteger)row];
        if (!item || item.isFolder) return;
        if (item == node || [[self.treeModel foobarNameForNode:item] isEqualToString:activeName]) {
            alreadySelected = YES;
            *stop = YES;
        }
    }];
    if (alreadySelected || !node) return;

    [self revealNode:node];
}

- (BOOL)isRenamingInTree {
    if (self.outlineView.editedRow >= 0) return YES;
    NSResponder *responder = self.outlineView.window.firstResponder;
    if (![responder isKindOfClass:[NSText class]] || !((NSText *)responder).isFieldEditor) return NO;
    // The field editor sits inside the text field it edits, and has it as delegate
    if ([(NSView *)responder isDescendantOf:self.outlineView]) return YES;
    id delegate = ((NSText *)responder).delegate;
    return [delegate isKindOfClass:[NSView class]] && [(NSView *)delegate isDescendantOf:self.outlineView];
}

- (BOOL)isDragInProgress {
    return _hasDragSource || _dragHoveredNode != nil || _hoverTimer != nil;
}

- (void)refreshActivePlaylist {
    @try {
        auto pm = playlist_manager::get();
        t_size activeIndex = pm->get_active_playlist();
        if (activeIndex != pfc_infinite) {
            pfc::string8 name;
            pm->playlist_get_name(activeIndex, name);
            self.activePlaylistName = [NSString stringWithUTF8String:name.c_str()];
        } else {
            self.activePlaylistName = nil;
        }
    } @catch (...) {
        self.activePlaylistName = nil;
    }
}

- (void)refreshPlayingPlaylist {
    self.playingPlaylistName = nil;
    @try {
        if (!playback_control::get()->is_playing()) return;
        auto pm = playlist_manager::get();
        t_size playingIndex = pm->get_playing_playlist();
        pfc::string8 name;
        if (playingIndex != pfc_infinite && pm->playlist_get_name(playingIndex, name)) {
            self.playingPlaylistName = [NSString stringWithUTF8String:name.c_str()];
        }
    } @catch (...) {
        self.playingPlaylistName = nil;
    }
}

- (void)playingPlaylistDidChange:(NSNotification *)notification {
    NSString *newFoobarName = notification.userInfo[@"foobarName"];
    if (newFoobarName != self.playingPlaylistName &&
        ![self.playingPlaylistName isEqualToString:newFoobarName]) {
        // Find old and new playing playlist nodes to refresh only those rows
        TreeNode *oldPlayingNode = self.playingPlaylistName ? [self.treeModel findPlaylistForFoobarName:self.playingPlaylistName] : nil;
        TreeNode *newPlayingNode = newFoobarName ? [self.treeModel findPlaylistForFoobarName:newFoobarName] : nil;

        self.playingPlaylistName = newFoobarName;

        // Refresh only the affected rows (preserves selection)
        if (oldPlayingNode) {
            NSInteger row = [self.outlineView rowForItem:oldPlayingNode];
            if (row >= 0) {
                [self.outlineView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row]
                                           columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.outlineView.numberOfColumns)]];
            }
        }
        if (newPlayingNode) {
            NSInteger row = [self.outlineView rowForItem:newPlayingNode];
            if (row >= 0) {
                [self.outlineView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row]
                                           columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.outlineView.numberOfColumns)]];
            }
        }
    }
}

- (void)playlistContentsDidChange:(NSNotification *)notification {
    NSString *foobarName = notification.userInfo[@"foobarName"];
    if (foobarName.length == 0) return;

    TreeNode *node = [self.treeModel findPlaylistForFoobarName:foobarName];
    if (!node) return;

    NSInteger row = [self.outlineView rowForItem:node];
    if (row >= 0) {
        [self.outlineView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row]
                                   columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.outlineView.numberOfColumns)]];
    }
}

- (NSDictionary<NSString *, PlorgLinkInfo *> *)currentLinks {
    NSArray<PlorgLinkInfo *> *links = [PlorgLinkService shared].links;
    if (links.count == 0) return nil;
    NSMutableDictionary<NSString *, PlorgLinkInfo *> *byName = [NSMutableDictionary dictionary];
    for (PlorgLinkInfo *link in links) byName[link.playlistName] = link;
    return byName;
}

static BOOL sameBadge(PlorgLinkInfo *a, PlorgLinkInfo *b) {
    if (!a || !b) return a == b;
    return a.state == b.state && [a.sentence isEqualToString:b.sentence] && [a.remotePath isEqualToString:b.remotePath];
}

// Changes only the badges: a row that is being renamed must not be reloaded.
- (void)linksDidChange:(NSNotification *)notification {
    NSDictionary<NSString *, PlorgLinkInfo *> *before = _links;
    _links = [self currentLinks];
    if ((!before && !_links) || self.isImporting) return;

    NSInteger column = [self.outlineView columnWithIdentifier:@"NameColumn"];
    [self.outlineView enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *rowView, NSInteger row) {
        TreeNode *node = row >= 0 ? [self.outlineView itemAtRow:row] : nil;
        if (!node || node.isFolder) return;
        NSString *name = [self.treeModel foobarNameForNode:node];
        if (!name || sameBadge(before[name], self->_links[name])) return;
        PlorgNameCellView *cell = [rowView viewAtColumn:column];
        if ([cell isKindOfClass:[PlorgNameCellView class]]) cell.link = self->_links[name];
    }];
}

- (NSDictionary<NSString *, NSNumber *> *)playlistRoles {
    if (!_rolesFresh) {
        _roles = PlorgPlaylistRolesByName();
        _rolesFresh = YES;
        __weak PlaylistOrganizerController *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaylistOrganizerController *strongSelf = weakSelf;
            if (strongSelf) strongSelf->_rolesFresh = NO;
        });
    }
    return _roles;
}

// Changes only the badges, as linksDidChange: does.
- (void)rolesDidChange:(NSNotification *)notification {
    NSDictionary<NSString *, NSNumber *> *before = _roles;
    _rolesFresh = NO;
    NSDictionary<NSString *, NSNumber *> *roles = [self playlistRoles];
    if ((!before && !roles) || [before isEqualToDictionary:roles] || self.isImporting) return;

    NSInteger column = [self.outlineView columnWithIdentifier:@"NameColumn"];
    [self.outlineView enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *rowView, NSInteger row) {
        TreeNode *node = row >= 0 ? [self.outlineView itemAtRow:row] : nil;
        if (!node || node.isFolder) return;
        NSString *name = [self.treeModel foobarNameForNode:node];
        if (!name) return;
        PlorgNameCellView *cell = [rowView viewAtColumn:column];
        if ([cell isKindOfClass:[PlorgNameCellView class]]) cell.role = (PlorgPlaylistRole)[roles[name] integerValue];
    }];
}

- (void)dealloc {
    [self cancelHoverTimer];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillDisappear {
    [super viewWillDisappear];
    [self cancelHoverTimer];
    [self flushPendingExpansionSave];
}

#pragma mark - Context Menu

- (void)setupContextMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];

    [menu addItemWithTitle:@"New Folder" action:@selector(createFolder:) keyEquivalent:@""];
    [menu addItemWithTitle:@"New Playlist" action:@selector(createPlaylist:) keyEquivalent:@""];
    _newFromTraktorItem = [menu addItemWithTitle:@"New Playlist from Traktor..." action:@selector(importFromTraktor:) keyEquivalent:@""];
    _newFromTraktorItem.target = self;
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItemWithTitle:@"Rename" action:@selector(renameItem:) keyEquivalent:@""];
    [menu addItemWithTitle:@"Delete" action:@selector(deleteItem:) keyEquivalent:@""];
    [menu addItem:[NSMenuItem separatorItem]];

    // Link submenu (see menuNeedsUpdate:)
    _linkItem = [menu addItemWithTitle:@"Link" action:nil keyEquivalent:@""];
    NSMenu *linkMenu = [[NSMenu alloc] initWithTitle:@"Link"];
    _pickTraktorItem = [linkMenu addItemWithTitle:@"Link to Traktor Playlist..." action:@selector(linkToTraktor:) keyEquivalent:@""];
    [linkMenu addItem:[NSMenuItem separatorItem]];
    [linkMenu addItemWithTitle:@"Review Changes..." action:@selector(reviewLink:) keyEquivalent:@""];
    [linkMenu addItemWithTitle:@"Unlink from Traktor" action:@selector(unlinkFromTraktor:) keyEquivalent:@""];
    for (NSMenuItem *item in linkMenu.itemArray) item.target = self;
    _linkItem.submenu = linkMenu;
    _linkSeparator = [NSMenuItem separatorItem];
    [menu addItem:_linkSeparator];

    [menu addItemWithTitle:@"Sort A-Z" action:@selector(sortAscending:) keyEquivalent:@""];
    [menu addItemWithTitle:@"Sort Z-A" action:@selector(sortDescending:) keyEquivalent:@""];
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItemWithTitle:@"Expand All" action:@selector(expandAll) keyEquivalent:@""];
    [menu addItemWithTitle:@"Collapse All" action:@selector(collapseAll) keyEquivalent:@""];
    [menu addItem:[NSMenuItem separatorItem]];

    // Import submenu
    NSMenuItem *importItem = [[NSMenuItem alloc] initWithTitle:@"Import" action:nil keyEquivalent:@""];
    NSMenu *importMenu = [[NSMenu alloc] initWithTitle:@"Import"];
    [importMenu addItemWithTitle:@"From YAML File..." action:@selector(importFromYAML:) keyEquivalent:@""];
    [importMenu addItemWithTitle:@"From Strawberry Player..." action:@selector(importFromStrawberry:) keyEquivalent:@""];
    [importMenu addItemWithTitle:@"From DeaDBeeF Player..." action:@selector(importFromDeaDBeeF:) keyEquivalent:@""];
    [importMenu addItemWithTitle:@"From Vox Player..." action:@selector(importFromVox:) keyEquivalent:@""];
    [importMenu addItemWithTitle:@"From Old foo_plorg (theme.fth)..." action:@selector(importFromOldPlorg:) keyEquivalent:@""];
    [importMenu addItem:[NSMenuItem separatorItem]];
    [importMenu addItemWithTitle:@"Add Missing foobar2000 Playlists" action:@selector(importMissingPlaylists:) keyEquivalent:@""];
    importItem.submenu = importMenu;
    [menu addItem:importItem];

    [menu addItemWithTitle:@"Export Tree..." action:@selector(exportTree:) keyEquivalent:@""];

    // Tools submenu
    NSMenuItem *toolsItem = [[NSMenuItem alloc] initWithTitle:@"Tools" action:nil keyEquivalent:@""];
    NSMenu *toolsMenu = [[NSMenu alloc] initWithTitle:@"Tools"];
    [toolsMenu addItemWithTitle:@"Repair Volume UUIDs..." action:@selector(repairVolumeUUIDs:) keyEquivalent:@""];
    toolsItem.submenu = toolsMenu;
    [menu addItem:toolsItem];

    menu.delegate = self;
    self.outlineView.menu = menu;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    NSInteger row = self.outlineView.clickedRow;
    TreeNode *node = row >= 0 ? [self.outlineView itemAtRow:row] : nil;
    _menuNode = node;

    BOOL on = plorg_config::getConfigBool(plorg_config::kTraktorEnabled, plorg_config::kDefaultTraktorEnabled);
    BOOL isPlaylist = node && !node.isFolder;
    _newFromTraktorItem.hidden = !on || isPlaylist;
    _linkItem.hidden = _linkSeparator.hidden = !on || !isPlaylist;
    if (!on) return;
    BOOL broken = [self menuLink].state == PlorgLinkStateBroken;
    _pickTraktorItem.title = broken ? @"Relink..." : @"Link to Traktor Playlist...";
}

// The link of the playlist the context menu is for
- (PlorgLinkInfo *)menuLink {
    TreeNode *node = _menuNode;
    if (!node || node.isFolder) return nil;
    return [[PlorgLinkService shared] linkForPlaylist:[self.treeModel foobarNameForNode:node] ?: @""];
}

// Why a menu item for playlist links can't be used; nil = it can
- (NSString *)whyNotLinkAction:(SEL)action {
    PlorgLinkService *service = [PlorgLinkService shared];
    if (!service.active) return service.problem ?: @"Linking with Traktor is off in the preferences.";
    if (action == @selector(importFromTraktor:)) return nil;
    PlorgLinkInfo *link = [self menuLink];
    if (action == @selector(linkToTraktor:)) {
        if (link.state == PlorgLinkStateBroken) return nil;
        TreeNode *node = _menuNode;
        return [service whyNotLinkable:(node ? [self.treeModel foobarNameForNode:node] : nil) ?: @""];
    }
    if (!link) return @"The playlist is not linked.";
    if (action == @selector(reviewLink:) && link.state == PlorgLinkStateBroken) return link.sentence;
    return nil;
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    // All context menu items are enabled except Rename/Delete,
    // which require a selection
    SEL action = menuItem.action;

    // Rename and Delete require a selection
    if (action == @selector(renameItem:) || action == @selector(deleteItem:)) {
        return self.outlineView.selectedRow >= 0;
    }

    if (action == @selector(importFromTraktor:) || action == @selector(linkToTraktor:) ||
        action == @selector(reviewLink:) || action == @selector(unlinkFromTraktor:)) {
        NSString *why = [self whyNotLinkAction:action];
        menuItem.toolTip = why;
        return why == nil;
    }

    return YES;
}

#pragma mark - Playlist Links

- (IBAction)linkToTraktor:(id)sender {
    TreeNode *node = _menuNode;
    if (!node || node.isFolder || !self.view.window) return;
    NSString *name = [self.treeModel foobarNameForNode:node];
    if (!name) return;
    [PlorgLinkPickerController linkPlaylist:name title:leafNameForNode(node) relinking:[self menuLink].linkId
                                   inWindow:self.view.window];
}

- (IBAction)reviewLink:(id)sender {
    [PlorgLinkReviewController showForLink:[self menuLink].linkId];
}

- (IBAction)unlinkFromTraktor:(id)sender {
    PlorgLinkInfo *link = [self menuLink];
    TreeNode *node = _menuNode;
    if (!link || !node || !self.view.window) return;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"Unlink \u201C%@\u201D from Traktor?", leafNameForNode(node)];
    alert.informativeText = @"Neither playlist is changed.";
    [alert addButtonWithTitle:@"Unlink"];
    [alert addButtonWithTitle:@"Cancel"];
    NSString *linkId = link.linkId;
    [alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) [[PlorgLinkService shared] unlink:linkId];
    }];
}

// A new playlist in the right-clicked folder, or at the top
- (IBAction)importFromTraktor:(id)sender {
    if (!self.view.window) return;
    NSMutableArray<NSString *> *folder = [NSMutableArray array];
    for (TreeNode *node = _menuNode; node; node = node.parent) [folder insertObject:node.name atIndex:0];
    __weak typeof(self) weakSelf = self;
    [PlorgLinkPickerController importToFolder:folder inWindow:self.view.window completion:^(NSString *newName) {
        TreeNode *node = [weakSelf.treeModel findPlaylistForFoobarName:newName];
        if (node) [weakSelf revealNode:node];
    }];
}

#pragma mark - Actions

- (void)reloadTree {
    [self.outlineView reloadData];

    // Restore expanded state
    for (TreeNode *node in self.treeModel.rootNodes) {
        [self restoreExpandedStateForNode:node];
    }
}

- (void)restoreExpandedStateForNode:(TreeNode *)node {
    if (node.isFolder) {
        if (node.isExpanded) {
            [self.outlineView expandItem:node];
        }
        for (TreeNode *child in node.children) {
            [self restoreExpandedStateForNode:child];
        }
    }
}

- (void)expandAll {
    [self.outlineView expandItem:nil expandChildren:YES];
}

- (void)collapseAll {
    [self.outlineView collapseItem:nil collapseChildren:YES];
}

// Selects the node of the active playlist without activating it again
- (void)revealNode:(TreeNode *)node {
    // Expand the parent folders, outermost first: a folder inside a collapsed one has no row
    NSMutableArray<TreeNode *> *ancestors = [NSMutableArray array];
    for (TreeNode *parent = node.parent; parent; parent = parent.parent) {
        [ancestors insertObject:parent atIndex:0];
    }
    for (TreeNode *parent in ancestors) {
        parent.isExpanded = YES;
        [self.outlineView expandItem:parent];
    }

    // Select and scroll to the playlist
    NSInteger row = [self.outlineView rowForItem:node];
    if (row < 0) return;
    BOOL wasFollowing = _followingActivePlaylist;
    _followingActivePlaylist = YES;
    [self.outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    _followingActivePlaylist = wasFollowing;
    [self.outlineView scrollRowToVisible:row];
}

#pragma mark - Context Menu Actions

- (IBAction)createFolder:(id)sender {
    NSInteger row = self.outlineView.clickedRow;
    TreeNode *targetNode = row >= 0 ? [self.outlineView itemAtRow:row] : nil;

    TreeNode *newFolder = [TreeNode folderWithName:@"New Folder"];

    if (targetNode && targetNode.isFolder) {
        // Add inside clicked folder (at end)
        [targetNode addChild:newFolder];
        [self.outlineView expandItem:targetNode];
        [self.treeModel saveToConfig];
    } else if (targetNode && targetNode.parent) {
        // Add as sibling AFTER the clicked item
        NSInteger idx = [targetNode.parent.children indexOfObject:targetNode];
        [targetNode.parent insertChild:newFolder atIndex:idx + 1];
        [self.treeModel saveToConfig];
    } else if (targetNode) {
        // Clicked item is at root level - insert after it
        NSInteger idx = [self.treeModel.rootNodes indexOfObject:targetNode];
        [self.treeModel insertRootNode:newFolder atIndex:idx + 1];
    } else {
        // Add at root (addRootNode saves automatically)
        [self.treeModel addRootNode:newFolder];
    }

    [self.outlineView reloadData];

    // Start inline editing after a brief delay to let the view update
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf startEditingNode:newFolder];
    });
}

- (IBAction)createPlaylist:(id)sender {
    NSInteger row = self.outlineView.clickedRow;
    TreeNode *targetNode = row >= 0 ? [self.outlineView itemAtRow:row] : nil;
    TreeNode *targetFolder = nil;
    NSInteger insertAfterIndex = -1;  // Index to insert after (-1 = append)

    // Determine target folder and insertion position
    if (targetNode && targetNode.isFolder) {
        targetFolder = targetNode;
        // Insert at end of folder
    } else if (targetNode && targetNode.parent) {
        targetFolder = targetNode.parent;
        // Insert after clicked item
        insertAfterIndex = [targetFolder.children indexOfObject:targetNode];
    } else if (targetNode) {
        // Root level item - insert after it
        insertAfterIndex = [self.treeModel.rootNodes indexOfObject:targetNode];
    }

    @try {
        auto pm = playlist_manager::get();

        // Create node first and add to tree (to establish path for encoding)
        TreeNode *newPlaylist = [TreeNode playlistWithName:@"New Playlist"];

        if (targetFolder) {
            if (insertAfterIndex >= 0) {
                [targetFolder insertChild:newPlaylist atIndex:insertAfterIndex + 1];
            } else {
                [targetFolder addChild:newPlaylist];
            }
        } else if (insertAfterIndex >= 0) {
            [self.treeModel insertRootNode:newPlaylist atIndex:insertAfterIndex + 1];
        } else {
            [self.treeModel addRootNode:newPlaylist];
        }

        // Find unique foobar2000 name (checks encoded name for collisions)
        NSString *leafName = @"New Playlist";
        int suffix = 1;
        while (true) {
            newPlaylist.name = leafName;
            NSString *foobarName = [self.treeModel foobarNameForNode:newPlaylist];
            if (pm->find_playlist([foobarName UTF8String], pfc_infinite) == pfc_infinite) break;
            leafName = [NSString stringWithFormat:@"New Playlist %d", suffix++];
        }

        // Create the playlist in foobar2000 with the encoded name
        NSString *foobarName = [self.treeModel foobarNameForNode:newPlaylist];
        pfc::string8 nameStr([foobarName UTF8String]);
        pm->create_playlist(nameStr.c_str(), nameStr.get_length(), pfc::infinite_size);

        if (targetFolder) {
            [self.outlineView expandItem:targetFolder];
        }
        [self.treeModel saveToConfig];
        [self.outlineView reloadData];

        // Start inline editing after a brief delay to let the view update
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf startEditingNode:newPlaylist];
        });
    } @catch (...) {
        FB2K_console_formatter() << "[Plorg] Failed to create playlist";
    }
}

- (IBAction)renameItem:(id)sender {
    NSInteger row = self.outlineView.clickedRow;
    if (row < 0) return;

    TreeNode *node = [self.outlineView itemAtRow:row];
    if (!node) return;

    // Use inline editing
    [self startEditingNode:node];
}

- (IBAction)deleteItem:(id)sender {
    // Collect all selected nodes
    NSIndexSet *selectedIndexes = self.outlineView.selectedRowIndexes;
    if (selectedIndexes.count == 0) return;

    NSMutableArray<TreeNode *> *nodesToDelete = [NSMutableArray array];
    [selectedIndexes enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        TreeNode *node = [self.outlineView itemAtRow:idx];
        if (node) {
            [nodesToDelete addObject:node];
        }
    }];

    if (nodesToDelete.count == 0) return;

    // Count folders and playlists
    NSInteger folderCount = 0;
    NSInteger playlistCount = 0;
    BOOL hasNonEmptyFolders = NO;

    for (TreeNode *node in nodesToDelete) {
        if (node.isFolder) {
            folderCount++;
            if (node.children.count > 0) {
                hasNonEmptyFolders = YES;
            }
        } else {
            playlistCount++;
        }
    }

    // Confirm deletion
    NSAlert *alert = [[NSAlert alloc] init];
    NSButton *deleteContentsCheckbox = nil;
    NSButton *keepInFoobarCheckbox = nil;

    if (nodesToDelete.count == 1) {
        TreeNode *node = nodesToDelete.firstObject;
        if (node.isFolder) {
            alert.messageText = [NSString stringWithFormat:@"Delete folder \"%@\"?", node.name];
            if (node.children.count > 0) {
                alert.informativeText = @"The folder will be removed and playlists inside will be moved to the parent folder. Check \"Also delete all playlists inside folders\" to delete them from foobar2000.";
            } else {
                alert.informativeText = @"The folder is empty.";
            }
        } else {
            alert.messageText = [NSString stringWithFormat:@"Delete \"%@\"?", node.name];
            alert.informativeText = @"The playlist will be deleted from foobar2000.";
        }
    } else {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        if (folderCount > 0) {
            [parts addObject:[NSString stringWithFormat:@"%ld folder%@", (long)folderCount, folderCount == 1 ? @"" : @"s"]];
        }
        if (playlistCount > 0) {
            [parts addObject:[NSString stringWithFormat:@"%ld playlist%@", (long)playlistCount, playlistCount == 1 ? @"" : @"s"]];
        }
        alert.messageText = [NSString stringWithFormat:@"Delete %@?", [parts componentsJoinedByString:@" and "]];
        alert.informativeText = @"Playlists will be deleted from foobar2000.";
    }

    // Add checkboxes if needed
    if (hasNonEmptyFolders || playlistCount > 0) {
        NSView *accessoryView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, hasNonEmptyFolders ? 44 : 22)];
        CGFloat y = 0;

        keepInFoobarCheckbox = [[NSButton alloc] initWithFrame:NSMakeRect(0, y, 300, 18)];
        keepInFoobarCheckbox.buttonType = NSButtonTypeSwitch;
        keepInFoobarCheckbox.title = @"Keep playlists in foobar2000";
        keepInFoobarCheckbox.state = NSControlStateValueOff;
        [accessoryView addSubview:keepInFoobarCheckbox];
        y += 22;

        if (hasNonEmptyFolders) {
            deleteContentsCheckbox = [[NSButton alloc] initWithFrame:NSMakeRect(0, y, 300, 18)];
            deleteContentsCheckbox.buttonType = NSButtonTypeSwitch;
            deleteContentsCheckbox.title = @"Also delete all playlists inside folders";
            deleteContentsCheckbox.state = NSControlStateValueOff;
            [accessoryView addSubview:deleteContentsCheckbox];
        }

        alert.accessoryView = accessoryView;
    }

    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];

    if ([alert runModal] != NSAlertFirstButtonReturn) return;

    BOOL deleteContents = deleteContentsCheckbox && (deleteContentsCheckbox.state == NSControlStateValueOn);
    BOOL keepInFoobar = keepInFoobarCheckbox && (keepInFoobarCheckbox.state == NSControlStateValueOn);

    // Delete all selected nodes (process in reverse to avoid index issues)
    for (TreeNode *node in [nodesToDelete reverseObjectEnumerator]) {
        TreeNode *parent = node.parent;

        // Delete playlists from foobar2000 if not keeping
        if (!keepInFoobar) {
            [self deletePlaylistsFromFoobar:node recursive:deleteContents];
        }

        if (node.isFolder && !deleteContents) {
            // Move children to parent or root
            NSArray *children = [node.children copy];
            for (TreeNode *child in children) {
                [node removeChild:child];
                if (parent) {
                    [parent addChild:child];
                } else {
                    child.parent = nil;
                    [[self.treeModel valueForKey:@"mutableRootNodes"] addObject:child];
                }
            }
        }

        // Remove the node
        if (parent) {
            [parent removeChild:node];
        } else {
            [self.treeModel removeRootNode:node];
        }
    }

    [self.outlineView reloadData];
    [self.treeModel saveToConfig];
}

- (void)deletePlaylistsFromFoobar:(TreeNode *)node recursive:(BOOL)recursive {
    @try {
        auto pm = playlist_manager::get();

        if (!node.isFolder) {
            // Find and delete this playlist using foobar name
            NSString *foobarName = [self.treeModel foobarNameForNode:node];
            if (foobarName) {
                t_size index = pm->find_playlist([foobarName UTF8String], pfc_infinite);
                if (index != pfc_infinite) {
                    pm->remove_playlist(index);
                    FB2K_console_formatter() << "[Plorg] Deleted playlist: " << [foobarName UTF8String];
                }
            }
        } else if (recursive) {
            // Delete all playlists in folder recursively
            for (TreeNode *child in node.children) {
                [self deletePlaylistsFromFoobar:child recursive:YES];
            }
        }
    } @catch (...) {
        FB2K_console_formatter() << "[Plorg] Failed to delete playlist from foobar2000";
    }
}

- (IBAction)sortAscending:(id)sender {
    [self sortSelectedFolderAscending:YES];
}

- (IBAction)sortDescending:(id)sender {
    [self sortSelectedFolderAscending:NO];
}

- (void)sortSelectedFolderAscending:(BOOL)ascending {
    NSInteger row = self.outlineView.clickedRow;
    TreeNode *targetNode = row >= 0 ? [self.outlineView itemAtRow:row] : nil;

    NSMutableArray *nodesToSort;
    if (targetNode && targetNode.isFolder) {
        nodesToSort = targetNode.children;
    } else {
        // Can't sort root from here easily - would need access to mutableRootNodes
        return;
    }

    [nodesToSort sortUsingComparator:^NSComparisonResult(TreeNode *a, TreeNode *b) {
        NSComparisonResult result = [a.name localizedStandardCompare:b.name];
        if (!ascending) {
            if (result == NSOrderedAscending) return NSOrderedDescending;
            if (result == NSOrderedDescending) return NSOrderedAscending;
        }
        return result;
    }];

    [self.outlineView reloadItem:targetNode reloadChildren:YES];
    [self.treeModel saveToConfig];
}

#pragma mark - Tree Model Notifications

- (void)treeModelDidChange:(NSNotification *)notification {
    TreeModelChangeType type = (TreeModelChangeType)[notification.userInfo[TreeModelChangeTypeKey] integerValue];

    switch (type) {
        case TreeModelChangeTypeReload:
            [self reloadTree];
            break;
        case TreeModelChangeTypeInsert:
        case TreeModelChangeTypeRemove:
        case TreeModelChangeTypeUpdate:
        case TreeModelChangeTypeMove:
            [self.outlineView reloadData];
            break;
    }
}

- (void)settingsDidChange:(NSNotification *)notification {
    // Reload tree lines setting
    self.showTreeLines = plorg_config::getConfigBool(plorg_config::kShowTreeLines, plorg_config::kDefaultShowTreeLines);
    [self.outlineView reloadData];
}

- (void)handleCheckCorruptedRequest:(NSNotification *)notification {
    NSArray *corrupted = [self checkForCorruptedPlaylists];
    [self showCorruptedPlaylistsDialog:corrupted];
}

#pragma mark - NSOutlineViewDataSource

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
    // During import, tree is being modified - return 0 to prevent access to invalid nodes
    if (self.isImporting) return 0;

    if (!item) {
        return self.treeModel.rootNodes.count;
    }
    TreeNode *node = (TreeNode *)item;
    return node.childCount;
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
    // During import, tree is being modified - return nil to prevent access to invalid nodes
    if (self.isImporting) return nil;

    if (!item) {
        return self.treeModel.rootNodes[index];
    }
    TreeNode *node = (TreeNode *)item;
    return [node childAtIndex:index];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    // During import, tree is being modified - return NO to prevent access to invalid nodes
    if (self.isImporting) return NO;

    if (!item) return NO;
    TreeNode *node = (TreeNode *)item;
    if (![node isKindOfClass:[TreeNode class]]) return NO;
    return node.isFolder;
}

#pragma mark - NSOutlineViewDelegate

- (BOOL)selectionShouldChangeInOutlineView:(NSOutlineView *)outlineView {
    // Prevent selection changes during external drag operations
    // This avoids spurious selection on hovered items
    return !_hasDragSource;
}

- (NSTableRowView *)outlineView:(NSOutlineView *)outlineView rowViewForItem:(id)item {
    // During import, tree is being modified - use default row view to prevent access to invalid nodes
    if (self.isImporting) return nil;

    if (self.showTreeLines) {
        PlorgTreeLinesRowView *rowView = [[PlorgTreeLinesRowView alloc] init];
        rowView.outlineView = outlineView;
        rowView.item = item;
        return rowView;
    }
    return nil;  // Use default row view
}

- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)tableColumn item:(id)item {
    // During import, tree is being modified - return nil to prevent access to invalid nodes
    if (self.isImporting) return nil;

    // Safety: item could be nil during tree modifications
    if (!item) return nil;

    TreeNode *node = (TreeNode *)item;
    return [self createViewForNode:node tableColumn:tableColumn outlineView:outlineView];
}

- (NSView *)createViewForNode:(TreeNode *)node tableColumn:(NSTableColumn *)tableColumn outlineView:(NSOutlineView *)outlineView {
    // Validate node before proceeding
    if (!node || ![node isKindOfClass:[TreeNode class]]) {
        return nil;
    }

    // Count column - simple right-aligned text
    if ([tableColumn.identifier isEqualToString:@"CountColumn"]) {
        NSTableCellView *cellView = [outlineView makeViewWithIdentifier:@"CountCell" owner:self];
        if (!cellView) {
            cellView = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 35, 17)];
            cellView.identifier = @"CountCell";

            NSTextField *textField = [[NSTextField alloc] initWithFrame:NSZeroRect];
            textField.translatesAutoresizingMaskIntoConstraints = NO;
            textField.bordered = NO;
            textField.drawsBackground = NO;
            textField.editable = NO;
            textField.selectable = NO;
            textField.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
            textField.textColor = [NSColor secondaryLabelColor];
            textField.alignment = NSTextAlignmentRight;
            [cellView addSubview:textField];
            cellView.textField = textField;

            // Auto Layout for vertical centering
            [NSLayoutConstraint activateConstraints:@[
                [textField.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor],
                [textField.trailingAnchor constraintEqualToAnchor:cellView.trailingAnchor],
                [textField.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor]
            ]];
        }

        NSInteger count = node.isFolder ? node.childCount : [self getPlaylistItemCount:[self.treeModel foobarNameForNode:node]];
        cellView.textField.stringValue = count > 0 ? [NSString stringWithFormat:@"%ld", (long)count] : @"";
        return cellView;
    }

    // Name column
    BOOL showIcons = plorg_config::getConfigBool(plorg_config::kShowIcons, plorg_config::kDefaultShowIcons);
    NSString *cellId = showIcons ? @"IconCell" : @"TextCell";
    PlorgNameCellView *cellView = [outlineView makeViewWithIdentifier:cellId owner:self];

    if (!cellView) {
        cellView = [[PlorgNameCellView alloc] initWithFrame:NSMakeRect(0, 0, 200, 17)];
        cellView.identifier = cellId;

        CGFloat textLeading = showIcons ? 17 : 0;  // Icon 13px + 4px gap

        if (showIcons) {
            NSImageView *imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
            imageView.translatesAutoresizingMaskIntoConstraints = NO;
            imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
            [cellView addSubview:imageView];
            cellView.imageView = imageView;

            // Auto Layout - center icon vertically, fixed size 13x13
            [NSLayoutConstraint activateConstraints:@[
                [imageView.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor],
                [imageView.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor],
                [imageView.widthAnchor constraintEqualToConstant:13],
                [imageView.heightAnchor constraintEqualToConstant:13]
            ]];
        }

        NSTextField *textField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        textField.translatesAutoresizingMaskIntoConstraints = NO;
        textField.bordered = NO;
        textField.drawsBackground = NO;
        textField.editable = YES;
        textField.selectable = YES;
        textField.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
        textField.lineBreakMode = NSLineBreakByTruncatingTail;
        textField.focusRingType = NSFocusRingTypeNone;
        [cellView addSubview:textField];
        cellView.textField = textField;

        // Auto Layout - center text vertically, fill width
        cellView.textTrailing = [textField.trailingAnchor constraintEqualToAnchor:cellView.trailingAnchor];
        [NSLayoutConstraint activateConstraints:@[
            [textField.leadingAnchor constraintEqualToAnchor:cellView.leadingAnchor constant:textLeading],
            cellView.textTrailing,
            [textField.centerYAnchor constraintEqualToAnchor:cellView.centerYAnchor]
        ]];
    }

    // Store node reference in text field for delegate callbacks
    cellView.textField.delegate = self;
    objc_setAssociatedObject(cellView.textField, kTreeNodeKey, node, OBJC_ASSOCIATION_ASSIGN);

    // Mark the playing playlist (not the selected one) so it stays visible while browsing
    BOOL isPlayingPlaylist = NO;
    if (!node.isFolder && self.playingPlaylistName) {
        NSString *nodeFoobarName = [self.treeModel foobarNameForNode:node];
        isPlayingPlaylist = nodeFoobarName && [nodeFoobarName isEqualToString:self.playingPlaylistName];
    }

    // Set icon if showing
    if (showIcons && cellView.imageView) {
        if (node.isFolder) {
            cellView.imageView.image = [NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:@"Folder"];
        } else if (isPlayingPlaylist) {
            cellView.imageView.image = [NSImage imageWithSystemSymbolName:@"play.fill" accessibilityDescription:@"Playing Playlist"];
        } else {
            cellView.imageView.image = [NSImage imageWithSystemSymbolName:@"music.note.list" accessibilityDescription:@"Playlist"];
        }
    }

    cellView.textField.stringValue = leafNameForNode(node);
    if (isPlayingPlaylist) {
        cellView.textField.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    } else {
        cellView.textField.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    }

    cellView.link = _links && !node.isFolder ? _links[[self.treeModel foobarNameForNode:node] ?: @""] : nil;
    NSDictionary<NSString *, NSNumber *> *roles = node.isFolder ? nil : [self playlistRoles];
    cellView.role = roles ? (PlorgPlaylistRole)[roles[[self.treeModel foobarNameForNode:node] ?: @""] integerValue]
                          : PlorgPlaylistRoleNone;

    return cellView;
}

- (NSString *)formattedNameForNode:(TreeNode *)node {
    NSString *format = self.treeModel.nodeFormat;
    if (!format || format.length == 0) {
        return node.name;
    }

    // Get count: child count for folders, track count for playlists
    NSInteger count = 0;
    if (node.isFolder) {
        count = node.childCount;
    } else {
        count = [self getPlaylistItemCount:[self.treeModel foobarNameForNode:node]];
    }

    // Use TreeNode's formatting method
    return [node formattedNameWithFormat:format playlistItemCount:count];
}

- (NSInteger)getPlaylistItemCount:(NSString *)playlistName {
    // Bail early during import or if invalid name
    if (self.isImporting) return 0;
    if (!playlistName || playlistName.length == 0) return 0;

    NSString *markerPath = [[self class] crashMarkerPath];
    NSFileManager *fm = [NSFileManager defaultManager];

    // If crash marker exists from previous run, don't access SDK at all
    // This prevents re-crashing before the corruption check can run
    if ([fm fileExistsAtPath:markerPath]) {
        return 0;
    }

    // Also check if this playlist is in the known bad list
    // (We need to look it up by name since we don't have UUID here)
    static NSSet<NSString *> *knownBadNames = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Build name set from known bad UUIDs
        NSString *playlistsDir = [@"~/Library/foobar2000-v2/playlists-v2.0" stringByExpandingTildeInPath];
        NSString *indexPath = [playlistsDir stringByAppendingPathComponent:@"index.txt"];
        NSSet *badUUIDs = [[self class] loadKnownBadPlaylists];

        if (badUUIDs.count > 0) {
            NSMutableSet *names = [NSMutableSet set];
            NSString *indexContent = [NSString stringWithContentsOfFile:indexPath encoding:NSUTF8StringEncoding error:nil];
            if (indexContent) {
                if ([indexContent hasPrefix:@"\uFEFF"]) {
                    indexContent = [indexContent substringFromIndex:1];
                }
                for (NSString *line in [indexContent componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
                    if (line.length == 0) continue;
                    NSRange colonRange = [line rangeOfString:@":"];
                    if (colonRange.location == 36) {
                        NSString *uuid = [line substringToIndex:colonRange.location];
                        NSString *name = [line substringFromIndex:colonRange.location + 1];
                        if ([badUUIDs containsObject:uuid]) {
                            [names addObject:name];
                        }
                    }
                }
            }
            knownBadNames = names;
        } else {
            knownBadNames = [NSSet set];
        }
    });

    if ([knownBadNames containsObject:playlistName]) {
        return 0;
    }

    @try {
        auto pm = playlist_manager::get();
        if (!pm.is_valid()) return 0;

        const char *nameStr = [playlistName UTF8String];
        if (!nameStr) return 0;

        // Get count first to validate manager state
        t_size totalCount = pm->get_playlist_count();
        if (totalCount == 0) return 0;

        t_size index = pm->find_playlist(nameStr, pfc_infinite);
        if (index == pfc_infinite) return 0;
        if (index >= totalCount) return 0;

        // Write crash marker BEFORE the potentially crashing SDK call
        // Format: name (we'll look up UUID during recovery from index.txt)
        [playlistName writeToFile:markerPath atomically:YES encoding:NSUTF8StringEncoding error:nil];

        // This is the call that can crash on corrupted playlists
        t_size itemCount = pm->playlist_get_item_count(index);

        // If we get here, access succeeded - remove the marker
        [fm removeItemAtPath:markerPath error:nil];

        return (NSInteger)itemCount;
    } @catch (...) {
        // Remove marker on caught exception (SIGSEGV won't be caught though)
        [fm removeItemAtPath:markerPath error:nil];
        FB2K_console_formatter() << "[Plorg] Warning: SDK call failed in getPlaylistItemCount";
    }
    return 0;
}

- (void)outlineViewItemDidExpand:(NSNotification *)notification {
    TreeNode *node = notification.userInfo[@"NSObject"];
    if (node.isFolder) {
        node.isExpanded = YES;
        [self.treeModel saveToConfig];
    }
}

- (void)outlineViewItemDidCollapse:(NSNotification *)notification {
    TreeNode *node = notification.userInfo[@"NSObject"];
    if (node.isFolder) {
        node.isExpanded = NO;
        [self.treeModel saveToConfig];
    }
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    // The tree is following foobar2000's active playlist (revealNode:)
    if (_followingActivePlaylist) return;

    // If selection changed during a drag operation, revert to pre-drag selection
    if (_hasDragSource && _preDragSelection) {
        // Use dispatch_async to avoid recursion since we're in a selection change notification
        NSIndexSet *savedSelection = _preDragSelection;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.outlineView selectRowIndexes:savedSelection byExtendingSelection:NO];
        });
        return;  // Don't process selection during drag
    }

    NSInteger row = self.outlineView.selectedRow;
    if (row < 0) return;

    TreeNode *node = [self.outlineView itemAtRow:row];
    if (!node || node.isFolder) return;

    // Activate the playlist in foobar2000
    [self activatePlaylistNamed:[self.treeModel foobarNameForNode:node]];
}

#pragma mark - Drag & Drop

- (BOOL)outlineView:(NSOutlineView *)outlineView writeItems:(NSArray *)items toPasteboard:(NSPasteboard *)pasteboard {
    [pasteboard declareTypes:@[PlorgNodePasteboardType] owner:self];

    // Store the dragged items (we'll retrieve them in acceptDrop)
    NSMutableArray *paths = [NSMutableArray array];
    for (TreeNode *node in items) {
        [paths addObject:node.path];
    }

    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:paths requiringSecureCoding:NO error:nil];
    [pasteboard setData:data forType:PlorgNodePasteboardType];

    return YES;
}

#pragma mark - Drag Hover Timer

- (void)startHoverTimerForNode:(TreeNode *)node {
    [self cancelHoverTimer];
    if (!node) return;

    _dragHoveredNode = node;
    __weak typeof(self) weakSelf = self;
    __weak TreeNode *weakNode = node;

    // Create timer WITHOUT scheduling (scheduledTimer uses wrong runloop mode)
    _hoverTimer = [NSTimer timerWithTimeInterval:kHoverExpandDelay
                                         repeats:NO
                                           block:^(NSTimer *timer) {
        [weakSelf handleHoverTimeoutForNode:weakNode];
    }];

    // Schedule in common modes - includes both default and event tracking
    [[NSRunLoop currentRunLoop] addTimer:_hoverTimer forMode:NSRunLoopCommonModes];
}

- (void)cancelHoverTimer {
    [_hoverTimer invalidate];
    _hoverTimer = nil;
    _dragHoveredNode = nil;
}

- (void)handleHoverTimeoutForNode:(TreeNode *)node {
    // [plorg drop log] begin (temporary, revert before merge)
    PlorgDropLog([NSString stringWithFormat:@"hover fired: %@ current=%d", !node ? @"gone" : (node.nodeType == TreeNodeTypePlaylist ? @"playlist" : @"folder"),
                  node && node == _dragHoveredNode ? 1 : 0]);
    // [plorg drop log] end
    if (!node || node != _dragHoveredNode) return;

    _hoverTimer = nil;  // Clear reference to fired timer

    if (node.nodeType == TreeNodeTypeFolder) {
        // Expand closed folder
        if (![self.outlineView isItemExpanded:node]) {
            [self.outlineView expandItem:node];
            node.isExpanded = YES;
            _hasPendingExpansionSave = YES;  // Defer save until drag ends
        }
    } else if (node.nodeType == TreeNodeTypePlaylist) {
        // Activate playlist in foobar2000
        [self activatePlaylistNamed:[self.treeModel foobarNameForNode:node]];
    }

    _dragHoveredNode = nil;  // Prevent re-trigger on same node
}

- (void)flushPendingExpansionSave {
    if (_hasPendingExpansionSave) {
        [self.treeModel saveToConfig];
        _hasPendingExpansionSave = NO;
    }
}

- (void)activatePlaylistNamed:(NSString *)name {
    if (!name) return;

    @try {
        auto pm = playlist_manager::get();
        size_t index = pm->find_playlist([name UTF8String], pfc_infinite);
        if (index != pfc_infinite) {
            pm->set_active_playlist(index);
        }
    } @catch (...) {
        FB2K_console_formatter() << "[Plorg] Failed to activate playlist: " << [name UTF8String];
    }
}

- (NSDragOperation)outlineView:(NSOutlineView *)outlineView validateDrop:(id<NSDraggingInfo>)info proposedItem:(id)item proposedChildIndex:(NSInteger)index {
    NSPasteboard *pb = info.draggingPasteboard;
    TreeNode *targetNode = (TreeNode *)item;
    // [plorg drop log] begin (temporary, revert before merge)
    if (!g_dropLogValidated) {
        g_dropLogValidated = YES;
        PlorgDropLog([NSString stringWithFormat:@"validate first: target=%@ index=%ld %@",
                      !targetNode ? @"root" : (targetNode.nodeType == TreeNodeTypePlaylist ? @"playlist" : @"folder"),
                      (long)index, PlorgDropLogTypes(info)]);
    }
    // [plorg drop log] end

    // Handle external SimPlaylist drops (checked first - highest priority)
    if ([pb.types containsObject:SimPlaylistPasteboardType]) {
        // Fallback: set drag flag if draggingEntered wasn't called
        if (!_hasDragSource) {
            _hasDragSource = YES;
        }

        // Capture source playlist AND row indices on first SimPlaylist validateDrop
        // MUST do this before we potentially change active playlist via hover-activate
        // SimPlaylist uses lazy pasteboard providers that read current selection
        if (_dragSourcePlaylistIndex == pfc_infinite) {
            auto pm = playlist_manager::get();
            _dragSourcePlaylistIndex = pm->get_active_playlist();

            // Immediately read and cache the row indices from pasteboard
            // SimPlaylist v1.1.4+ sends NSDictionary with sourcePlaylist, indices, paths
            // Older versions sent just NSArray of indices
            NSData *data = [pb dataForType:SimPlaylistPasteboardType];
            if (data) {
                NSError *error = nil;
                // Try new dictionary format first
                NSSet *dictClasses = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class], [NSString class], nil];
                id unarchivedObj = [NSKeyedUnarchiver unarchivedObjectOfClasses:dictClasses
                                                                       fromData:data
                                                                          error:&error];
                if (!error && [unarchivedObj isKindOfClass:[NSDictionary class]]) {
                    // New format: dictionary with indices key
                    NSDictionary *dragData = (NSDictionary *)unarchivedObj;
                    id indices = dragData[@"indices"];
                    _cachedDragRowIndices = [indices isKindOfClass:[NSArray class]] ? indices : nil;
                } else if (!error && [unarchivedObj isKindOfClass:[NSArray class]]) {
                    // Old format: plain array of indices
                    _cachedDragRowIndices = (NSArray *)unarchivedObj;
                } else {
                    _cachedDragRowIndices = nil;
                }
            }
        }

        // Update hover timer when target changes
        if (targetNode != _dragHoveredNode) {
            [self startHoverTimerForNode:targetNode];
        }

        // Accept drops on playlists (tracks append to end regardless of drop position)
        if (targetNode && targetNode.nodeType == TreeNodeTypePlaylist) {
            // Option key: Copy (leave source unchanged)
            // No modifier: Move (source should remove tracks after drop)
            BOOL optionKeyHeld = ([NSEvent modifierFlags] & NSEventModifierFlagOption) != 0;
            return optionKeyHeld ? NSDragOperationCopy : NSDragOperationMove;
        }
        // Folders: hover-expand only, no drop accepted
        return NSDragOperationNone;
    }

    // A JL component's track list, or files from Finder: both append to a playlist. Only the types are looked at
    // here, so no file promise is read while the drag moves.
    if ([pb.types containsObject:jl_pb::kEntities] || [pb.types containsObject:NSPasteboardTypeFileURL]) {
        // Fallback: set drag flag if draggingEntered wasn't called
        if (!_hasDragSource) {
            _hasDragSource = YES;
        }

        if (targetNode != _dragHoveredNode) {
            [self startHoverTimerForNode:targetNode];
        }

        // Tracks append to the end of a playlist; folders only hover-expand
        if (targetNode && targetNode.nodeType == TreeNodeTypePlaylist) {
            return NSDragOperationCopy;
        }
        return NSDragOperationNone;
    }

    // Handle internal plorg node drops (existing behavior)
    if ([pb.types containsObject:PlorgNodePasteboardType]) {
        [self cancelHoverTimer];  // No hover for internal drags

        // Only allow drops on folders or at root
        if (item && ![(TreeNode *)item isFolder]) {
            return NSDragOperationNone;
        }
        return NSDragOperationMove;
    }

    return NSDragOperationNone;
}

- (BOOL)outlineView:(NSOutlineView *)outlineView acceptDrop:(id<NSDraggingInfo>)info item:(id)item childIndex:(NSInteger)index {
    [self cancelHoverTimer];
    // [plorg drop log] begin (temporary, revert before merge)
    PlorgDropLog([NSString stringWithFormat:@"accept: target=%@ %@",
                  !item ? @"root" : (((TreeNode *)item).nodeType == TreeNodeTypePlaylist ? @"playlist" : @"folder"),
                  PlorgDropLogTypes(info)]);
    // [plorg drop log] end
    // Note: flushPendingExpansionSave handled by draggingEnded: (called after every drag)

    NSPasteboard *pb = info.draggingPasteboard;
    TreeNode *targetNode = (TreeNode *)item;

    if ([pb.types containsObject:SimPlaylistPasteboardType]) {
        return [self handleSimPlaylistDrop:info targetNode:targetNode];
    }

    if ([pb.types containsObject:PlorgNodePasteboardType]) {
        return [self handleInternalDrop:info targetNode:targetNode index:index];
    }

    // The entities first: they name each track's location and subsong, so no file promise is read. With no
    // location among them, the drop goes on to the file URL.
    if ([pb.types containsObject:jl_pb::kEntities]) {
        const std::optional<jl_pb::OrderedDrop> drop = jl_pb::readEntities(pb);
        // [plorg drop log] begin (temporary, revert before merge)
        if (drop) {
            PlorgDropLog([NSString stringWithFormat:@"entities read: locations=%lu allLocal=%d rejected=%lu",
                          (unsigned long)drop->locations.count, drop->allLocal ? 1 : 0, (unsigned long)drop->rejected]);
        } else {
            PlorgDropLog(@"entities read: none declared");
        }
        // [plorg drop log] end
        if (drop && drop->locations.count > 0) {
            return [self handleDroppedLocations:drop->locations
                                       subsongs:drop->subsongs
                                       allLocal:drop->allLocal
                                     targetNode:targetNode];
        }
    }

    if ([pb.types containsObject:NSPasteboardTypeFileURL]) {
        return [self handleFileDrop:info targetNode:targetNode];
    }

    return NO;
}

// A JL component's track list (jl_pasteboard.h), appended to the target playlist in the drag's order. Local tracks
// are added as they are, location and subsong, so nothing on a share is read; a list with anything else is imported
// as URLs, as the header says. Share tracks go through the link when that option is on.
- (BOOL)handleDroppedLocations:(NSArray<NSString *> *)locations
                      subsongs:(NSArray<NSNumber *> *)subsongs
                      allLocal:(BOOL)allLocal
                    targetNode:(TreeNode *)targetNode {
    if (!targetNode || targetNode.nodeType != TreeNodeTypePlaylist) return NO;
    if (locations.count == 0 || subsongs.count != locations.count) return NO;

    NSString *targetFoobarName = [self.treeModel foobarNameForNode:targetNode];
    if (targetFoobarName.length == 0) return NO;

    @try {
        auto pm = playlist_manager::get();
        const t_size target = pm->find_playlist([targetFoobarName UTF8String], pfc_infinite);
        if (target == pfc_infinite) {
            FB2K_console_formatter() << "[Plorg] Drop target has no foobar2000 playlist: "
                                      << [targetFoobarName UTF8String];
            return NO;
        }

        if (!allLocal) return PlorgImportDroppedPaths(locations, targetFoobarName);

        // A changed location comes back as a POSIX path, and handle_create takes foobar2000 paths
        NSArray<NSString *> *linked = PlorgLinkPathsTranslate(locations);
        metadb_handle_list handles;
        auto mdb = metadb::get();
        for (NSUInteger i = 0; i < locations.count; i++) {
            NSString *path = linked[i];
            NSString *location = [path isEqualToString:locations[i]] ? path : [@"file://" stringByAppendingString:path];
            const char *utf8 = location.UTF8String;
            if (!utf8 || !*utf8) continue;
            metadb_handle_ptr handle;
            mdb->handle_create(handle, make_playable_location(utf8, subsongs[i].unsignedIntValue));
            if (handle.is_valid()) handles.add_item(handle);
        }
        if (handles.get_count() == 0) return NO;

        // Append to the end, selecting the added tracks, as the other drops do
        pm->playlist_insert_items(target, pm->playlist_get_item_count(target), handles, pfc::bit_array_true());
        FB2K_console_formatter() << "[Plorg] Added " << handles.get_count()
                                  << " dropped tracks to playlist: " << [targetFoobarName UTF8String];

        NSInteger row = [self.outlineView rowForItem:targetNode];
        if (row >= 0) {
            [self.outlineView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row]
                                        columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.outlineView.numberOfColumns)]];
        }
        return YES;
    } @catch (...) {
        FB2K_console_formatter() << "[Plorg] Failed to handle a dropped track list";
        return NO;
    }
}

- (BOOL)handleFileDrop:(id<NSDraggingInfo>)info targetNode:(TreeNode *)targetNode {
    if (!targetNode || targetNode.nodeType != TreeNodeTypePlaylist) {
        return NO;
    }

    NSPasteboard *pasteboard = info.draggingPasteboard;
    NSArray<NSURL *> *urls = [pasteboard readObjectsForClasses:@[[NSURL class]]
                                                       options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    // [plorg drop log] begin (temporary, revert before merge)
    {
        NSUInteger fileURLs = 0;
        for (NSURL *url in urls) if (url.isFileURL && url.path.length > 0) fileURLs++;
        PlorgDropLog([NSString stringWithFormat:@"file read: urls=%lu file urls with a path=%lu", (unsigned long)urls.count,
                      (unsigned long)fileURLs]);
    }
    // [plorg drop log] end
    if (urls.count == 0) {
        return NO;
    }

    NSString *targetFoobarName = [self.treeModel foobarNameForNode:targetNode];
    if (targetFoobarName.length == 0) {
        return NO;
    }

    @try {
        // The playlist must already exist in foobar2000 for the import to land
        auto pm = playlist_manager::get();
        if (pm->find_playlist([targetFoobarName UTF8String], pfc_infinite) == pfc_infinite) {
            FB2K_console_formatter() << "[Plorg] Drop target has no foobar2000 playlist: "
                                      << [targetFoobarName UTF8String];
            return NO;
        }

        NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:urls.count];
        for (NSURL *url in urls) {
            if (url.isFileURL && url.path.length > 0) [paths addObject:url.path];
        }
        return PlorgImportDroppedPaths(paths, targetFoobarName);
    } @catch (...) {
        FB2K_console_formatter() << "[Plorg] Failed to handle file drop";
        return NO;
    }
}

- (BOOL)handleSimPlaylistDrop:(id<NSDraggingInfo>)info targetNode:(TreeNode *)targetNode {
    if (!targetNode || targetNode.nodeType != TreeNodeTypePlaylist) {
        return NO;
    }

    // Use cached row indices (captured at drag entry, before any playlist switching)
    // This is critical because SimPlaylist uses lazy pasteboard providers
    NSArray<NSNumber*> *rowIndices = _cachedDragRowIndices;
    if (!rowIndices || rowIndices.count == 0) {
        return NO;
    }

    @try {
        auto pm = playlist_manager::get();

        // Use captured source playlist (from drag entry), not current active playlist
        // (active may have changed during hover-to-activate)
        if (!_hasDragSource || _dragSourcePlaylistIndex == pfc_infinite) {
            return NO;
        }
        size_t sourcePlaylistIndex = _dragSourcePlaylistIndex;
        NSString *targetFoobarName = [self.treeModel foobarNameForNode:targetNode];
        size_t targetPlaylistIndex = targetFoobarName ? pm->find_playlist([targetFoobarName UTF8String], pfc_infinite) : pfc_infinite;

        if (targetPlaylistIndex == pfc_infinite) {
            return NO;
        }

        // Build bit_array for selected rows WITH BOUNDS CHECKING
        size_t sourceItemCount = pm->playlist_get_item_count(sourcePlaylistIndex);
        if (sourceItemCount == 0) {
            return NO;
        }

        pfc::bit_array_bittable selection(sourceItemCount);
        size_t validCount = 0;
        for (NSNumber *index in rowIndices) {
            if (![index isKindOfClass:[NSNumber class]]) {
                return NO;
            }
            size_t idx = index.unsignedIntegerValue;
            if (idx < sourceItemCount) {
                selection.set(idx, true);
                validCount++;
            }
            // Silently ignore out-of-bounds indices (stale from playlist modification)
        }

        if (validCount == 0) {
            return NO;
        }

        // Get tracks from source playlist
        metadb_handle_list tracks;
        pm->playlist_get_items(sourcePlaylistIndex, tracks, selection);

        if (tracks.get_count() == 0) {
            return NO;
        }

        // Add tracks to target playlist, selecting newly added items
        size_t insertPosition = pm->playlist_get_item_count(targetPlaylistIndex);
        pm->playlist_insert_items(targetPlaylistIndex, insertPosition, tracks, pfc::bit_array_true());

        // Refresh the target node's row to update the displayed count
        NSInteger row = [self.outlineView rowForItem:targetNode];
        if (row >= 0) {
            [self.outlineView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row]
                                       columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.outlineView.numberOfColumns)]];
        }

        return YES;
    } @catch (...) {
        FB2K_console_formatter() << "[Plorg] Failed to handle SimPlaylist drop";
        return NO;
    }
}

- (BOOL)handleInternalDrop:(id<NSDraggingInfo>)info targetNode:(TreeNode *)targetNode index:(NSInteger)index {
    NSPasteboard *pasteboard = info.draggingPasteboard;
    NSData *data = [pasteboard dataForType:PlorgNodePasteboardType];
    if (!data) return NO;

    NSArray *paths = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSArray class] fromData:data error:nil];
    if (!paths || paths.count == 0) return NO;

    BOOL encodingEnabled = plorg_config::getConfigBool(plorg_config::kPathEncodedNames,
                                                        plorg_config::kDefaultPathEncodedNames);

    TreeNode *targetFolder = targetNode;  // nil means root
    NSInteger targetIndex = (index == NSOutlineViewDropOnItemIndex) ? 0 : index;

    // Capture old foobar names before move (if encoding is ON)
    NSMutableDictionary<NSValue *, NSString *> *oldNames = nil;
    if (encodingEnabled) {
        oldNames = [NSMutableDictionary dictionary];
        self.treeModel.migrationGeneration++;
    }

    // Find and move each dragged node
    for (NSString *path in paths) {
        TreeNode *node = [self findNodeByPath:path];
        if (!node) continue;

        // Don't allow dropping a folder into itself or its descendants
        if (node.isFolder && targetFolder) {
            TreeNode *check = targetFolder;
            BOOL isDescendant = NO;
            while (check) {
                if (check == node) {
                    isDescendant = YES;
                    break;
                }
                check = check.parent;
            }
            if (isDescendant) continue;
        }

        // Capture old names before move
        if (encodingEnabled) {
            if (node.isFolder) {
                [self collectFoobarNames:node.children into:oldNames];
            } else {
                NSString *foobarName = [self.treeModel foobarNameForNode:node];
                if (foobarName) {
                    NSValue *key = [NSValue valueWithNonretainedObject:node];
                    oldNames[key] = foobarName;
                }
            }
        }

        [self.treeModel moveNode:node toParent:targetFolder atIndex:targetIndex];
        targetIndex++;  // Adjust for next item
    }

    // Rename foobar2000 playlists to match new paths
    if (encodingEnabled && oldNames.count > 0) {
        [self renameFoobarPlaylistsFromOldNames:oldNames];
    }

    [self.outlineView reloadData];
    return YES;
}

#pragma mark - PlorgOutlineViewDelegate

- (void)outlineView:(NSOutlineView *)outlineView draggingEntered:(id<NSDraggingInfo>)sender {
    // Set flag to block selection changes via selectionShouldChangeInOutlineView:
    _hasDragSource = YES;
    // [plorg drop log] begin (temporary, revert before merge)
    PlorgDropLog([@"entered: " stringByAppendingString:PlorgDropLogTypes(sender)]);
    // [plorg drop log] end
}

- (void)outlineView:(NSOutlineView *)outlineView draggingExited:(id<NSDraggingInfo>)sender {
    [self cancelHoverTimer];
    // Don't clear _hasDragSource here - drag may re-enter
    // Cleanup happens in draggingEnded which is called when drag completes
}

- (void)performDragCleanup {
    [self cancelHoverTimer];
    [self flushPendingExpansionSave];

    // Clear drag source tracking - allows selection changes to proceed normally again
    _hasDragSource = NO;
    _dragSourcePlaylistIndex = pfc_infinite;
    _cachedDragRowIndices = nil;
    _preDragSelection = nil;

    // Force complete rebuild to clear any lingering visual state
    // Preserve current selection across reload
    NSIndexSet *currentSelection = [self.outlineView.selectedRowIndexes copy];
    [self.outlineView reloadData];
    if (currentSelection.count > 0) {
        [self.outlineView selectRowIndexes:currentSelection byExtendingSelection:NO];
    }
}

- (void)outlineView:(NSOutlineView *)outlineView draggingEnded:(id<NSDraggingInfo>)sender {
    // [plorg drop log] begin (temporary, revert before merge)
    if (g_dropLogValidated) PlorgDropLog(@"ended");
    g_dropLogValidated = NO;
    // [plorg drop log] end
    [self performDragCleanup];
}

- (TreeNode *)findNodeByPath:(NSString *)path {
    return [self findNodeByPath:path inNodes:self.treeModel.rootNodes];
}

- (TreeNode *)findNodeByPath:(NSString *)path inNodes:(NSArray<TreeNode *> *)nodes {
    for (TreeNode *node in nodes) {
        if ([node.path isEqualToString:path]) {
            return node;
        }
        if (node.isFolder && node.children.count > 0) {
            TreeNode *found = [self findNodeByPath:path inNodes:node.children];
            if (found) return found;
        }
    }
    return nil;
}

#pragma mark - Inline Editing

- (void)startEditingNode:(TreeNode *)node {
    NSInteger row = [self.outlineView rowForItem:node];
    NSInteger column = [self.outlineView columnWithIdentifier:@"NameColumn"];
    if (row < 0 || column < 0) return;

    // New Playlist / New Folder call this right after reloadData, before the table
    // has made the new row's view. Lay out first so the row is on screen, then let
    // the table make the view instead of giving up on a nil one.
    [self.outlineView scrollRowToVisible:row];
    [self.outlineView layoutSubtreeIfNeeded];
    NSTableCellView *cellView = [self.outlineView viewAtColumn:column row:row makeIfNecessary:YES];
    NSTextField *textField = cellView.textField;
    if (!textField.editable || !textField.window) return;

    self.editingNode = node;
    textField.stringValue = leafNameForNode(node);
    // selectText: makes the field first responder through its window and selects the
    // whole name, so typing replaces it. Return or a click elsewhere commits the text
    // (controlTextDidEndEditing:); committing it unchanged keeps the default name.
    [textField selectText:nil];
}

#pragma mark - NSTextFieldDelegate

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    NSTextField *textField = notification.object;
    TreeNode *node = objc_getAssociatedObject(textField, kTreeNodeKey);
    if (!node) return;

    NSString *newName = [textField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    NSString *currentLeafName = leafNameForNode(node);

    // Validate name
    if (newName.length == 0) {
        // Restore display name
        textField.stringValue = currentLeafName;
        return;
    }

    if ([newName isEqualToString:currentLeafName]) {
        // No change — but fix the stored name if it had a stale prefix
        if (![currentLeafName isEqualToString:node.name]) {
            node.name = currentLeafName;
            [self.treeModel saveToConfig];
        }
        self.editingNode = nil;
        return;
    }

    BOOL encodingEnabled = plorg_config::getConfigBool(plorg_config::kPathEncodedNames,
                                                        plorg_config::kDefaultPathEncodedNames);

    // Capture old foobar2000 names before changing node.name
    NSString *oldFoobarName = nil;
    NSMutableDictionary<NSValue *, NSString *> *oldDescendantNames = nil;

    if (!node.isFolder) {
        oldFoobarName = [self.treeModel foobarNameForNode:node];
    } else if (encodingEnabled) {
        // Folder rename: capture all descendant playlist foobar names
        oldDescendantNames = [NSMutableDictionary dictionary];
        [self collectFoobarNames:node.children into:oldDescendantNames];
        self.treeModel.migrationGeneration++;
    }

    node.name = newName;

    // If it's a playlist, rename in foobar2000 too
    if (!node.isFolder && oldFoobarName) {
        @try {
            auto pm = playlist_manager::get();
            t_size index = pm->find_playlist([oldFoobarName UTF8String], pfc_infinite);
            if (index != pfc_infinite) {
                NSString *newFoobarName = [self.treeModel foobarNameForNode:node];
                [self.treeModel renameFoobarPlaylistAtIndex:index toName:newFoobarName];
            }
        } @catch (...) {
            FB2K_console_formatter() << "[Plorg] Failed to rename playlist";
        }
    }

    // If it's a folder and encoding is ON, rename all descendant playlists
    if (node.isFolder && encodingEnabled && oldDescendantNames.count > 0) {
        [self renameFoobarPlaylistsFromOldNames:oldDescendantNames];
    }

    [self.treeModel saveToConfig];
    self.editingNode = nil;
}

- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)fieldEditor {
    return YES;  // Always allow ending edit
}

#pragma mark - Path Encoding Helpers

- (void)collectFoobarNames:(NSArray<TreeNode *> *)nodes into:(NSMutableDictionary<NSValue *, NSString *> *)dict {
    for (TreeNode *node in nodes) {
        if (node.isFolder) {
            [self collectFoobarNames:node.children into:dict];
        } else {
            NSString *foobarName = [self.treeModel foobarNameForNode:node];
            if (foobarName) {
                NSValue *key = [NSValue valueWithNonretainedObject:node];
                dict[key] = foobarName;
            }
        }
    }
}

- (void)renameFoobarPlaylistsFromOldNames:(NSDictionary<NSValue *, NSString *> *)oldNames {
    @try {
        auto pm = playlist_manager::get();
        for (NSValue *key in oldNames) {
            TreeNode *node = [key nonretainedObjectValue];
            NSString *oldFoobarName = oldNames[key];
            NSString *newFoobarName = [self.treeModel foobarNameForNode:node];

            if (!newFoobarName || [oldFoobarName isEqualToString:newFoobarName]) continue;

            t_size index = pm->find_playlist([oldFoobarName UTF8String], pfc_infinite);
            if (index == pfc_infinite) continue;

            [self.treeModel renameFoobarPlaylistAtIndex:index toName:newFoobarName];
        }
    } @catch (...) {
        FB2K_console_formatter() << "[Plorg] Failed to rename descendant playlists";
    }
}


#pragma mark - Import/Export

- (IBAction)importFromYAML:(id)sender {
    // Capture selected item before opening panel
    TreeNode *selectedNode = [self.outlineView itemAtRow:self.outlineView.clickedRow];
    if (!selectedNode) {
        selectedNode = [self.outlineView itemAtRow:self.outlineView.selectedRow];
    }

    NSOpenPanel *openPanel = [NSOpenPanel openPanel];
    openPanel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"yaml"], [UTType typeWithFilenameExtension:@"yml"]];
    openPanel.title = @"Import Playlist Tree from YAML";
    openPanel.message = @"Select a YAML file exported from foo_plorg";

    __weak typeof(self) weakSelf = self;
    [openPanel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse result) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || result != NSModalResponseOK) return;

        @try {
            NSError *error = nil;
            NSString *yaml = [NSString stringWithContentsOfURL:openPanel.URL encoding:NSUTF8StringEncoding error:&error];
            if (error) {
                FB2K_console_formatter() << "[Plorg] Failed to read YAML file: " << [[error localizedDescription] UTF8String];
                return;
            }

            FB2K_console_formatter() << "[Plorg] Reading YAML file: " << [[openPanel.URL path] UTF8String];
            FB2K_console_formatter() << "[Plorg] YAML length: " << yaml.length << " chars";

            // Parse YAML into nodes
            NSArray<TreeNode *> *parsedNodes = [PlorgTreeYamlCodec parseNodeList:yaml];
            FB2K_console_formatter() << "[Plorg] Parsed " << parsedNodes.count << " root nodes from YAML";

            if (parsedNodes.count == 0) {
                FB2K_console_formatter() << "[Plorg] No nodes parsed from YAML";
                return;
            }

            // Insert at appropriate location
            NSInteger imported = 0;
            if (selectedNode && selectedNode.isFolder) {
                // Insert inside folder
                for (TreeNode *node in parsedNodes) {
                    [selectedNode addChild:node];
                    imported++;
                }
            } else if (selectedNode) {
                // Insert after selected item
                TreeNode *parent = selectedNode.parent;
                NSInteger index = parent ? [parent.children indexOfObject:selectedNode] : [strongSelf.treeModel.rootNodes indexOfObject:selectedNode];
                if (index != NSNotFound) {
                    for (NSInteger i = parsedNodes.count - 1; i >= 0; i--) {
                        TreeNode *node = parsedNodes[i];
                        if (parent) {
                            [parent insertChild:node atIndex:index + 1];
                        } else {
                            [strongSelf.treeModel insertRootNode:node atIndex:index + 1];
                        }
                        imported++;
                    }
                }
            } else {
                // No selection - add to root
                for (TreeNode *node in parsedNodes) {
                    [strongSelf.treeModel addRootNode:node];
                    imported++;
                }
            }

            [strongSelf.treeModel saveToConfig];
            [strongSelf reloadTree];

            FB2K_console_formatter() << "[Plorg] Imported " << imported << " items from YAML";
        } @catch (NSException *e) {
            FB2K_console_formatter() << "[Plorg] Failed to import from YAML: " << [[e reason] UTF8String];
        } @catch (...) {
            FB2K_console_formatter() << "[Plorg] Failed to import from YAML (unknown error)";
        }
    }];
}

- (IBAction)importFromStrawberry:(id)sender {
    // Capture selected folder before any operations
    TreeNode *selectedNode = [self.outlineView itemAtRow:self.outlineView.clickedRow];
    if (!selectedNode) {
        selectedNode = [self.outlineView itemAtRow:self.outlineView.selectedRow];
    }
    TreeNode *targetFolder = (selectedNode && selectedNode.isFolder) ? selectedNode : nil;

    NSString *dbPath = [@"~/Library/Application Support/Strawberry/Strawberry/strawberry.db" stringByExpandingTildeInPath];

    if (![[NSFileManager defaultManager] fileExistsAtPath:dbPath]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Strawberry Not Found";
        alert.informativeText = @"Could not find Strawberry database at the expected location.";
        [alert runModal];
        return;
    }

    // Show preview dialog
    self.strawberryPreviewController = [[StrawberryImportPreviewController alloc] init];
    self.strawberryPreviewController.delegate = self;
    self.strawberryPreviewController.targetFolder = targetFolder;

    __weak typeof(self) weakSelf = self;
    [self.view.window beginSheet:self.strawberryPreviewController.window completionHandler:^(NSModalResponse returnCode) {
        weakSelf.strawberryPreviewController = nil;
    }];

    // Load data after sheet is shown
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf.strawberryPreviewController loadFromStrawberryDatabase];
    });
}

#pragma mark - StrawberryImportPreviewDelegate

- (void)strawberryImportDidComplete:(NSArray<StrawberryPlaylistItem *> *)selectedPlaylists
                       targetFolder:(TreeNode *)targetFolder {
    if (selectedPlaylists.count == 0) {
        return;
    }

    FB2K_console_formatter() << "[Plorg] Importing " << selectedPlaylists.count << " playlists from Strawberry...";

    // Suppress outline view callbacks during import to prevent dangling pointer crashes
    self.isImporting = YES;
    [self.outlineView reloadData];

    NSMutableDictionary<NSString *, TreeNode *> *folders = [NSMutableDictionary dictionary];
    NSInteger imported = 0;
    NSInteger tracksQueued = 0;

    auto pm = playlist_manager::get();

    for (StrawberryPlaylistItem *item in selectedPlaylists) {
        // First add to plorg tree (to establish path for encoding)
        TreeNode *playlist = [TreeNode playlistWithName:item.name];

        if (item.uiPath.length > 0) {
            // Create folder hierarchy if needed (inside target folder if selected)
            TreeNode *parentFolder = [self getOrCreateFolderPath:item.uiPath folders:folders baseFolder:targetFolder];
            [parentFolder addChild:playlist];
        } else {
            // No path - add to target folder or root
            if (targetFolder) {
                [targetFolder addChild:playlist];
            } else {
                [self.treeModel addRootNode:playlist];
            }
        }

        // Now compute the foobar name (may be path-encoded)
        NSString *foobarName = [self.treeModel foobarNameForNode:playlist];

        // Create foobar2000 playlist with the (possibly encoded) name
        t_size newPlaylistIndex = pfc_infinite;
        @try {
            newPlaylistIndex = pm->create_playlist([foobarName UTF8String], pfc_infinite, pfc_infinite);
        } @catch (...) {
            FB2K_console_formatter() << "[Plorg] Failed to create playlist: " << [foobarName UTF8String];
            // Remove from tree since foobar2000 creation failed
            [playlist.parent removeChild:playlist];
            continue;
        }

        if (newPlaylistIndex == pfc_infinite) {
            // Remove from tree since foobar2000 creation failed
            [playlist.parent removeChild:playlist];
            continue;
        }

        // Add tracks asynchronously using process_locations_async
        if (item.trackPaths.count > 0) {
            addTracksToPlaylistAsync(newPlaylistIndex, [foobarName UTF8String], item.trackPaths);
            tracksQueued += item.trackPaths.count;
        }

        imported++;
    }

    // Re-enable outline view callbacks
    self.isImporting = NO;
    [self reloadTree];
    [self.treeModel saveToConfig];

    FB2K_console_formatter() << "[Plorg] Imported " << imported << " playlists with " << tracksQueued << " tracks from Strawberry (loading async)";
}

- (void)strawberryImportDidCancel {
    FB2K_console_formatter() << "[Plorg] Strawberry import cancelled";
}

- (TreeNode *)getOrCreateFolderPath:(NSString *)path folders:(NSMutableDictionary<NSString *, TreeNode *> *)folders baseFolder:(TreeNode *)baseFolder {
    if (folders[path]) {
        return folders[path];
    }

    NSArray *components = [path componentsSeparatedByString:@"/"];
    TreeNode *current = baseFolder;  // Start from base folder if provided
    NSString *currentPath = @"";

    for (NSString *component in components) {
        if (component.length == 0) continue;

        currentPath = currentPath.length > 0 ?
            [currentPath stringByAppendingFormat:@"/%@", component] : component;

        if (folders[currentPath]) {
            current = folders[currentPath];
        } else {
            TreeNode *folder = [TreeNode folderWithName:component];
            folder.isExpanded = YES;
            folders[currentPath] = folder;

            if (current) {
                // Check if folder already exists in current
                TreeNode *existing = nil;
                for (TreeNode *child in current.children) {
                    if (child.isFolder && [child.name isEqualToString:component]) {
                        existing = child;
                        break;
                    }
                }
                if (existing) {
                    folders[currentPath] = existing;
                    current = existing;
                    continue;
                }
                [current addChild:folder];
            } else {
                // Check if folder already exists at root
                TreeNode *existing = nil;
                for (TreeNode *node in self.treeModel.rootNodes) {
                    if (node.isFolder && [node.name isEqualToString:component]) {
                        existing = node;
                        break;
                    }
                }
                if (existing) {
                    folders[currentPath] = existing;
                    current = existing;
                    continue;
                }
                [self.treeModel addRootNode:folder];
            }
            current = folder;
        }
    }

    return current;
}

#pragma mark - DeaDBeeF Import

- (IBAction)importFromDeaDBeeF:(id)sender {
    // Capture insertion point before showing alert
    NSInteger clickedRow = [self.outlineView clickedRow];
    NSInteger selectedRow = clickedRow >= 0 ? clickedRow : [self.outlineView selectedRow];
    TreeNode *targetFolder = nil;

    if (selectedRow >= 0) {
        TreeNode *node = [self.outlineView itemAtRow:selectedRow];
        if (node.isFolder) {
            targetFolder = node;
        } else if (node.parent) {
            targetFolder = node.parent;
        }
    }

    NSString *deadbeefPath = [@"~/Library/Preferences/deadbeef" stringByExpandingTildeInPath];
    NSString *playlistsPath = [deadbeefPath stringByAppendingPathComponent:@"playlists"];
    NSString *configPath = [deadbeefPath stringByAppendingPathComponent:@"config"];

    if (![[NSFileManager defaultManager] fileExistsAtPath:playlistsPath]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"DeaDBeeF Not Found";
        alert.informativeText = @"Could not find DeaDBeeF playlists at ~/Library/Preferences/deadbeef/playlists";
        [alert runModal];
        return;
    }

    // Load playlist names from config
    NSMutableDictionary<NSNumber *, NSString *> *playlistNames = [NSMutableDictionary dictionary];
    NSString *config = [NSString stringWithContentsOfFile:configPath encoding:NSUTF8StringEncoding error:nil];
    if (config) {
        for (NSString *line in [config componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
            // Format: playlist.tab.00000 Name
            if ([line hasPrefix:@"playlist.tab."]) {
                NSRange spaceRange = [line rangeOfString:@" "];
                if (spaceRange.location != NSNotFound) {
                    NSString *key = [line substringWithRange:NSMakeRange(13, spaceRange.location - 13)];
                    NSString *name = [line substringFromIndex:spaceRange.location + 1];
                    NSInteger index = [key integerValue];
                    playlistNames[@(index)] = name;
                }
            }
        }
    }

    FB2K_console_formatter() << "[Plorg] Found " << playlistNames.count << " DeaDBeeF playlist names";

    // Find all .dbpl files
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:playlistsPath error:nil];
    NSMutableArray<NSString *> *dbplFiles = [NSMutableArray array];
    for (NSString *file in files) {
        if ([file hasSuffix:@".dbpl"]) {
            [dbplFiles addObject:file];
        }
    }

    FB2K_console_formatter() << "[Plorg] Found " << dbplFiles.count << " DeaDBeeF playlist files";

    auto pm = playlist_manager::get();
    NSInteger imported = 0;
    NSInteger tracksImported = 0;

    for (NSString *dbplFile in dbplFiles) {
        NSString *baseName = [dbplFile stringByDeletingPathExtension];
        NSInteger playlistIndex = [baseName integerValue];
        NSString *playlistName = playlistNames[@(playlistIndex)];
        if (!playlistName) {
            playlistName = [NSString stringWithFormat:@"DeaDBeeF Playlist %ld", (long)playlistIndex];
        }

        // Check if playlist already exists in foobar2000
        BOOL existsInFoobar = NO;
        t_size existingCount = pm->get_playlist_count();
        for (t_size i = 0; i < existingCount; i++) {
            pfc::string8 existingName;
            pm->playlist_get_name(i, existingName);
            if ([playlistName isEqualToString:[NSString stringWithUTF8String:existingName.c_str()]]) {
                existsInFoobar = YES;
                break;
            }
        }

        if (existsInFoobar) {
            FB2K_console_formatter() << "[Plorg] Skipping existing playlist: " << [playlistName UTF8String];
            continue;
        }

        NSString *dbplPath = [playlistsPath stringByAppendingPathComponent:dbplFile];
        NSArray<NSString *> *paths = [self parseDeaDBeeF:dbplPath];

        // Create foobar2000 playlist
        t_size newPlaylistIndex = pm->create_playlist([playlistName UTF8String], pfc_infinite, pfc_infinite);
        if (newPlaylistIndex != pfc_infinite && paths.count > 0) {
            // Add tracks asynchronously using process_locations_async
            addTracksToPlaylistAsync(newPlaylistIndex, [playlistName UTF8String], paths);
            tracksImported += paths.count;
        }

        // Add to tree if not already there
        if (![self.treeModel findPlaylistWithName:playlistName]) {
            TreeNode *playlist = [TreeNode playlistWithName:playlistName];
            if (targetFolder) {
                [targetFolder addChild:playlist];
            } else {
                [self.treeModel addRootNode:playlist];
            }
            imported++;
        }
    }

    [self reloadTree];
    [self.treeModel saveToConfig];

    FB2K_console_formatter() << "[Plorg] Imported " << imported << " playlists with " << tracksImported << " tracks from DeaDBeeF (loading async)";
}

- (NSArray<NSString *> *)parseDeaDBeeF:(NSString *)dbplPath {
    NSData *data = [NSData dataWithContentsOfFile:dbplPath];
    if (!data || data.length < 12) return @[];

    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger length = data.length;

    // Check magic "DBPL"
    if (bytes[0] != 'D' || bytes[1] != 'B' || bytes[2] != 'P' || bytes[3] != 'L') {
        FB2K_console_formatter() << "[Plorg] Invalid DBPL magic in file: " << [dbplPath UTF8String];
        return @[];
    }

    // Track count at bytes 6-9 (uint32_t little-endian)
    uint32_t trackCount = bytes[6] | (bytes[7] << 8) | (bytes[8] << 16) | (bytes[9] << 24);
    FB2K_console_formatter() << "[Plorg] DBPL header says " << trackCount << " tracks";

    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    BOOL loggedMalformed = NO;

    // Search for ":URI" pattern followed by path length and path
    // Format: 04 00 ':' 'U' 'R' 'I' LL LL '/' ...
    // Where 04 00 is the key length (4 bytes for ":URI")
    // LL LL is the value length (2 bytes little-endian)
    for (NSUInteger pos = 10; pos + 8 < length; pos++) {
        // Look for ":URI" key pattern
        if (bytes[pos] == 0x04 && bytes[pos + 1] == 0x00 &&
            bytes[pos + 2] == ':' && bytes[pos + 3] == 'U' &&
            bytes[pos + 4] == 'R' && bytes[pos + 5] == 'I') {

            // Read path length (2 bytes little-endian after ":URI")
            NSUInteger lenPos = pos + 6;
            if (lenPos + 2 > length) break;

            uint16_t pathLen = bytes[lenPos] | (bytes[lenPos + 1] << 8);
            NSUInteger pathStart = lenPos + 2;

            if (pathLen > 0 && pathLen < 4096 && pathStart + pathLen <= length) {
                // Check if it starts with /
                if (bytes[pathStart] == '/') {
                    NSString *path = [[NSString alloc] initWithBytes:&bytes[pathStart]
                                                              length:pathLen
                                                            encoding:NSUTF8StringEncoding];
                    if (path && [path hasPrefix:@"/"]) {
                        [paths addObject:path];
                    }
                }
                // Skip past this :URI entry to avoid finding it again
                pos = pathStart + pathLen - 1;
            } else {
                if (!loggedMalformed) {
                    FB2K_console_formatter() << "[Plorg] Skipped malformed :URI entries in DBPL file: " << [dbplPath UTF8String];
                    loggedMalformed = YES;
                }
            }
        }
    }

    FB2K_console_formatter() << "[Plorg] Parsed " << paths.count << " paths from DBPL (expected " << trackCount << ")";
    return paths;
}

#pragma mark - Vox Import

- (IBAction)importFromVox:(id)sender {
    // Capture insertion point before showing alert
    NSInteger clickedRow = [self.outlineView clickedRow];
    NSInteger selectedRow = clickedRow >= 0 ? clickedRow : [self.outlineView selectedRow];
    TreeNode *targetFolder = nil;

    if (selectedRow >= 0) {
        TreeNode *node = [self.outlineView itemAtRow:selectedRow];
        if (node.isFolder) {
            targetFolder = node;
        } else if (node.parent) {
            targetFolder = node.parent;
        }
    }

    NSString *voxDbPath = [@"~/Library/Containers/com.coppertino.Vox/Data/Library/Application Support/Vox/voxdb.storedata" stringByExpandingTildeInPath];

    if (![[NSFileManager defaultManager] fileExistsAtPath:voxDbPath]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Vox Not Found";
        alert.informativeText = @"Could not find Vox database at ~/Library/Containers/com.coppertino.Vox";
        [alert runModal];
        return;
    }

    sqlite3 *db;
    if (sqlite3_open_v2([voxDbPath fileSystemRepresentation], &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, NULL) != SQLITE_OK) {
        FB2K_console_formatter() << "[Plorg] Failed to open Vox database";
        return;
    }

    // Get playlists (Z_ENT=8, but skip generic "Playlist" names)
    sqlite3_stmt *stmt;
    const char *playlistQuery = "SELECT Z_PK, ZNAME FROM ZVXLOCALOBJECT WHERE Z_ENT = 8 AND ZNAME != 'Playlist'";

    if (sqlite3_prepare_v2(db, playlistQuery, -1, &stmt, NULL) != SQLITE_OK) {
        FB2K_console_formatter() << "[Plorg] Failed to query Vox playlists";
        sqlite3_close(db);
        return;
    }

    auto pm = playlist_manager::get();
    NSInteger imported = 0;
    NSInteger tracksImported = 0;

    while (sqlite3_step(stmt) == SQLITE_ROW) {
        int playlistId = sqlite3_column_int(stmt, 0);
        const char *namePtr = (const char *)sqlite3_column_text(stmt, 1);
        if (!namePtr) continue;

        NSString *playlistName = [NSString stringWithUTF8String:namePtr];
        if (!playlistName || playlistName.length == 0) {
            FB2K_console_formatter() << "[Plorg] Vox import: skipping playlist " << playlistId << " (name failed to decode as UTF-8)";
            continue;
        }

        // Check if playlist already exists in foobar2000
        BOOL existsInFoobar = NO;
        t_size existingCount = pm->get_playlist_count();
        for (t_size i = 0; i < existingCount; i++) {
            pfc::string8 existingName;
            pm->playlist_get_name(i, existingName);
            if ([playlistName isEqualToString:[NSString stringWithUTF8String:existingName.c_str()]]) {
                existsInFoobar = YES;
                break;
            }
        }

        if (existsInFoobar) {
            FB2K_console_formatter() << "[Plorg] Skipping existing playlist: " << [playlistName UTF8String];
            continue;
        }

        // Get tracks for this playlist
        NSMutableArray<NSString *> *trackPaths = [NSMutableArray array];
        sqlite3_stmt *trackStmt;
        const char *trackQuery = "SELECT T.ZURL FROM ZVXLOCALOBJECT T JOIN Z_7TRACKS R ON T.Z_PK = R.Z_10TRACKS WHERE R.Z_7PLAYLISTS = ?";

        if (sqlite3_prepare_v2(db, trackQuery, -1, &trackStmt, NULL) == SQLITE_OK) {
            sqlite3_bind_int(trackStmt, 1, playlistId);

            while (sqlite3_step(trackStmt) == SQLITE_ROW) {
                const char *urlPtr = (const char *)sqlite3_column_text(trackStmt, 0);
                if (urlPtr) {
                    NSString *urlStr = [NSString stringWithUTF8String:urlPtr];
                    // Convert file:// URL to path
                    if ([urlStr hasPrefix:@"file://"]) {
                        NSString *path = [[NSURL URLWithString:urlStr] path];
                        if (path) {
                            [trackPaths addObject:path];
                        }
                    }
                }
            }
            sqlite3_finalize(trackStmt);
        }

        // Create foobar2000 playlist
        t_size newPlaylistIndex = pm->create_playlist([playlistName UTF8String], pfc_infinite, pfc_infinite);
        if (newPlaylistIndex != pfc_infinite && trackPaths.count > 0) {
            // Add tracks asynchronously using process_locations_async
            addTracksToPlaylistAsync(newPlaylistIndex, [playlistName UTF8String], trackPaths);
            tracksImported += trackPaths.count;
        }

        // Add to tree if not already there
        if (![self.treeModel findPlaylistWithName:playlistName]) {
            TreeNode *playlist = [TreeNode playlistWithName:playlistName];
            if (targetFolder) {
                [targetFolder addChild:playlist];
            } else {
                [self.treeModel addRootNode:playlist];
            }
            imported++;
        }
    }

    sqlite3_finalize(stmt);
    sqlite3_close(db);

    [self reloadTree];
    [self.treeModel saveToConfig];

    FB2K_console_formatter() << "[Plorg] Imported " << imported << " playlists with " << tracksImported << " tracks from Vox (loading async)";
}

- (IBAction)importFromOldPlorg:(id)sender {
    // Check if a folder is selected/clicked - import into that folder
    TreeNode *targetFolder = nil;
    NSInteger clickedRow = self.outlineView.clickedRow;
    NSInteger selectedRow = clickedRow >= 0 ? clickedRow : self.outlineView.selectedRow;
    if (selectedRow >= 0) {
        TreeNode *node = [self.outlineView itemAtRow:selectedRow];
        if (node.isFolder) {
            targetFolder = node;
        }
    }

    NSOpenPanel *openPanel = [NSOpenPanel openPanel];
    openPanel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"fth"]];
    openPanel.title = @"Import from Old foo_plorg";
    if (targetFolder) {
        openPanel.message = [NSString stringWithFormat:@"Select a theme.fth file. Contents will be imported into \"%@\".", targetFolder.name];
    } else {
        openPanel.message = @"Select a Columns UI theme file (theme.fth) containing foo_plorg data";
    }

    // Try to find Wine foobar location as default
    NSString *winePath = [@"~/Applications/Wine10-slim/drive_c/Programs/foobar2000" stringByExpandingTildeInPath];
    if ([[NSFileManager defaultManager] fileExistsAtPath:winePath]) {
        openPanel.directoryURL = [NSURL fileURLWithPath:winePath];
    }

    __weak typeof(self) weakSelf = self;
    [openPanel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse result) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || result != NSModalResponseOK) return;

        NSString *foobarDir = [[openPanel.URL path] stringByDeletingLastPathComponent];
        NSString *playlistsDir = [foobarDir stringByAppendingPathComponent:@"playlists-v2.0"];

        FB2K_console_formatter() << "[Plorg] Selected theme file: " << [[openPanel.URL path] UTF8String];
        FB2K_console_formatter() << "[Plorg] Playlists directory: " << [playlistsDir UTF8String];

        // Store paths and target folder for after mapping completes
        strongSelf.pendingThemePath = [openPanel.URL path];
        strongSelf.pendingPlaylistsDir = playlistsDir;
        strongSelf.pendingTargetFolder = targetFolder;

        // Show path mapping window
        strongSelf.pathMappingController = [[PathMappingWindowController alloc] init];
        strongSelf.pathMappingController.delegate = strongSelf;
        [strongSelf.pathMappingController beginScanningWithPlaylistsDir:playlistsDir
                                                          themeFilePath:[openPanel.URL path]];
    }];
}

#pragma mark - PathMappingWindowDelegate

- (void)pathMappingDidComplete:(PathMappingWindowController *)controller
                      mappings:(NSDictionary<NSString *, NSString *> *)mappings
                 defaultMapping:(NSString *)defaultMapping {
    FB2K_console_formatter() << "[Plorg] Path mapping complete with " << mappings.count << " drive mappings";

    // Reset import statistics before starting
    [[PlorgImportStats shared] reset];

    @try {
        NSData *data = [NSData dataWithContentsOfFile:self.pendingThemePath];
        if (!data) {
            FB2K_console_formatter() << "[Plorg] Failed to read theme.fth file";
            self.pathMappingController = nil;
            self.pendingThemePath = nil;
            self.pendingPlaylistsDir = nil;
            self.pendingTargetFolder = nil;
            return;
        }

        FB2K_console_formatter() << "[Plorg] Theme file size: " << data.length << " bytes";

        NSInteger imported = [self parseOldPlorgFromTheme:data
                                             playlistsDir:self.pendingPlaylistsDir
                                                 mappings:mappings
                                           defaultMapping:defaultMapping
                                             targetFolder:self.pendingTargetFolder];
        [self reloadTree];
        [self.treeModel saveToConfig];

        FB2K_console_formatter() << "[Plorg] Imported " << imported << " items from old foo_plorg";
    } @catch (NSException *exception) {
        FB2K_console_formatter() << "[Plorg] Failed to import from old foo_plorg: " << [[exception reason] UTF8String];
        // Reset flag and restore view state on error
        self.isImporting = NO;
        [self.treeModel saveToConfig];
        [self reloadTree];
    } @catch (...) {
        FB2K_console_formatter() << "[Plorg] Failed to import from old foo_plorg (unknown error)";
        // Reset flag and restore view state on error
        self.isImporting = NO;
        [self.treeModel saveToConfig];
        [self reloadTree];
    }

    self.pathMappingController = nil;
    self.pendingThemePath = nil;
    self.pendingPlaylistsDir = nil;
    self.pendingTargetFolder = nil;
}

- (void)pathMappingDidCancel:(PathMappingWindowController *)controller {
    FB2K_console_formatter() << "[Plorg] Path mapping cancelled";
    self.pathMappingController = nil;
    self.pendingThemePath = nil;
    self.pendingPlaylistsDir = nil;
    self.pendingTargetFolder = nil;
}

// Legacy method for backward compatibility - uses default A: -> /Volumes/music mapping
- (NSInteger)parseOldPlorgFromTheme:(NSData *)data playlistsDir:(NSString *)playlistsDir {
    return [self parseOldPlorgFromTheme:data
                           playlistsDir:playlistsDir
                               mappings:@{@"A:": @"/Volumes/music"}
                         defaultMapping:@"/Volumes/music"
                           targetFolder:nil];
}

- (NSInteger)parseOldPlorgFromTheme:(NSData *)data
                       playlistsDir:(NSString *)playlistsDir
                           mappings:(NSDictionary<NSString *, NSString *> *)mappings
                     defaultMapping:(NSString *)defaultMapping
                       targetFolder:(TreeNode *)targetFolder {
    // Suppress outline view callbacks during import to prevent dangling pointer crashes
    self.isImporting = YES;

    // Clear outline view cache before modifying tree to prevent dangling pointers
    [self.outlineView reloadData];

    // Load playlist index for UUID lookup
    NSMutableDictionary<NSString *, NSString *> *playlistIndex = [NSMutableDictionary dictionary];
    NSString *indexPath = [playlistsDir stringByAppendingPathComponent:@"index.txt"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:indexPath]) {
        NSString *indexContent = [NSString stringWithContentsOfFile:indexPath encoding:NSUTF8StringEncoding error:nil];
        // Strip BOM if present
        if (indexContent.length > 0 && [indexContent characterAtIndex:0] == 0xFEFF) {
            indexContent = [indexContent substringFromIndex:1];
        }
        for (NSString *rawLine in [indexContent componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
            // Strip whitespace (handles CRLF line endings)
            NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            NSRange colonRange = [line rangeOfString:@":"];
            if (colonRange.location != NSNotFound && colonRange.location > 0) {
                NSString *uuid = [line substringToIndex:colonRange.location];
                NSString *name = [line substringFromIndex:colonRange.location + 1];
                if ([PlorgVolumeSyncLogic isValidVolumeUUID:uuid]) {
                    playlistIndex[name] = uuid;
                }
            }
        }
        FB2K_console_formatter() << "[Plorg] Loaded " << playlistIndex.count << " playlists from index.txt";
    }

    // Extract plorg markers by scanning raw bytes
    // This avoids encoding issues with binary theme file data
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger length = data.length;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSString *firstFolderName = nil;

    for (NSUInteger i = 0; i + 4 < length; i++) {
        // Look for marker starts: <F>, <P>, </F>
        if (bytes[i] != '<') continue;

        BOOL isMarker = NO;
        if (bytes[i+1] == 'F' && bytes[i+2] == '>') {
            isMarker = YES;  // <F>
        } else if (bytes[i+1] == 'P' && bytes[i+2] == '>') {
            isMarker = YES;  // <P>
        } else if (bytes[i+1] == '/' && bytes[i+2] == 'F' && i+3 < length && bytes[i+3] == '>') {
            isMarker = YES;  // </F>
        }

        if (!isMarker) continue;

        // Find end of marker (next newline or next '<' or end of reasonable range)
        NSUInteger markerStart = i;
        NSUInteger markerEnd = i;
        for (NSUInteger j = i; j < length && j < i + 500; j++) {
            if (bytes[j] == '\n' || bytes[j] == '\r' || (j > i && bytes[j] == '<')) {
                markerEnd = j;
                break;
            }
            markerEnd = j + 1;
        }

        if (markerEnd > markerStart) {
            // Decode this marker as UTF-8
            NSData *markerData = [NSData dataWithBytes:bytes + markerStart length:markerEnd - markerStart];
            NSString *line = [[NSString alloc] initWithData:markerData encoding:NSUTF8StringEncoding];
            if (!line) {
                // Fallback to Windows-1250 (Central European) for Czech text
                line = [[NSString alloc] initWithData:markerData encoding:CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingWindowsLatin2)];
            }
            if (!line) {
                // Last resort: Latin-1
                line = [[NSString alloc] initWithData:markerData encoding:NSISOLatin1StringEncoding];
            }

            if (line) {
                // Track first folder to detect tree repetition
                if ([line hasPrefix:@"<F>E-"] || [line hasPrefix:@"<F>N-"]) {
                    NSString *folderName = [line substringFromIndex:5];
                    if (!firstFolderName) {
                        firstFolderName = folderName;
                        FB2K_console_formatter() << "[Plorg] First folder: " << [folderName UTF8String];
                    } else if ([folderName isEqualToString:firstFolderName]) {
                        // Found duplicate tree, stop here
                        FB2K_console_formatter() << "[Plorg] Found duplicate tree at marker " << lines.count << ", stopping";
                        break;
                    }
                }

                [lines addObject:line];
            }
        }

        // Skip past this marker for next iteration
        i = markerEnd - 1;
    }

    FB2K_console_formatter() << "[Plorg] Found " << lines.count << " tree markers in theme file";

    FB2K_console_formatter() << "[Plorg] Parsing " << lines.count << " tree markers";
    if (targetFolder) {
        FB2K_console_formatter() << "[Plorg] Importing into folder: " << [targetFolder.name UTF8String];
    }

    // Parse the tree structure
    // Stack tracks current folder hierarchy - starts with target folder or NSNull sentinel
    NSMutableArray<TreeNode *> *stack = [NSMutableArray arrayWithObject:targetFolder ?: (id)[NSNull null]];
    NSInteger imported = 0;
    NSInteger tracksImported = 0;
    auto pm = playlist_manager::get();

    for (NSString *line in lines) {
        if ([line hasPrefix:@"<F>"]) {
            if (line.length < 5) continue;
            BOOL expanded = [line characterAtIndex:3] == 'E';
            NSString *name = [line substringFromIndex:5];

            TreeNode *folder = [TreeNode folderWithName:name];
            folder.isExpanded = expanded;

            if (stack.count == 1) {
                // At root level - check where to add
                if (targetFolder) {
                    // Check if folder already exists in target
                    TreeNode *existing = nil;
                    for (TreeNode *node in targetFolder.children) {
                        if (node.isFolder && [node.name isEqualToString:name]) {
                            existing = node;
                            break;
                        }
                    }
                    if (existing) {
                        [stack addObject:existing];
                        continue;
                    }
                    [targetFolder addChild:folder];
                } else {
                    // No target folder - add to root
                    TreeNode *existing = nil;
                    for (TreeNode *node in self.treeModel.rootNodes) {
                        if (node.isFolder && [node.name isEqualToString:name]) {
                            existing = node;
                            break;
                        }
                    }
                    if (existing) {
                        [stack addObject:existing];
                        continue;
                    }
                    [self.treeModel addRootNode:folder];
                }
            } else {
                TreeNode *parent = stack.lastObject;
                if (parent && parent != (id)[NSNull null]) {
                    [parent addChild:folder];
                }
            }
            [stack addObject:folder];
            imported++;
        } else if ([line hasPrefix:@"</F>"]) {
            if (stack.count > 1) {
                [stack removeLastObject];
            }
        } else if ([line hasPrefix:@"<P>"]) {
            NSString *rest = [line substringFromIndex:3];
            NSRange dashRange = [rest rangeOfString:@"-"];
            if (dashRange.location != NSNotFound) {
                NSString *name = [rest substringFromIndex:dashRange.location + 1];

                // Old foo_plorg themes store full path-encoded names (e.g., "folder >> leaf").
                // Since we already build the folder hierarchy from <F> markers, extract just the leaf name.
                NSRange lastSep = [name rangeOfString:PlorgPathSeparator options:NSBackwardsSearch];
                if (lastSep.location != NSNotFound) {
                    name = [name substringFromIndex:lastSep.location + lastSep.length];
                }

                // First add TreeNode to tree (to establish path for encoding)
                TreeNode *playlist = [TreeNode playlistWithName:name];
                TreeNode *parentNode = nil;

                if (stack.count == 1) {
                    // At root level
                    if (targetFolder) {
                        [targetFolder addChild:playlist];
                        parentNode = targetFolder;
                    } else {
                        [self.treeModel addRootNode:playlist];
                        // Root nodes don't have parent, but are in rootNodes array
                    }
                } else {
                    TreeNode *parent = stack.lastObject;
                    if (parent && parent != (id)[NSNull null]) {
                        [parent addChild:playlist];
                        parentNode = parent;
                    } else {
                        // Fallback to root if stack is inconsistent
                        [self.treeModel addRootNode:playlist];
                    }
                }

                // Compute foobar name (may be path-encoded) and ensure uniqueness
                NSString *foobarName = [self.treeModel foobarNameForNode:playlist];
                NSString *uniqueFoobarName = makeUniquePlaylistName(foobarName);

                // If we had to make name unique, update the tree node name
                if (![uniqueFoobarName isEqualToString:foobarName]) {
                    // Extract the suffix that was added
                    NSString *suffix = [uniqueFoobarName substringFromIndex:foobarName.length];
                    playlist.name = [name stringByAppendingString:suffix];
                    foobarName = uniqueFoobarName;
                    FB2K_console_formatter() << "[Plorg] Playlist \"" << [name UTF8String]
                                              << "\" already exists, creating as \"" << [playlist.name UTF8String] << "\"";
                }

                // Create playlist in foobar2000 with the (possibly encoded) name
                t_size newPlaylistIndex = pm->create_playlist([foobarName UTF8String], pfc_infinite, pfc_infinite);
                if (newPlaylistIndex == pfc_infinite) {
                    // Failed to create - remove from tree
                    if (parentNode) {
                        [parentNode removeChild:playlist];
                    } else {
                        [self.treeModel removeRootNode:playlist];
                    }
                    continue;
                }

                // Import tracks if .fplite file exists
                NSString *uuid = playlistIndex[name];
                if (uuid) {
                    NSString *fplitePath = [playlistsDir stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"playlist-%@.fplite", uuid]];

                    if ([[NSFileManager defaultManager] fileExistsAtPath:fplitePath]) {
                        FB2K_console_formatter() << "[Plorg] Importing tracks for playlist: " << [name UTF8String];
                        NSInteger trackCount = [self addTracksFromFplite:fplitePath
                                                          playlistIndex:newPlaylistIndex
                                                           playlistName:foobarName
                                                               mappings:mappings
                                                         defaultMapping:defaultMapping];
                        tracksImported += trackCount;
                    } else {
                        FB2K_console_formatter() << "[Plorg] .fplite file not found for: " << [name UTF8String];
                    }
                } else {
                    FB2K_console_formatter() << "[Plorg] No UUID in index for playlist: " << [name UTF8String];
                }

                imported++;
            }
        }
    }

    if (tracksImported > 0) {
        FB2K_console_formatter() << "[Plorg] Also imported " << tracksImported << " tracks";
    }

    // Re-enable outline view callbacks and reload
    self.isImporting = NO;
    [self.outlineView reloadData];

    // Show summary dialog once after all playlists processed
    [[PlorgImportStats shared] showSummary];

    return imported;
}

// Add tracks from .fplite file to an existing playlist
- (NSInteger)addTracksFromFplite:(NSString *)fplitePath
                   playlistIndex:(t_size)playlistIndex
                    playlistName:(NSString *)playlistName
                        mappings:(NSDictionary<NSString *, NSString *> *)mappings
                  defaultMapping:(NSString *)defaultMapping {
    NSString *content = [NSString stringWithContentsOfFile:fplitePath encoding:NSUTF8StringEncoding error:nil];
    if (!content) return 0;

    // Strip BOM if present
    if (content.length > 0 && [content characterAtIndex:0] == 0xFEFF) {
        content = [content substringFromIndex:1];
    }

    NSArray *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray<NSString *> *trackPaths = [NSMutableArray array];

    for (NSString *rawLine in lines) {
        // Strip any remaining \r characters (Windows CRLF handling)
        NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (line.length == 0) continue;

        NSString *path = line;
        // Convert file:// URL to path
        if ([path hasPrefix:@"file://"]) {
            path = [path substringFromIndex:7];
            NSString *decoded = [path stringByRemovingPercentEncoding];
            if (!decoded) {
                // stringByRemovingPercentEncoding failed - try lenient decoding
                // Escape any bare % that aren't valid percent sequences
                NSMutableString *fixed = [NSMutableString stringWithCapacity:path.length];
                NSUInteger len = path.length;
                NSUInteger runStart = 0;
                for (NSUInteger i = 0; i < len; i++) {
                    if ([path characterAtIndex:i] != '%') continue;
                    // Check if this is a valid %XX sequence
                    BOOL validSequence = NO;
                    if (i + 2 < len) {
                        unichar h1 = [path characterAtIndex:i + 1];
                        unichar h2 = [path characterAtIndex:i + 2];
                        validSequence = (isxdigit(h1) && isxdigit(h2));
                    }
                    if (!validSequence) {
                        if (i > runStart) {
                            [fixed appendString:[path substringWithRange:NSMakeRange(runStart, i - runStart)]];
                        }
                        // Escape the bare % as %25
                        [fixed appendString:@"%25"];
                        runStart = i + 1;
                    }
                }
                if (runStart < len) {
                    [fixed appendString:[path substringWithRange:NSMakeRange(runStart, len - runStart)]];
                }
                decoded = [fixed stringByRemovingPercentEncoding];
                if (decoded) {
                    FB2K_console_formatter() << "[Plorg] Fixed malformed percent encoding in path";
                }
            }
            path = decoded ?: path;
        }

        // Safety check - skip if path became nil somehow
        if (!path || path.length == 0) continue;

        // Skip already-valid macOS paths
        if ([path hasPrefix:@"/"] || [path hasPrefix:PlorgMacVolumePrefix]) {
            [trackPaths addObject:path];
            continue;
        }

        // Convert Windows path to macOS path using mappings
        if (path.length > 2 && [path characterAtIndex:1] == ':') {
            // Absolute Windows path with drive letter (C:\, A:\, etc.)
            NSString *driveKey = [[path substringToIndex:2] uppercaseString];
            NSString *restOfPath = [[path substringFromIndex:2] stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];

            // Look up drive mapping
            NSString *basePath = mappings[driveKey];
            if (!basePath || basePath.length == 0) {
                basePath = defaultMapping;
            }
            if (basePath && basePath.length > 0) {
                path = [basePath stringByAppendingString:restOfPath];
            }
        } else if ([path hasPrefix:@"\\\\"]) {
            // UNC network path
            NSString *networkPath = [path stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
            // Find matching network mapping
            for (NSString *key in mappings) {
                if ([key hasPrefix:@"\\\\"] || [key hasPrefix:@"//"]) {
                    NSString *normalizedKey = [key stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
                    if ([networkPath hasPrefix:normalizedKey]) {
                        NSString *restOfPath = [networkPath substringFromIndex:normalizedKey.length];
                        path = [mappings[key] stringByAppendingString:restOfPath];
                        break;
                    }
                }
            }
        } else if ([path hasPrefix:@"..\\"] || [path hasPrefix:@".\\"] || [path containsString:@"\\"]) {
            // Relative Windows path or path with backslashes - try to salvage
            // Convert backslashes to forward slashes
            path = [path stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];

            // Strip relative prefix (../, ./)
            while ([path hasPrefix:@"../"]) {
                path = [path substringFromIndex:3];
            }
            while ([path hasPrefix:@"./"]) {
                path = [path substringFromIndex:2];
            }

            // Apply default mapping as base path
            if (defaultMapping && defaultMapping.length > 0 && path.length > 0) {
                // Try to find a meaningful path component to match against
                // Common patterns: Downloads/music/..., music/..., etc.
                if ([path hasPrefix:@"Downloads/"]) {
                    path = [path substringFromIndex:10]; // Skip "Downloads/"
                }
                path = [defaultMapping stringByAppendingPathComponent:path];
                FB2K_console_formatter() << "[Plorg] Converted relative path to: " << [path UTF8String];
            } else {
                // Can't map - skip this path
                FB2K_console_formatter() << "[Plorg] Skipping unmappable relative path: " << [line UTF8String];
                continue;
            }
        }

        // Final safety check - reject any remaining paths with backslashes
        if ([path containsString:@"\\"]) {
            FB2K_console_formatter() << "[Plorg] Skipping invalid path with backslashes: " << [path UTF8String];
            continue;
        }

        // Final nil check before adding to array
        if (path) {
            [trackPaths addObject:path];
        }
    }

    if (trackPaths.count > 0) {
        // Add tracks directly - missing files remain as dead entries
        addTracksToPlaylistFiltered(playlistIndex, [playlistName UTF8String], trackPaths);
        return trackPaths.count;
    }

    return 0;
}

- (IBAction)importMissingPlaylists:(id)sender {
    // Import all playlists from foobar2000 that aren't already in the tree
    @try {
        // Suppress outline view callbacks during import
        self.isImporting = YES;
        [self.outlineView reloadData];

        auto pm = playlist_manager::get();
        t_size count = pm->get_playlist_count();
        NSInteger imported = 0;

        for (t_size i = 0; i < count; i++) {
            pfc::string8 name;
            pm->playlist_get_name(i, name);
            NSString *playlistName = [NSString stringWithUTF8String:name.c_str()];
            if (!playlistName || playlistName.length == 0) {
                continue;
            }

            // Check if already in tree
            if ([self.treeModel findPlaylistWithName:playlistName]) {
                continue;
            }

            // Add to root
            TreeNode *playlist = [TreeNode playlistWithName:playlistName];
            [self.treeModel addRootNode:playlist];
            imported++;
        }

        // Re-enable outline view callbacks
        self.isImporting = NO;
        [self.outlineView reloadData];

        if (imported > 0) {
            FB2K_console_formatter() << "[Plorg] Imported " << imported << " playlists from foobar2000";
        } else {
            FB2K_console_formatter() << "[Plorg] No new playlists to import";
        }
    } @catch (...) {
        self.isImporting = NO;  // Ensure flag is reset on error
        FB2K_console_formatter() << "[Plorg] Failed to import playlists";
    }
}

- (IBAction)exportTree:(id)sender {
    NSSavePanel *savePanel = [NSSavePanel savePanel];
    savePanel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"yaml"]];
    savePanel.nameFieldStringValue = @"playlist_tree.yaml";
    savePanel.title = @"Export Playlist Tree";

    __weak typeof(self) weakSelf = self;
    [savePanel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse result) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || result != NSModalResponseOK) return;

        @try {
            NSString *yaml = [strongSelf.treeModel toYaml];
            NSError *error = nil;
            [yaml writeToURL:savePanel.URL atomically:YES encoding:NSUTF8StringEncoding error:&error];

            if (error) {
                FB2K_console_formatter() << "[Plorg] Failed to export tree: " << [[error localizedDescription] UTF8String];
                return;
            }

            FB2K_console_formatter() << "[Plorg] Tree exported successfully";
        } @catch (...) {
            FB2K_console_formatter() << "[Plorg] Failed to export tree";
        }
    }];
}

#pragma mark - UUID Remapping

- (IBAction)repairVolumeUUIDs:(id)sender {
    // Get playlists directory from foobar2000 data directory
    // Uses same path pattern as ConfigHelper.h
    NSString *homeDir = NSHomeDirectory();
    NSString *dataDir = [homeDir stringByAppendingPathComponent:@"Library/foobar2000-v2"];
    NSString *playlistsDir = [dataDir stringByAppendingPathComponent:@"playlists-v2.0"];

    if (![[NSFileManager defaultManager] fileExistsAtPath:playlistsDir]) {
        FB2K_console_formatter() << "[Plorg] No playlists directory found at: " << [playlistsDir UTF8String];

        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"No Playlists Found";
        alert.informativeText = @"The playlists directory does not exist. Create some playlists first.";
        alert.alertStyle = NSAlertStyleInformational;
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
        return;
    }

    // Get focused playlist node (if any)
    NSString *singlePlaylistPath = nil;
    NSString *singlePlaylistName = nil;
    NSInteger clickedRow = self.outlineView.clickedRow;
    NSInteger selectedRow = clickedRow >= 0 ? clickedRow : self.outlineView.selectedRow;

    if (selectedRow >= 0) {
        TreeNode *node = [self.outlineView itemAtRow:selectedRow];
        if (node && !node.isFolder) {
            singlePlaylistName = node.name;
            // index.txt uses foobar2000 names (may be path-encoded), not tree leaf names
            NSString *foobarName = [self.treeModel foobarNameForNode:node] ?: node.name;

            // Look up file UUID from index.txt
            NSString *indexPath = [playlistsDir stringByAppendingPathComponent:@"index.txt"];
            NSString *indexContent = [NSString stringWithContentsOfFile:indexPath encoding:NSUTF8StringEncoding error:nil];
            if (indexContent) {
                for (NSString *line in [indexContent componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
                    NSRange colonRange = [line rangeOfString:@":"];
                    if (colonRange.location != NSNotFound) {
                        NSString *uuid = [line substringToIndex:colonRange.location];
                        NSString *name = [line substringFromIndex:colonRange.location + 1];
                        if ([name isEqualToString:foobarName] && [PlorgVolumeSyncLogic isValidVolumeUUID:uuid]) {
                            singlePlaylistPath = [playlistsDir stringByAppendingPathComponent:
                                [NSString stringWithFormat:@"playlist-%@.fplite", uuid]];
                            break;
                        }
                    }
                }
            }
        }
    }

    if (self.uuidRemappingController) {
        [self.uuidRemappingController showWindow:nil];
        return;
    }

    self.uuidRemappingController = [[UUIDRemappingWindowController alloc] init];
    self.uuidRemappingController.delegate = self;
    [self.uuidRemappingController beginScanningWithPlaylistsDir:playlistsDir
                                            singlePlaylistPath:singlePlaylistPath
                                            singlePlaylistName:singlePlaylistName];
}

#pragma mark - UUIDRemappingWindowDelegate

- (void)uuidRemappingDidComplete:(UUIDRemappingWindowController *)controller
                    changedFiles:(NSArray<NSString *> *)changedFiles
                          errors:(NSArray<NSError *> *)errors {
    if (changedFiles.count > 0) {
        FB2K_console_formatter() << "[Plorg] UUID remapping complete: " << changedFiles.count << " playlists updated";
    }

    if (errors.count > 0) {
        FB2K_console_formatter() << "[Plorg] UUID remapping had " << errors.count << " errors";
        for (NSError *error in errors) {
            FB2K_console_formatter() << "[Plorg]   - " << [[error localizedDescription] UTF8String];
        }
    }

    if (changedFiles.count == 0 && errors.count == 0) {
        FB2K_console_formatter() << "[Plorg] UUID remapping: no changes needed";
    }

    self.uuidRemappingController = nil;
}

- (void)uuidRemappingDidCancel:(UUIDRemappingWindowController *)controller {
    FB2K_console_formatter() << "[Plorg] UUID remapping cancelled";
    self.uuidRemappingController = nil;
}

- (void)uuidRemappingDidFail:(UUIDRemappingWindowController *)controller
                       error:(NSError *)error {
    FB2K_console_formatter() << "[Plorg] UUID remapping failed: " << [[error localizedDescription] UTF8String];

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"UUID Remapping Failed";
    alert.informativeText = [error localizedDescription];
    alert.alertStyle = NSAlertStyleCritical;
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];

    self.uuidRemappingController = nil;
}

#pragma mark - Corrupted Playlist Detection

// Path to crash marker file - if foobar crashes while accessing a playlist,
// this file will contain the UUID of the problematic playlist
+ (NSString *)crashMarkerPath {
    return [@"~/Library/foobar2000-v2/plorg_crash_marker.txt" stringByExpandingTildeInPath];
}

+ (NSString *)knownBadPlaylistsPath {
    return [@"~/Library/foobar2000-v2/plorg_bad_playlists.txt" stringByExpandingTildeInPath];
}

+ (NSSet<NSString *> *)knownBadPlaylistsFromContent:(NSString *)content {
    NSMutableSet *uuids = [NSMutableSet set];
    for (NSString *line in [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (trimmed.length == 36) {  // UUID length
            [uuids addObject:trimmed];
        }
    }
    return uuids;
}

// Load list of known bad playlist UUIDs (ones that caused crashes before)
+ (NSSet<NSString *> *)loadKnownBadPlaylists {
    NSString *path = [self knownBadPlaylistsPath];
    NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!content) return [NSSet set];
    return [self knownBadPlaylistsFromContent:content];
}

+ (void)addKnownBadPlaylist:(NSString *)uuid {
    NSString *path = [self knownBadPlaylistsPath];
    NSError *readError = nil;
    NSString *existing = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&readError];
    if (!existing && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        FB2K_console_formatter() << "[Plorg] Failed to read known bad playlists list, not adding "
            << [uuid UTF8String] << ": " << [[readError localizedDescription] UTF8String];
        return;
    }
    NSMutableSet *known = existing ? [[self knownBadPlaylistsFromContent:existing] mutableCopy] : [NSMutableSet set];
    [known addObject:uuid];
    NSString *content = [[known allObjects] componentsJoinedByString:@"\n"];
    NSError *writeError = nil;
    if (![content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        FB2K_console_formatter() << "[Plorg] Failed to write known bad playlists list: "
            << [[writeError localizedDescription] UTF8String];
    }
}

+ (void)removeKnownBadPlaylist:(NSString *)uuid {
    NSMutableSet *known = [[self loadKnownBadPlaylists] mutableCopy];
    [known removeObject:uuid];
    NSString *path = [self knownBadPlaylistsPath];
    if (known.count == 0) {
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    } else {
        NSString *content = [[known allObjects] componentsJoinedByString:@"\n"];
        NSError *writeError = nil;
        if (![content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
            FB2K_console_formatter() << "[Plorg] Failed to write known bad playlists list: "
                << [[writeError localizedDescription] UTF8String];
        }
    }
}

- (NSArray *)checkForCorruptedPlaylists {
    NSMutableArray<PlorgCorruptedPlaylist *> *corrupted = [NSMutableArray array];

    // Path to foobar2000 playlists directory
    NSString *playlistsDir = [@"~/Library/foobar2000-v2/playlists-v2.0" stringByExpandingTildeInPath];
    NSFileManager *fm = [NSFileManager defaultManager];

    if (![fm fileExistsAtPath:playlistsDir]) {
        FB2K_console_formatter() << "[Plorg] Playlists directory not found: " << [playlistsDir UTF8String];
        return corrupted;
    }

    // Read index.txt first to get UUID-to-name mapping (needed for crash recovery)
    NSString *infoPath = [playlistsDir stringByAppendingPathComponent:@"index.txt"];
    NSMutableDictionary<NSString *, NSString *> *uuidToName = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *nameToUUID = [NSMutableDictionary dictionary];

    if ([fm fileExistsAtPath:infoPath]) {
        NSString *infoContent = [NSString stringWithContentsOfFile:infoPath encoding:NSUTF8StringEncoding error:nil];
        if (infoContent) {
            // Remove BOM if present (UTF-8 BOM is \uFEFF)
            if ([infoContent hasPrefix:@"\uFEFF"]) {
                infoContent = [infoContent substringFromIndex:1];
            }
            for (NSString *line in [infoContent componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
                if (line.length == 0) continue;
                NSRange colonRange = [line rangeOfString:@":"];
                if (colonRange.location != NSNotFound && colonRange.location == 36) {  // UUID is 36 chars
                    NSString *uuid = [line substringToIndex:colonRange.location];
                    NSString *name = [line substringFromIndex:colonRange.location + 1];
                    if ([PlorgVolumeSyncLogic isValidVolumeUUID:uuid]) {
                        uuidToName[uuid] = name;
                        nameToUUID[name] = uuid;  // Reverse mapping for crash recovery
                    }
                }
            }
        }
    } else {
        FB2K_console_formatter() << "[Plorg] index.txt not found at: " << [infoPath UTF8String];
    }

    // Check for crash marker from previous run
    NSString *markerPath = [[self class] crashMarkerPath];
    if ([fm fileExistsAtPath:markerPath]) {
        NSString *crashName = [[NSString stringWithContentsOfFile:markerPath encoding:NSUTF8StringEncoding error:nil]
                               stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (crashName.length > 0) {
            // Look up UUID from the name
            NSString *crashUUID = nameToUUID[crashName];

            FB2K_console_formatter() << "[Plorg] CRASH RECOVERY: Previous crash detected on playlist: "
                << [crashName UTF8String];

            if (crashUUID) {
                FB2K_console_formatter() << "[Plorg] CRASH RECOVERY: UUID found: " << [crashUUID UTF8String];
                // Add to known bad playlists
                [[self class] addKnownBadPlaylist:crashUUID];

                PlorgCorruptedPlaylist *item = [[PlorgCorruptedPlaylist alloc] init];
                item.name = crashName;
                item.uuid = crashUUID;
                item.index = pfc_infinite;  // Don't try to find it
                item.errorType = @"sdk_crash";
                [corrupted addObject:item];
            } else {
                FB2K_console_formatter() << "[Plorg] CRASH RECOVERY: UUID not found in index.txt, playlist may have been removed";
            }
        }
        // Clear the marker
        [fm removeItemAtPath:markerPath error:nil];
    }

    // Load known bad playlists
    NSSet<NSString *> *knownBad = [[self class] loadKnownBadPlaylists];

    FB2K_console_formatter() << "[Plorg] Checking " << uuidToName.count << " playlists for corruption...";

    // Check each playlist UUID
    auto pm = playlist_manager::get();
    t_size playlistCount = pm->get_playlist_count();

    for (NSString *uuid in uuidToName) {
        NSString *name = uuidToName[uuid];

        // Check 0: Is this a known bad playlist from previous crash?
        if ([knownBad containsObject:uuid]) {
            FB2K_console_formatter() << "[Plorg] Skipping known bad playlist: " << [name UTF8String];
            PlorgCorruptedPlaylist *item = [[PlorgCorruptedPlaylist alloc] init];
            item.name = name;
            item.uuid = uuid;
            item.index = pfc_infinite;
            item.errorType = @"known_bad";
            [corrupted addObject:item];
            continue;
        }

        NSString *fplitePath = [playlistsDir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"playlist-%@.fplite", uuid]];
        NSString *propsPath = [playlistsDir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"playlist-%@-props.sqlite", uuid]];

        NSString *errorType = nil;

        // Check 1: Missing .fplite file
        if (![fm fileExistsAtPath:fplitePath]) {
            // But has props file - definitely corrupted
            if ([fm fileExistsAtPath:propsPath]) {
                errorType = @"missing_content";
            } else {
                // Both missing - playlist entry in info.txt but no files
                errorType = @"missing_files";
            }
        } else {
            // Check 2: Empty .fplite file
            NSDictionary *attrs = [fm attributesOfItemAtPath:fplitePath error:nil];
            unsigned long long fileSize = [attrs fileSize];
            if (fileSize == 0) {
                errorType = @"empty_content";
            } else {
                // Check 3: Thorough content validation - every line must be valid
                // Valid lines: empty, or start with mac-volume:// or file://
                // Invalid: Windows paths, relative paths, garbage, unparseable content
                NSString *content = [NSString stringWithContentsOfFile:fplitePath
                                                              encoding:NSUTF8StringEncoding
                                                                 error:nil];
                if (!content) {
                    // Can't read as UTF-8 - likely binary garbage
                    errorType = @"unreadable_content";
                } else {
                    // Strip BOM if present
                    if ([content hasPrefix:@"\uFEFF"]) {
                        content = [content substringFromIndex:1];
                    }

                    // Validate each line
                    NSArray *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
                    for (NSString *line in lines) {
                        NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                        if (trimmed.length == 0) continue;  // Empty lines OK

                        // Valid schemes for macOS foobar2000
                        BOOL validScheme = [trimmed hasPrefix:PlorgMacVolumePrefix] ||
                                           [trimmed hasPrefix:@"file://"] ||
                                           [trimmed hasPrefix:@"http://"] ||
                                           [trimmed hasPrefix:@"https://"];

                        if (!validScheme) {
                            // Invalid content - log what we found for debugging
                            NSString *preview = trimmed.length > 50 ?
                                [trimmed substringToIndex:50] : trimmed;
                            FB2K_console_formatter() << "[Plorg] Invalid line in " << [name UTF8String]
                                << ": " << [preview UTF8String];
                            errorType = @"invalid_format";
                            break;
                        }
                    }
                }
            }
        }

        if (errorType) {
            // Find the playlist index in foobar2000
            t_size index = pfc_infinite;
            for (t_size i = 0; i < playlistCount; i++) {
                pfc::string8 fbName;
                pm->playlist_get_name(i, fbName);
                if ([name isEqualToString:[NSString stringWithUTF8String:fbName.c_str()]]) {
                    index = i;
                    break;
                }
            }

            PlorgCorruptedPlaylist *item = [[PlorgCorruptedPlaylist alloc] init];
            item.name = name;
            item.uuid = uuid;
            item.index = index;
            item.errorType = errorType;
            [corrupted addObject:item];

            FB2K_console_formatter() << "[Plorg] Found corrupted playlist: " << [name UTF8String]
                << " (" << [errorType UTF8String] << ")";
        }
    }

    // Check for orphaned tree nodes (exist in plorg tree but not in foobar2000)
    [self collectOrphanedPlaylistNodes:self.treeModel.rootNodes
                       playlistManager:pm
                                  into:corrupted];

    FB2K_console_formatter() << "[Plorg] Corruption check complete: " << corrupted.count << " issues found";
    return corrupted;
}

- (void)collectOrphanedPlaylistNodes:(NSArray<TreeNode *> *)nodes
                     playlistManager:(playlist_manager::ptr)pm
                                into:(NSMutableArray<PlorgCorruptedPlaylist *> *)results {
    for (TreeNode *node in nodes) {
        if (node.isFolder) {
            [self collectOrphanedPlaylistNodes:node.children playlistManager:pm into:results];
        } else {
            NSString *foobarName = [self.treeModel foobarNameForNode:node];
            if (!foobarName) continue;

            t_size index = pm->find_playlist([foobarName UTF8String], pfc_infinite);
            if (index == pfc_infinite) {
                PlorgCorruptedPlaylist *item = [[PlorgCorruptedPlaylist alloc] init];
                item.name = node.name;
                item.uuid = nil;
                item.index = pfc_infinite;
                item.errorType = @"orphaned";
                item.treeNode = node;
                [results addObject:item];

                FB2K_console_formatter() << "[Plorg] Found orphaned tree node: " << [node.name UTF8String]
                    << " (foobar name: " << [foobarName UTF8String] << ")";
            }
        }
    }
}

- (BOOL)backupCorruptedFile:(NSString *)filePath toDirectory:(NSString *)backupDir {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *error = nil;

    if (![fm fileExistsAtPath:backupDir]) {
        if (![fm createDirectoryAtPath:backupDir withIntermediateDirectories:YES attributes:nil error:&error]) {
            FB2K_console_formatter() << "[Plorg] Failed to create backup directory "
                << [backupDir.lastPathComponent UTF8String] << ": " << [[error localizedDescription] UTF8String];
            return NO;
        }
    }

    NSString *backupPath = [backupDir stringByAppendingPathComponent:filePath.lastPathComponent];
    if (![fm copyItemAtPath:filePath toPath:backupPath error:&error]) {
        FB2K_console_formatter() << "[Plorg] Failed to backup "
            << [filePath.lastPathComponent UTF8String] << ": " << [[error localizedDescription] UTF8String];
        return NO;
    }

    FB2K_console_formatter() << "[Plorg] Backed up " << [filePath.lastPathComponent UTF8String]
        << " to " << [backupDir.lastPathComponent UTF8String];
    return YES;
}

- (void)removeCorruptedPlaylists:(NSArray *)playlists {
    if (playlists.count == 0) return;

    FB2K_console_formatter() << "[Plorg] Removing " << playlists.count << " corrupted/orphaned playlists...";

    // Remove by deleting files directly - bypasses SDK which also crashes on corrupted playlists
    NSString *playlistsDir = [@"~/Library/foobar2000-v2/playlists-v2.0" stringByExpandingTildeInPath];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableSet<NSString *> *uuidsToRemove = [NSMutableSet set];

    // Backup deleted files to a timestamped directory (same convention as volume sync backups)
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd_HHmmss";
    NSString *backupDir = [playlistsDir stringByAppendingPathComponent:
        [NSString stringWithFormat:@"backup_corrupted_%@", [formatter stringFromDate:[NSDate date]]]];

    for (PlorgCorruptedPlaylist *item in playlists) {
        if (item.uuid && [PlorgVolumeSyncLogic isValidVolumeUUID:item.uuid]) {
            [uuidsToRemove addObject:item.uuid];

            // Delete .fplite file
            NSString *fplitePath = [playlistsDir stringByAppendingPathComponent:
                [NSString stringWithFormat:@"playlist-%@.fplite", item.uuid]];
            if ([fm fileExistsAtPath:fplitePath]) {
                if (![self backupCorruptedFile:fplitePath toDirectory:backupDir]) {
                    FB2K_console_formatter() << "[Plorg] Skipping delete of "
                        << [fplitePath.lastPathComponent UTF8String] << " (backup failed)";
                } else {
                    NSError *error = nil;
                    if ([fm removeItemAtPath:fplitePath error:&error]) {
                        FB2K_console_formatter() << "[Plorg] Deleted: " << [fplitePath.lastPathComponent UTF8String];
                    } else {
                        FB2K_console_formatter() << "[Plorg] Failed to delete .fplite: " << [[error localizedDescription] UTF8String];
                    }
                }
            }

            // Delete -props.sqlite file
            NSString *propsPath = [playlistsDir stringByAppendingPathComponent:
                [NSString stringWithFormat:@"playlist-%@-props.sqlite", item.uuid]];
            if ([fm fileExistsAtPath:propsPath]) {
                if (![self backupCorruptedFile:propsPath toDirectory:backupDir]) {
                    FB2K_console_formatter() << "[Plorg] Skipping delete of "
                        << [propsPath.lastPathComponent UTF8String] << " (backup failed)";
                } else {
                    NSError *error = nil;
                    if ([fm removeItemAtPath:propsPath error:&error]) {
                        FB2K_console_formatter() << "[Plorg] Deleted: " << [propsPath.lastPathComponent UTF8String];
                    } else {
                        FB2K_console_formatter() << "[Plorg] Failed to delete props: " << [[error localizedDescription] UTF8String];
                    }
                }
            }
        } else if (item.uuid) {
            FB2K_console_formatter() << "[Plorg] Skipping file deletion for playlist "
                << [item.name UTF8String] << " (invalid UUID: " << [item.uuid UTF8String] << ")";
        }

        // Remove from plorg tree if present
        // For orphaned entries, use the direct treeNode reference (name-based lookup may find the wrong node)
        TreeNode *node = item.treeNode ?: [self.treeModel findPlaylistWithName:item.name];
        if (node) {
            if (node.parent) {
                [node.parent removeChild:node];
            } else {
                [self.treeModel removeRootNode:node];
            }
        }

        FB2K_console_formatter() << "[Plorg] Removed "
            << ([item.errorType isEqualToString:@"orphaned"] ? "orphaned" : "corrupted")
            << " playlist: " << [item.name UTF8String];
    }

    // Update index.txt to remove the deleted entries
    if (uuidsToRemove.count > 0) {
        NSString *indexPath = [playlistsDir stringByAppendingPathComponent:@"index.txt"];
        NSString *indexContent = [NSString stringWithContentsOfFile:indexPath encoding:NSUTF8StringEncoding error:nil];
        if (indexContent) {
            // Remove BOM if present
            if ([indexContent hasPrefix:@"\uFEFF"]) {
                indexContent = [indexContent substringFromIndex:1];
            }

            NSMutableArray<NSString *> *newLines = [NSMutableArray array];
            for (NSString *line in [indexContent componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
                if (line.length == 0) continue;
                NSRange colonRange = [line rangeOfString:@":"];
                if (colonRange.location == 36) {  // UUID is 36 chars
                    NSString *uuid = [line substringToIndex:colonRange.location];
                    if ([PlorgVolumeSyncLogic isValidVolumeUUID:uuid] && [uuidsToRemove containsObject:uuid]) {
                        FB2K_console_formatter() << "[Plorg] Removed from index.txt: " << [uuid UTF8String];
                        continue;  // Skip this line
                    }
                }
                [newLines addObject:line];
            }

            // Write back with BOM
            NSString *newContent = [@"\uFEFF" stringByAppendingString:[newLines componentsJoinedByString:@"\n"]];
            NSError *error = nil;
            if (![newContent writeToFile:indexPath atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
                FB2K_console_formatter() << "[Plorg] Failed to update index.txt: " << [[error localizedDescription] UTF8String];
            }
        }
    }

    // Clear removed playlists from known_bad list
    for (PlorgCorruptedPlaylist *item in playlists) {
        if (item.uuid) {
            [[self class] removeKnownBadPlaylist:item.uuid];
        }
    }

    [self.treeModel saveToConfig];
    [self reloadTree];

    FB2K_console_formatter() << "[Plorg] Removal complete. Restart foobar2000 to finalize changes.";
}

- (void)showCorruptedPlaylistsDialog:(NSArray *)corrupted {
    if (corrupted.count == 0) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"No Issues Found";
        alert.informativeText = @"All playlists appear to be valid. No corrupted or orphaned playlists detected.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
        return;
    }

    // Build the list of corrupted playlists
    NSMutableString *details = [NSMutableString string];
    for (PlorgCorruptedPlaylist *item in corrupted) {
        NSString *errorDesc;
        if ([item.errorType isEqualToString:@"missing_content"]) {
            errorDesc = @"Missing content file (.fplite)";
        } else if ([item.errorType isEqualToString:@"empty_content"]) {
            errorDesc = @"Empty content file";
        } else if ([item.errorType isEqualToString:@"missing_files"]) {
            errorDesc = @"Missing playlist files";
        } else if ([item.errorType isEqualToString:@"invalid_format"]) {
            errorDesc = @"Invalid format (Windows paths from bad import)";
        } else if ([item.errorType isEqualToString:@"unreadable_content"]) {
            errorDesc = @"Unreadable content (binary or encoding error)";
        } else if ([item.errorType isEqualToString:@"sdk_crash"]) {
            errorDesc = @"Caused crash on previous run";
        } else if ([item.errorType isEqualToString:@"known_bad"]) {
            errorDesc = @"Previously caused crash";
        } else if ([item.errorType isEqualToString:@"orphaned"]) {
            errorDesc = @"Not found in foobar2000 (orphaned tree entry)";
        } else {
            errorDesc = item.errorType;
        }
        [details appendFormat:@"\n- %@ (%@)", item.name, errorDesc];
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"Found %lu Playlist Issue%@",
        (unsigned long)corrupted.count, corrupted.count == 1 ? @"" : @"s"];
    alert.informativeText = [NSString stringWithFormat:
        @"The following playlists are corrupted or orphaned:%@\n\n"
        @"Would you like to remove them?", details];
    alert.alertStyle = NSAlertStyleWarning;
    [alert addButtonWithTitle:@"Remove"];
    [alert addButtonWithTitle:@"Cancel"];

    NSModalResponse response = [alert runModal];
    if (response == NSAlertFirstButtonReturn) {
        // Check if any non-orphaned playlists were removed (need restart for those)
        BOOL hasFilesystemChanges = NO;
        for (PlorgCorruptedPlaylist *item in corrupted) {
            if (![item.errorType isEqualToString:@"orphaned"]) {
                hasFilesystemChanges = YES;
                break;
            }
        }

        [self removeCorruptedPlaylists:corrupted];

        NSAlert *confirmAlert = [[NSAlert alloc] init];
        confirmAlert.messageText = @"Playlists Removed";
        if (hasFilesystemChanges) {
            confirmAlert.informativeText = [NSString stringWithFormat:
                @"Removed %lu playlist%@.\n\n"
                @"You MUST restart foobar2000 now for filesystem changes to take effect.",
                (unsigned long)corrupted.count, corrupted.count == 1 ? @"" : @"s"];
        } else {
            confirmAlert.informativeText = [NSString stringWithFormat:
                @"Removed %lu orphaned playlist%@ from the organizer tree.",
                (unsigned long)corrupted.count, corrupted.count == 1 ? @"" : @"s"];
        }
        confirmAlert.alertStyle = hasFilesystemChanges ? NSAlertStyleWarning : NSAlertStyleInformational;
        [confirmAlert addButtonWithTitle:@"OK"];
        [confirmAlert runModal];
    }
}

@end
