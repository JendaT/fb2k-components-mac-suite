//
//  SimPlaylistView.mm
//  foo_simplaylist_mac
//
//  Main playlist view with virtual scrolling
//

#import "SimPlaylistView.h"
#import "SimPlaylistDragItem.h"
#import "../Core/AlbumArtCache.h"
#include "../Core/ArtColumnMarks.h"
#include "../Core/ArtSize.h"
#import "../Core/ColumnDefinition.h"
#include "../Core/DragPayload.h"
#include "../Core/GroupPadding.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Core/GroupLayout.h"
#import "../Core/PlaylistLayoutModel.h"
#import "../Core/PlaylistSelectionModel.h"
#import "../Core/DecorationStore.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/SimPlaylistSettings.h"
#include "../Core/VolumeLocality.h"
#include "../Core/WheelRoute.h"
#include "../Integration/DragNativePath.h"
#include "../Integration/SDKGuard.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"

#include <vector>

// A cover is never drawn smaller than this, in points, however short its group.
static const CGFloat kMinArtSize = 32;

struct GroupArtPlace {
    CGFloat groupTop;
    CGFloat groupHeight;
    CGFloat artBottom;  // Without the move to whole pixels, for what's drawn under it
    NSRect rect;
};

NSPasteboardType const TidalBrowserPasteboardType = @"com.foobar2000.tidal.browser.rows";
// foobar2000 native drag types (album list): one [path, subsong] pair, or an array of them.
static NSPasteboardType const Fb2kLocationPasteboardType = @"com.foobar2000.location";
static NSPasteboardType const Fb2kLocationsPasteboardType = @"com.foobar2000.locations";

static void appendFb2kLocation(id entry, NSMutableArray<NSString *> *paths, NSMutableArray<NSNumber *> *subsongs) {
    if (![entry isKindOfClass:[NSArray class]] || [(NSArray *)entry count] < 2) return;
    id path = ((NSArray *)entry)[0];
    id subsong = ((NSArray *)entry)[1];
    if (![path isKindOfClass:[NSString class]] || [(NSString *)path length] == 0 ||
        ![subsong isKindOfClass:[NSNumber class]]) return;
    [paths addObject:path];
    [subsongs addObject:subsong];
}

static BOOL readFb2kLocations(NSPasteboard *pb, NSMutableArray<NSString *> *paths, NSMutableArray<NSNumber *> *subsongs) {
    BOOL multiple = [pb.types containsObject:Fb2kLocationsPasteboardType];
    NSPasteboardType type = multiple ? Fb2kLocationsPasteboardType : Fb2kLocationPasteboardType;
    NSData *data = [pb dataForType:type];
    id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                                 format:nil error:nil] : nil;
    if (multiple) {
        if (![plist isKindOfClass:[NSArray class]]) return NO;
        for (id entry in (NSArray *)plist) {
            appendFb2kLocation(entry, paths, subsongs);
        }
    } else {
        appendFb2kLocation(plist, paths, subsongs);
    }
    return paths.count > 0;
}

// Decoration RGBA (0xRRGGBBAA from jl_decorator_api) to NSColor; 0 = nil.
static NSColor *colorFromRGBA(uint32_t rgba) {
    if (rgba == 0) return nil;
    return [NSColor colorWithSRGBRed:((rgba >> 24) & 0xFF) / 255.0
                               green:((rgba >> 16) & 0xFF) / 255.0
                                blue:((rgba >> 8) & 0xFF) / 255.0
                               alpha:(rgba & 0xFF) / 255.0];
}

// Gutter glyphs for jl_icon_id values (index-aligned with the enum in
// jl_decorator_api.h; keep in sync when the enum grows).
static NSString *glyphForIconId(uint32_t iconId) {
    static NSString *const glyphs[] = {
        @"",
        @"○",  // circle open
        @"◐",  // circle left half
        @"◑",  // circle right half
        @"●",  // circle filled
        @"⚠",  // warning
        @"✕",  // cross
        @"✓",  // check
        @"→",  // arrow
    };
    if (iconId >= sizeof(glyphs) / sizeof(glyphs[0])) return nil;
    return glyphs[iconId].length > 0 ? glyphs[iconId] : nil;
}

// Format total seconds as M:SS or H:MM:SS for display in group headers
static NSString *formatGroupDuration(double seconds) {
    // Track lengths come from file metadata; NaN/inf/huge values would make
    // the double->int cast below undefined behavior.
    if (!isfinite(seconds) || seconds < 0) seconds = 0;
    else if (seconds >= (double)INT_MAX) seconds = (double)INT_MAX - 1;
    int total = (int)(seconds + 0.5);
    if (total < 0) total = 0;
    int s = total % 60;
    int m = (total / 60) % 60;
    int h = total / 3600;
    if (h > 0) {
        return [NSString stringWithFormat:@"%d:%02d:%02d", h, m, s];
    }
    return [NSString stringWithFormat:@"%d:%02d", m, s];
}

// Whether a mouse-down at this point would hit one of this app's windows, out of every app's, which the
// window server answers. So no volume comes into it, and the drag image doesn't count, as it lets the mouse through.
static BOOL isOverThisAppsWindow(NSPoint screenPoint) {
    return [NSApp windowWithWindowNumber:[NSWindow windowNumberAtPoint:screenPoint belowWindowWithWindowNumber:0]] != nil;
}

// Goes round until dragPromiseRetractWait says it's time. Anything else on the pasteboard since is another
// drag's, and not ours to clear.
static void retractDragPromisesAfterGrace(NSPasteboard *pasteboard, NSInteger written, SimPlaylistDragReads *reads, double endedAt) {
    if (pasteboard.changeCount != written) return;
    const double wait = dragPromiseRetractWait([NSProcessInfo processInfo].systemUptime, endedAt, reads.lastReadAt);
    if (wait <= 0) {
        [pasteboard clearContents];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        retractDragPromisesAfterGrace(pasteboard, written, reads, endedAt);
    });
}

// AppKit reads in every promise nobody has read before it posts its will-terminate, on main, so a quit
// would pay the stat a promise put off, and the resolver's wait, per track, with no flag or gate that could
// stop it. So they go once nobody can want them: at once if nothing was dropped, or if the drop was inside
// this app, as its views read what they want during the drop, and otherwise after the grace, which each read
// starts again, up to a limit. A quit before then still pays. A wrong "inside" costs a slow reader its URLs,
// so the session's end point and the cursor both have to say so: no real drag has shown which of them the end
// point is.
static void retractDragPromises(NSDraggingSession *session, NSPoint endPoint, NSDragOperation operation, SimPlaylistDragReads *reads) {
    NSPasteboard *pasteboard = session.draggingPasteboard;
    const NSInteger written = pasteboard.changeCount;
    const BOOL noReaderLeft = operation == NSDragOperationNone ||
                              (isOverThisAppsWindow(endPoint) && isOverThisAppsWindow(session.draggingLocation));
    if (!noReaderLeft) {
        retractDragPromisesAfterGrace(pasteboard, written, reads, [NSProcessInfo processInfo].systemUptime);
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (pasteboard.changeCount == written) [pasteboard clearContents];
    });
}

@interface SimPlaylistView ()
// Where the mouse went down, in the window: a correction moves the rows under a mouse that hasn't moved.
@property (nonatomic, assign) NSPoint dragStartInWindow;
@property (nonatomic, readwrite, assign) BOOL isDragging;
@property (nonatomic, assign) BOOL suppressFocusRing;  // Suppress focus ring briefly after drag
// Row where items would be dropped, for the indicator. -1 once a layout push has renumbered the rows,
// until the next -draggingUpdated:. -performDragOperation: asks again for itself.
@property (nonatomic, assign) NSInteger dropTargetRow;
@property (nonatomic, assign) BOOL needsFullRedraw;  // Force full visible rect redraw after group data changes
@property (nonatomic, assign) BOOL debugRendering;   // Show diagnostic text on rendering anomalies
@property (nonatomic, assign) BOOL dragToFinderMove;  // A drag to Finder moves files by default, instead of copying
@property (nonatomic, strong) NSDictionary *currentDragData;  // Internal drag data, passed via draggingSource
@property (nonatomic, strong) id currentDragSnapshot;  // Delegate's capture at drag start, read via draggingSource. Never archived.
@property (nonatomic, strong) SimPlaylistDragReads *dragPromiseReads;  // This session's pasteboard has URLs a stat hasn't seen, if set
// Pure geometry/index model — owns the row-mapping arithmetic. The view mirrors
// its geometry ivars into this model (see the custom setters below) and forwards
// all mapping queries to it. Extracted for unit-testing without an NSView/host.
@property (nonatomic, strong) PlaylistLayoutModel *layout;
// Pure selection state machine — owns selectedIndices/focus/anchor and the
// multi-select math. The view's _selectedIndices ivar aliases its set.
@property (nonatomic, strong) PlaylistSelectionModel *selection;
// Optional-method availability of the delegate, resolved once in setDelegate:.
// Both are queried per row / per group on every frame.
@property (nonatomic, assign) BOOL delegateHasColumnValues;
@property (nonatomic, assign) BOOL delegateHasAlbumArt;
@property (nonatomic, assign) BOOL delegateHasPrepareArt;
@property (nonatomic, assign) uint64_t layoutGeneration;  // Moves on with every -reloadData
#if SIMPLAYLIST_PROBE
@property (nonatomic, assign) CGFloat probeArtScale;  // 0: the window's
@property (nonatomic, assign) NSInteger probeOptionHeld;  // -1: the keyboard's. 0 up, 1 down
#endif
// What a drag of these playlist indices puts on the pasteboard and keeps, with no session and no event. Asks the
// delegate for the paths and the capture, and resolves each path. Sets nothing on the view.
- (SimPlaylistDragStart *)buildDragStart:(NSIndexSet *)indices;
// The drag state a drop and the session's end read: the payload, the capture, and the reads if anything is promised.
- (void)installDragStart:(SimPlaylistDragStart *)start;
@end

// NSEventPhase, one phase at a time as a scroll event has it, as WheelRoute takes it.
static simplaylist::WheelPhase wheelPhaseOf(NSEventPhase phase) {
    if (phase & NSEventPhaseMayBegin) return simplaylist::WheelPhase::MayBegin;
    if (phase & NSEventPhaseBegan) return simplaylist::WheelPhase::Began;
    if (phase & (NSEventPhaseChanged | NSEventPhaseStationary)) return simplaylist::WheelPhase::Changed;
    if (phase & NSEventPhaseEnded) return simplaylist::WheelPhase::Ended;
    if (phase & NSEventPhaseCancelled) return simplaylist::WheelPhase::Cancelled;
    return simplaylist::WheelPhase::None;
}

@implementation SimPlaylistView {
    // Whether a scroll gesture is the scroll view's to its end, or Ctrl's to resize the group column (WheelRoute.h).
    simplaylist::WheelRoute _wheelRoute;
}

#pragma mark - Initialization

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (void)commonInit {
    _layout = [[PlaylistLayoutModel alloc] init];
    _selection = [[PlaylistSelectionModel alloc] initWithLayout:_layout];
    // Empty placeholder: the controller assigns the real columns immediately
    // after init. Calling +defaultColumns here made a view construction read
    // config, enumerate SDK column providers and potentially WRITE config, all
    // for a value discarded a moment later.
    _columns = @[];
    // Alias the selection model's stable set: drawing code, drag handlers and
    // the controller all read/mutate this instance directly.
    _selectedIndices = _selection.selectedIndices;
    _playingIndex = -1;
    _isDragging = NO;
    _dropTargetRow = -1;
#if SIMPLAYLIST_PROBE
    _probeOptionHeld = -1;
#endif

    // SPARSE GROUP MODEL - lives on _layout (its init sets the empty defaults);
    // the view's geometry properties are pure forwarders to it. Only the
    // header text below stays as a view ivar (the model has no use for it).
    _groupHeaders = @[];
    _formattedValuesCache = [[NSCache alloc] init];
    _formattedValuesCache.countLimit = 1000;  // Cache ~1000 visible row values, auto-evicts oldest

    // Plain defaults: the controller applies the real settings before the view is shown.
    const simplaylist::SimPlaylistSettings defaults;
    [self takeSettings:defaults];
    _groupColumnWidth = simplaylist_config::kDefaultGroupColumnWidth;

    // PERFORMANCE: Enable layer-backed async drawing
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
    self.layer.drawsAsynchronously = YES;

    // CRITICAL: Set low priorities to allow flexible container resizing.
    // Without this, the view resists shrinking when user expands adjacent columns.
    [self setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [self setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];

    // Register for drag & drop
    [self registerForDraggedTypes:@[
        SimPlaylistPasteboardType,
        TidalBrowserPasteboardType,
        Fb2kLocationPasteboardType,
        Fb2kLocationsPasteboardType,
        NSPasteboardTypeFileURL,
        NSPasteboardTypeURL,    // Web URLs (e.g., from Cloud Browser)
        NSPasteboardTypeString  // Plain text URLs as fallback
    ]];

    // Deliberately NOT a notification observer. The view used to register for
    // SettingsChanged/RedrawNeeded itself, alongside the controller, and the
    // controller's handler then computed group padding from rowHeight and
    // headerDisplayStyle — two values this view owns and re-reads. That only
    // worked because the view is constructed (and so registered) before the
    // controller, and NSNotificationCenter happens to deliver in registration
    // order: undocumented, unasserted, and load-bearing for exactly the Display
    // Size and Header Style preferences that exist to change geometry.
    //
    // The controller owns this view and is its only constructor, so it now
    // calls -applySettings: explicitly. The ordering is a program statement
    // rather than a delivery-order accident.
}

// The draw path queries two optional delegate methods per row / per group, so
// resolve their availability once here instead of sending respondsToSelector:
// on every frame.
- (void)setDelegate:(id<SimPlaylistViewDelegate>)delegate {
    _delegate = delegate;
    _delegateHasColumnValues =
        [delegate respondsToSelector:@selector(playlistView:columnValuesForPlaylistIndex:)];
    _delegateHasAlbumArt =
        [delegate respondsToSelector:@selector(playlistView:albumArtForGroupAtPlaylistIndex:)];
    _delegateHasPrepareArt =
        [delegate respondsToSelector:@selector(playlistView:prepareArtForGroupRange:visibleGroupRange:layoutGeneration:)];
}

#pragma mark - Geometry properties (pure forwarders to the layout model)

// The sparse-group geometry and row metrics have exactly one owner: the
// PlaylistLayoutModel. Each read-only property's getter is implemented, so no
// ivar is synthesized — there is no second copy to fall out of sync, and any
// leftover direct ivar reference fails to compile.

- (NSInteger)itemCount { return _layout.itemCount; }

- (NSArray<NSNumber *> *)groupStarts { return _layout.groupStarts; }

- (NSArray<NSNumber *> *)groupPaddingRows { return _layout.groupPaddingRows; }
- (NSRange)detectedGroupRange { return _layout.detectedGroupRange; }
- (BOOL)isGroupDetected:(NSInteger)groupIndex { return [_layout isGroupDetected:groupIndex]; }

- (NSArray<NSNumber *> *)subgroupStarts { return _layout.subgroupStarts; }

- (NSArray<NSString *> *)subgroupHeaders { return _layout.subgroupHeaders; }

- (NSArray<NSNumber *> *)subgroupCountPerGroup { return _layout.subgroupCountPerGroup; }

- (CGFloat)rowHeight { return _layout.rowHeight; }

- (CGFloat)headerHeight { return _layout.headerHeight; }

- (NSInteger)headerDisplayStyle { return _layout.headerDisplayStyle; }

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)takeSettings:(const simplaylist::SimPlaylistSettings &)settings {
    // Row metrics live on the layout model
    _layout.rowHeight = settings.rowHeight;
    _layout.headerHeight = settings.headerHeight;
    _layout.headerDisplayStyle = settings.headerStyle;
    _albumArtSize = settings.albumArtSize;
    _inlineAlbumSpacing = settings.inlineSpacingRows;
    _displaySize = settings.displaySize;
    _queueDisplayStyle = settings.queueStyle;
    _showNowPlayingShading = settings.nowPlayingShading;
    _dimParentheses = settings.dimParentheses;
    _showGroupDuration = settings.showGroupDuration;
    _glassBackground = settings.glass;
    _debugRendering = settings.debugRendering;
    _dragToFinderMove = settings.dragToFinderMove;
}

- (void)applySettings:(const simplaylist::SimPlaylistSettings &)settings {
    [self takeSettings:settings];
    [self setNeedsDisplay:YES];
}

#pragma mark - View Configuration

- (BOOL)isFlipped {
    return YES;  // Top-left origin for easier layout
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (BOOL)becomeFirstResponder {
    [self setNeedsDisplay:YES];
    return YES;
}

- (BOOL)resignFirstResponder {
    [self setNeedsDisplay:YES];
    return YES;
}

- (void)setDecorationsEnabled:(BOOL)decorationsEnabled {
    _decorationsEnabled = decorationsEnabled;
    [self updateTrackingAreas];  // (Un)register the decorator tooltip rect
}

// The hover NSTrackingArea was removed with _hoveredRow; this override now
// only manages the decorator tooltip rect (NSToolTipOwner, no tracking area).
- (void)updateTrackingAreas {
    [super updateTrackingAreas];

    // Decorator tooltips: one dynamic full-bounds tooltip rect; the string is
    // resolved per point in view:stringForToolTip:point:userData:. Registered
    // only when a provider exists (zero-provider guard).
    [self removeAllToolTips];
    if (_decorationsEnabled) {
        [self addToolTipRect:self.bounds owner:self userData:NULL];
    }
}

// NSToolTipOwner: resolve the decoration tooltip for the row under the cursor.
- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    if (!_decorationsEnabled ||
        ![_delegate respondsToSelector:@selector(playlistView:rowDecorationForPlaylistIndex:)]) {
        return nil;
    }
    NSInteger row = [self rowAtPoint:point];
    if (row < 0) return nil;
    NSInteger playlistIndex = [self playlistIndexForRow:row];
    if (playlistIndex < 0) return nil;
    RowDecoration *decoration = [_delegate playlistView:self rowDecorationForPlaylistIndex:playlistIndex];
    return decoration.tooltip.length > 0 ? decoration.tooltip : nil;
}

#pragma mark - Data Management

- (void)sizeFrameToContent {
    // Update frame size to match content for proper scrolling
    NSSize contentSize = [self calculatedContentSize];

    // Ensure minimum size matches scroll view's visible area
    // This is CRITICAL for empty playlists to receive drag events
    NSScrollView *scrollView = self.enclosingScrollView;
    if (scrollView) {
        NSSize visibleSize = scrollView.documentVisibleRect.size;
        contentSize.height = MAX(contentSize.height, visibleSize.height);
        contentSize.width = MAX(contentSize.width, visibleSize.width);
    }

    // Only trigger layout if frame size actually changed
    if (!NSEqualSizes(self.frame.size, contentSize)) {
        [self setFrameSize:contentSize];
        [self invalidateIntrinsicContentSize];
    }
}

- (void)reloadData {
    _layoutGeneration++;
    [self sizeFrameToContent];
    // Force full visible rect redraw on next drawRect: to prevent stale
    // copy-on-scroll pixels when group data has changed
    _needsFullRedraw = YES;
    [self setNeedsDisplay:YES];
}

// The order is load-bearing. The padding cache has to exist before the subgroup row cache,
// and the frame height depends on both. Setting everything first means no reader sees half a
// layout, and the frame changes once rather than clamping the scroll offset on the way.
- (void)applyDisplayLayout:(const simplaylist::DisplayLayout &)layout {
    _layout.itemCount = (NSInteger)layout.itemCount;
    _layout.groupStarts = layout.groupStarts;
    _groupHeaders = layout.groupHeaders;
    _layout.groupPaddingRows = layout.groupPaddingRows;
    _layout.subgroupStarts = layout.subgroupStarts;
    _layout.subgroupHeaders = layout.subgroupHeaders;
    _layout.subgroupCountPerGroup = layout.subgroupCountPerGroup;
    _layout.detectedGroupRange = layout.detectedGroups;

    SPL_BEGIN(apply_cache);
    [_layout rebuildPaddingCache];
    [_layout rebuildSubgroupRowCache];
    SPL_END(apply_cache);

    // A row number means another place from here on.
    _dropTargetRow = -1;

    SPL_BEGIN(frame);
    [self reloadData];
    SPL_END(frame);
}

#pragma mark - Layout Calculations

// Returns total row count: itemCount + groupCount + subgroupCount (each group/subgroup adds 1 header row)
// Only style 3 (under album art) has no header rows - header text is below album art
// NOTE: The sparse-group row/index arithmetic below lives in PlaylistLayoutModel
// (Core/PlaylistLayoutModel.*) so it can be unit-tested without an NSView/host.
// These methods forward to _layout, which mirrors the view's geometry ivars.

- (NSInteger)rowCount {
    return [_layout rowCount];
}

// Row mapping — forwards to PlaylistLayoutModel, which precomputes each group's
// header row and binary-searches the group and subgroup arrays for the rest.
// The banner here used to claim a flat O(log g), which was wrong: before the
// header rows were precomputed these queries nested up to four searches. See
// the note on _groupHeaderRows in PlaylistLayoutModel.mm, and the measured
// probe counts in Tests/RowMappingBudgetTests.mm.
#pragma mark - Row Mapping

- (NSInteger)groupIndexForRow:(NSInteger)row {
    return [_layout groupIndexForRow:row];
}

- (NSInteger)rowForGroupHeader:(NSInteger)groupIndex {
    return [_layout rowForGroupHeader:groupIndex];
}

- (BOOL)isRowGroupHeader:(NSInteger)row {
    return [_layout isRowGroupHeader:row];
}

- (BOOL)isRowPaddingRow:(NSInteger)row {
    return [_layout isRowPaddingRow:row];
}

- (NSInteger)playlistIndexForRow:(NSInteger)row {
    return [_layout playlistIndexForRow:row];
}

- (NSInteger)rowForPlaylistIndex:(NSInteger)playlistIndex {
    return [_layout rowForPlaylistIndex:playlistIndex];
}

// Clear formatted values cache (call when playlist changes)
- (void)clearFormattedValuesCache {
    [_formattedValuesCache removeAllObjects];
}

- (NSRange)playlistIndexRangeForGroup:(NSInteger)groupIndex {
    return [_layout playlistIndexRangeForGroup:groupIndex];
}

- (BOOL)isRowSubgroupHeader:(NSInteger)row {
    return [_layout isRowSubgroupHeader:row];
}

- (NSString *)subgroupHeaderForRow:(NSInteger)row {
    return [_layout subgroupHeaderForRow:row];
}

- (NSSize)intrinsicContentSize {
    // CRITICAL: Return no intrinsic size to allow flexible resizing.
    // Returning actual dimensions causes container limiting - the view
    // resists shrinking when user tries to expand adjacent columns.
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

// Internal method for calculating actual content size (for frame/scrolling)
- (NSSize)calculatedContentSize {
    CGFloat totalHeight = [self totalContentHeightCached];
    CGFloat totalWidth = [self totalColumnWidth] + _groupColumnWidth + _decorationGutterWidth;
    return NSMakeSize(totalWidth, totalHeight);
}

- (CGFloat)totalColumnWidth {
    CGFloat width = 0;
    for (ColumnDefinition *col in _columns) {
        width += col.width;
    }
    return width;
}

// Pixel geometry — forwards to PlaylistLayoutModel (pure, unit-testable).
- (CGFloat)yOffsetForRow:(NSInteger)row {
    return [_layout yOffsetForRow:row];
}

// Kept in the view: needs self.bounds for the row width. Geometry comes from the model.
- (NSRect)rectForRow:(NSInteger)row {
    NSInteger totalRows = [self rowCount];
    if (row < 0 || row >= totalRows) {
        return NSZeroRect;
    }
    CGFloat y = [_layout yOffsetForRow:row];
    CGFloat h = [_layout heightForRow:row];
    return NSMakeRect(0, y, self.bounds.size.width, h);
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    return [_layout rowAtPoint:point];
}

- (NSInteger)insertionPlaylistIndexForDropRow:(NSInteger)row {
    return [_layout insertionPlaylistIndexForDropRow:row];
}

- (CGFloat)totalContentHeightCached {
    return [_layout totalContentHeightCached];
}

- (CGFloat)pixelHeightForGroup:(NSInteger)groupIndex {
    return [_layout pixelHeightForGroup:groupIndex];
}

#pragma mark - Drawing (Virtual Scrolling - SPARSE MODEL)

- (void)drawRect:(NSRect)dirtyRect {
    // The display pass comes when the runloop gets to it, and in a background launch not at all while the window is
    // covered, so a line from a draw (a column's formatting failed) is in no list operation's (SPL_CONSOLE_ASIDE).
    SPL_CONSOLE_ASIDE();
    SPL_BEGIN(draw);
    [super drawRect:dirtyRect];

    // After group data changes, NSScrollView's copy-on-scroll may have copied stale
    // pixels from before the change. Expand dirtyRect to full visible rect to ensure
    // all visible rows are redrawn with current data.
    if (_needsFullRedraw) {
        _needsFullRedraw = NO;
        dirtyRect = [self visibleRect];
    }

    // Background - skip for glass mode to let underlying effect show through
    if (!_glassBackground) {
        [fb2k_ui::backgroundColor() setFill];
        NSRectFill(dirtyRect);
    }

    // Before any art is looked up, and for an empty list too, which needs no art any more.
    [self prepareArtForDraw];

    NSInteger totalRows = [self rowCount];
    if (totalRows == 0) {
        [self drawEmptyStateInRect:dirtyRect];
        SPL_END(draw);
        SPL_ON_DRAW(self, dirtyRect);
        return;
    }

    // Draw using sparse model
    [self drawSparseModelInRect:dirtyRect];
    SPL_END(draw);
    SPL_ON_DRAW(self, dirtyRect);
}

#pragma mark - Sparse Model Drawing

- (void)drawSparseModelInRect:(NSRect)dirtyRect {
    // Derive row range from dirtyRect so we draw exactly what AppKit says needs
    // drawing. AppKit issues a dirty rect only for the newly exposed strip on
    // scroll — deriving from dirtyRect ensures those rows are always covered.
    NSInteger firstRow = [self rowAtPoint:NSMakePoint(0, NSMinY(dirtyRect))];
    NSInteger lastRow = [self rowAtPoint:NSMakePoint(0, NSMaxY(dirtyRect))];

    NSInteger totalRows = [self rowCount];
    if (firstRow < 0) firstRow = 0;
    if (lastRow < 0 || lastRow >= totalRows) lastRow = totalRows - 1;

    // Decorator providers: let the delegate batch-resolve decorations for the
    // visible range + overscan (off-main; results land via invalidation).
    // Zero providers registered => decorationsEnabled is NO and this whole
    // block is a single branch.
    if (_decorationsEnabled &&
        [_delegate respondsToSelector:@selector(playlistView:prepareDecorationsForRowRange:)]) {
        const NSInteger overscan = 32;
        NSInteger prepFirst = MAX((NSInteger)0, firstRow - overscan);
        NSInteger prepLast = MIN(totalRows - 1, lastRow + overscan);
        [_delegate playlistView:self
            prepareDecorationsForRowRange:NSMakeRange(prepFirst, prepLast - prepFirst + 1)];
    }

    // STEP 1: Fill group column background FIRST (before any content)
    // This ensures header text drawn later won't be covered
    if (_groupColumnWidth > 0 && _layout.groupStarts.count > 0) {
        [self fillGroupColumnBackgroundInRect:dirtyRect firstRow:firstRow lastRow:lastRow];
    }

    // STEP 2: Draw only visible rows (typically ~30 rows)
    // Draw every row in the range without a per-row dirtyRect intersection test —
    // the range comes from dirtyRect itself, and the extra test would re-introduce
    // the sub-pixel boundary mismatches that left unrendered strips at scroll edges.
    // A draw that stays in the group column is a different matter: all of a row starts to the right of it
    // but style 1's header text, and laying out every cell for nothing is most of what a draw costs. It's
    // what a cover's arrival and a return to rows already drawn ask for, and artColumnRightEdge keeps those
    // inside this test at any width of a column that holds its cover. A cover wider than its column is marked
    // past the width, and that draw lays out the rows as a full one does.
    const BOOL onlyGroupColumn = NSMaxX(dirtyRect) <= _groupColumnWidth;
    for (NSInteger row = firstRow; row <= lastRow; row++) {
        if (onlyGroupColumn && (_layout.headerDisplayStyle != 1 || ![self isRowGroupHeader:row])) continue;
        NSRect rowRect = [self rectForRow:row];
        [self drawSparseRow:row inRect:rowRect];
    }

    // STEP 3: Draw album art on top (after all row content)
    if (_groupColumnWidth > 0 && _layout.groupStarts.count > 0) {
        SPL_BEGIN(draw_art);
        [self drawAlbumArtInRect:dirtyRect firstRow:firstRow lastRow:lastRow];
        SPL_END(draw_art);
    }

    // Draw focus ring - only on valid track rows, not during drag operations
    if (!_isDragging && _dropTargetRow < 0 && !_suppressFocusRing &&
        self.window.firstResponder == self && _selection.focusIndex >= 0 && _selection.focusIndex < _layout.itemCount) {
        NSInteger focusRow = [self rowForPlaylistIndex:_selection.focusIndex];
        // Verify this row maps back to a valid track (not header/subgroup/padding)
        if (focusRow >= 0 && focusRow >= firstRow && focusRow <= lastRow) {
            NSInteger verifyIndex = [self playlistIndexForRow:focusRow];
            if (verifyIndex == _selection.focusIndex) {
                NSRect focusRect = [self rectForRow:focusRow];
                [self drawFocusRingForRect:focusRect];
            }
        }
    }

    // Draw drop indicator
    if (_dropTargetRow >= 0) {
        [self drawDropIndicatorAtRow:_dropTargetRow];
    }
}

// Draw a single row using sparse model
- (void)drawSparseRow:(NSInteger)row inRect:(NSRect)rect {
    BOOL isHeader = [self isRowGroupHeader:row];
    BOOL isSubgroupHeader = [self isRowSubgroupHeader:row];
    BOOL isPadding = [self isRowPaddingRow:row];
    NSInteger playlistIndex = (isHeader || isSubgroupHeader || isPadding) ? -1 : [self playlistIndexForRow:row];

    // Unmapped row: draw debug diagnostic if enabled, otherwise skip silently
    if (!isHeader && !isSubgroupHeader && !isPadding && playlistIndex < 0) {
        if (_debugRendering) {
            NSInteger groupIndex = [self groupIndexForRow:row];
            NSInteger headerRow = [self rowForGroupHeader:groupIndex];
            NSInteger rowInGroup = row - headerRow;
            NSInteger gStart = (groupIndex >= 0 && groupIndex < (NSInteger)_layout.groupStarts.count)
                ? [_layout.groupStarts[groupIndex] integerValue] : -1;
            NSInteger gEnd = (groupIndex + 1 < (NSInteger)_layout.groupStarts.count)
                ? [_layout.groupStarts[groupIndex + 1] integerValue] : _layout.itemCount;
            NSInteger subgroupsInGroup = (groupIndex >= 0 && groupIndex < (NSInteger)_layout.subgroupCountPerGroup.count)
                ? [_layout.subgroupCountPerGroup[groupIndex] integerValue] : 0;
            NSInteger paddingInGroup = (groupIndex >= 0 && groupIndex < (NSInteger)_layout.groupPaddingRows.count)
                ? [_layout.groupPaddingRows[groupIndex] integerValue] : 0;
            NSString *diag = [NSString stringWithFormat:@"BLANK r%ld g%ld rIG%ld gS%ld-%ld sg%ld pad%ld tot%ld",
                              (long)row, (long)groupIndex, (long)rowInGroup,
                              (long)gStart, (long)gEnd, (long)subgroupsInGroup,
                              (long)paddingInGroup, (long)[self rowCount]];
            NSDictionary *attrs = @{
                NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9 weight:NSFontWeightRegular],
                NSForegroundColorAttributeName: [NSColor systemRedColor]
            };
            [diag drawInRect:NSMakeRect(_groupColumnWidth + 4, rect.origin.y + 2, rect.size.width - _groupColumnWidth - 8, rect.size.height - 4) withAttributes:attrs];
        }
        return;
    }

    // Padding rows are empty - just return (background already drawn)
    if (isPadding) {
        return;
    }

    // Check selection and playing state
    BOOL isSelected = (playlistIndex >= 0 && [_selectedIndices containsIndex:playlistIndex]);
    BOOL isPlaying = (playlistIndex >= 0 && playlistIndex == _playingIndex);

    // Row decoration (decorator providers): cache-only lookup, tint drawn
    // UNDER the selection/playing background.
    RowDecoration *decoration = nil;
    if (_decorationsEnabled && playlistIndex >= 0 &&
        [_delegate respondsToSelector:@selector(playlistView:rowDecorationForPlaylistIndex:)]) {
        decoration = [_delegate playlistView:self rowDecorationForPlaylistIndex:playlistIndex];
        NSColor *tint = colorFromRGBA(decoration.tintRGBA);
        if (tint) {
            [tint setFill];
            NSRectFillUsingOperation(NSMakeRect(_groupColumnWidth, rect.origin.y,
                                                rect.size.width - _groupColumnWidth, rect.size.height),
                                     NSCompositingOperationSourceOver);
        }
    }

    // Selection/playing background - only in columns area, not album art column
    BOOL shouldDrawBackground = isSelected || (isPlaying && _showNowPlayingShading);
    if (shouldDrawBackground) {
        NSRect contentRect = NSMakeRect(_groupColumnWidth, rect.origin.y,
                                        rect.size.width - _groupColumnWidth, rect.size.height);
        if (isSelected) {
            [fb2k_ui::selectedBackgroundColor() setFill];
        } else {
            [[[NSColor systemYellowColor] colorWithAlphaComponent:0.15] setFill];
        }
        NSRectFill(contentRect);
    }

    if (isHeader) {
        NSInteger groupIndex = [self groupIndexForRow:row];
        [self drawSparseHeaderRow:groupIndex inRect:rect];
    } else if (isSubgroupHeader) {
        NSString *subgroupText = [self subgroupHeaderForRow:row];
        [self drawSparseSubgroupRow:subgroupText inRect:rect];
    } else {
        [self drawSparseTrackRow:playlistIndex inRect:rect selected:isSelected playing:isPlaying
                      decoration:decoration];
    }
}

// Draw group header row - text position depends on headerDisplayStyle
// Style 0: Above tracks (text in content area after album art column)
// Style 1: Album art aligned (text aligned with album art left edge)
// Style 2: Header row, but album art starts at same Y (text in content area)
// Style 3: Not used (no header rows)
// An estimated group's row is a blank band: no text, time, badge or line.
- (void)drawSparseHeaderRow:(NSInteger)groupIndex inRect:(NSRect)rect {
    if (groupIndex < 0 || groupIndex >= (NSInteger)_groupHeaders.count) return;
    if (![_layout isGroupDetected:groupIndex]) return;

    // Text attributes: bold, primary color. Fixed contents, so one allocation
    // for the process lifetime instead of one per header row per frame
    // (labelColor stays dynamic — the appearance is resolved at draw time).
    static NSDictionary *attrs;
    static dispatch_once_t headerAttrsOnce;
    dispatch_once(&headerAttrsOnce, ^{
        attrs = @{
            NSFontAttributeName: [NSFont boldSystemFontOfSize:12],
            NSForegroundColorAttributeName: [NSColor labelColor]
        };
    });

    // Build attributed string: title + optional duration
    NSAttributedString *displayString = [self headerAttributedStringForGroup:groupIndex
                                                                  titleAttrs:attrs];
    NSSize textSize = displayString.size;

    CGFloat textX;
    CGFloat textY;
    CGFloat lineStartX;
    CGFloat lineEndX = rect.size.width - 8;
    CGFloat lineY;

    if (_layout.headerDisplayStyle == 1) {
        // Style 1 (Album art aligned): text aligned with album art left edge, where a draw puts a cover at this
        // size. One in a group too short for that is smaller, and centred.
        const CGFloat artSide = MAX([self configuredArtSize], kMinArtSize);
        textX = NSMinX([self artRectAtX:simplaylist::art::artColumnX(_groupColumnWidth, artSide) y:0 points:artSide]);
        // Center text vertically in the (now variable height) row
        textY = rect.origin.y + (rect.size.height - textSize.height) / 2;
        lineStartX = textX + textSize.width + 12;
        lineY = rect.origin.y + rect.size.height / 2;
    } else if (_layout.headerDisplayStyle == 2) {
        // Style 2 (Inline): a plain row, text centred like the tracks below it
        textX = _groupColumnWidth + _decorationGutterWidth + 8;
        textY = rect.origin.y + (rect.size.height - textSize.height) / 2;
        lineStartX = lineEndX + 1;  // No line for style 2
        lineY = 0;
    } else {
        // Style 0: text starts after album art column
        textX = _groupColumnWidth + _decorationGutterWidth + 8;
        // Center text vertically in the (now variable height) row
        textY = rect.origin.y + (rect.size.height - textSize.height) / 2;
        lineStartX = textX + textSize.width + 12;
        lineY = rect.origin.y + rect.size.height / 2;
    }

    // Draw header text (title + optional duration)
    [displayString drawAtPoint:NSMakePoint(textX, textY)];

    // Draw horizontal line after text (not for style 2 - inline mode)
    if (_layout.headerDisplayStyle != 2 && lineStartX < lineEndX) {
        [[NSColor separatorColor] setStroke];
        NSBezierPath *line = [NSBezierPath bezierPath];
        [line moveToPoint:NSMakePoint(lineStartX, lineY)];
        [line lineToPoint:NSMakePoint(lineEndX, lineY)];
        line.lineWidth = 1.0;
        [line stroke];
    }
}

// Draw inline header text for style 3 - draws in the group column area below album art
// This is called from drawAlbumArtInRect after album art is drawn
- (void)drawInlineHeaderForGroup:(NSInteger)groupIndex atGroupTop:(CGFloat)groupTop artBottom:(CGFloat)artBottom groupHeight:(CGFloat)groupHeight {
    if (groupIndex < 0 || groupIndex >= (NSInteger)_groupHeaders.count) return;

    // Position: centered below album art in the group column
    CGFloat textY = artBottom + 4;  // Below album art with small padding

    // Available height for text (from artBottom to groupBottom, minus padding)
    CGFloat availableHeight = (groupTop + groupHeight) - textY - 8;
    if (availableHeight < 14) availableHeight = 14;  // Minimum one line

    // Text rect for word-wrapped, centered text
    NSRect textRect = NSMakeRect(4, textY, _groupColumnWidth - 8, availableHeight);

    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = NSTextAlignmentCenter;
    style.lineBreakMode = NSLineBreakByWordWrapping;  // Wrap to multiple lines

    NSDictionary *titleAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
        NSParagraphStyleAttributeName: style
    };

    NSAttributedString *displayString = [self headerAttributedStringForGroup:groupIndex
                                                                  titleAttrs:titleAttrs];
    [displayString drawInRect:textRect];
}

// Returns attributed string for a group header: bold title + optional " • duration" appended in dimmer style
- (NSAttributedString *)headerAttributedStringForGroup:(NSInteger)groupIndex
                                            titleAttrs:(NSDictionary *)titleAttrs {
    NSString *title = _groupHeaders[groupIndex];
    NSMutableAttributedString *result =
        [[NSMutableAttributedString alloc] initWithString:title attributes:titleAttrs];

    BOOL wantDuration = _showGroupDuration && groupIndex < (NSInteger)_groupDurations.count;
    double seconds = wantDuration ? [_groupDurations[groupIndex] doubleValue] : 0;
    if (wantDuration && seconds > 0) {
        NSString *durStr = [NSString stringWithFormat:@"  •  %@", formatGroupDuration(seconds)];
        NSFont *titleFont = titleAttrs[NSFontAttributeName] ?: [NSFont systemFontOfSize:12];
        NSDictionary *durAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:titleFont.pointSize],
            NSForegroundColorAttributeName: [NSColor secondaryLabelColor]
        };
        if (titleAttrs[NSParagraphStyleAttributeName]) {
            NSMutableDictionary *m = [durAttrs mutableCopy];
            m[NSParagraphStyleAttributeName] = titleAttrs[NSParagraphStyleAttributeName];
            durAttrs = m;
        }
        [result appendAttributedString:[[NSAttributedString alloc] initWithString:durStr
                                                                       attributes:durAttrs]];
    }

    [self appendGroupBadgeForGroup:groupIndex to:result titleAttrs:titleAttrs];
    return result;
}

// Appends a decorator-provider badge (e.g. an intake assignment target) to a
// group header attributed string. No-op when decorations are disabled.
- (void)appendGroupBadgeForGroup:(NSInteger)groupIndex
                              to:(NSMutableAttributedString *)header
                      titleAttrs:(NSDictionary *)titleAttrs {
    if (!_decorationsEnabled ||
        ![_delegate respondsToSelector:@selector(playlistView:groupDecorationForGroupIndex:)]) {
        return;
    }
    GroupDecoration *gd = [_delegate playlistView:self groupDecorationForGroupIndex:groupIndex];
    if (gd.badgeText.length == 0) return;

    NSFont *titleFont = titleAttrs[NSFontAttributeName] ?: [NSFont systemFontOfSize:12];
    NSColor *badgeColor = colorFromRGBA(gd.badgeRGBA) ?: [NSColor secondaryLabelColor];
    NSMutableDictionary *badgeAttrs = [@{
        NSFontAttributeName: [NSFont systemFontOfSize:titleFont.pointSize],
        NSForegroundColorAttributeName: badgeColor
    } mutableCopy];
    if (titleAttrs[NSParagraphStyleAttributeName]) {
        badgeAttrs[NSParagraphStyleAttributeName] = titleAttrs[NSParagraphStyleAttributeName];
    }
    NSString *glyph = glyphForIconId(gd.iconId);
    NSString *badge = glyph
        ? [NSString stringWithFormat:@"  %@ %@", glyph, gd.badgeText]
        : [NSString stringWithFormat:@"  %@", gd.badgeText];
    [header appendAttributedString:[[NSAttributedString alloc] initWithString:badge
                                                                    attributes:badgeAttrs]];
}

// Draw subgroup header row - indented, smaller text with line
- (void)drawSparseSubgroupRow:(NSString *)subgroupText inRect:(NSRect)rect {
    if (!subgroupText || subgroupText.length == 0) return;

    // Subgroup text attributes - smaller and secondary color. Fixed contents,
    // so allocated once rather than per subgroup row per frame.
    static NSDictionary *attrs;
    static dispatch_once_t subgroupAttrsOnce;
    dispatch_once(&subgroupAttrsOnce, ^{
        attrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: [NSColor secondaryLabelColor]
        };
    });

    // Calculate text size - indented more than group header
    NSSize textSize = [subgroupText sizeWithAttributes:attrs];
    CGFloat textX = _groupColumnWidth + _decorationGutterWidth + 24;  // More indent than group header
    CGFloat textY = rect.origin.y + (rect.size.height - textSize.height) / 2;

    // Draw subgroup text
    [subgroupText drawAtPoint:NSMakePoint(textX, textY) withAttributes:attrs];

    // Draw horizontal line after text (centered vertically)
    CGFloat lineY = rect.origin.y + rect.size.height / 2;
    CGFloat lineStartX = textX + textSize.width + 8;
    CGFloat lineEndX = rect.size.width - 8;

    if (lineStartX < lineEndX) {
        [[NSColor separatorColor] setStroke];  // Same color as main header line
        NSBezierPath *line = [NSBezierPath bezierPath];
        [line moveToPoint:NSMakePoint(lineStartX, lineY)];
        [line lineToPoint:NSMakePoint(lineEndX, lineY)];
        line.lineWidth = 1.0;  // Same width as main header line
        [line stroke];
    }
}

// Helper: Create attributed string with dimmed parentheses
- (NSAttributedString *)attributedString:(NSString *)text
                                    font:(NSFont *)font
                               textColor:(NSColor *)textColor
                              dimmedColor:(NSColor *)dimmedColor
                          paragraphStyle:(NSParagraphStyle *)style {
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: textColor,
        NSParagraphStyleAttributeName: style
    }];

    // Fast path: no brackets at all — skip the per-character scan (this runs
    // per cell in the draw path; most values have nothing to dim)
    static NSCharacterSet *bracketSet = nil;
    static dispatch_once_t bracketOnce;
    dispatch_once(&bracketOnce, ^{
        bracketSet = [NSCharacterSet characterSetWithCharactersInString:@"()[]"];
    });
    if ([text rangeOfCharacterFromSet:bracketSet].location == NSNotFound) {
        return result;
    }

    // Find and dim text inside () and []
    NSUInteger length = text.length;
    NSInteger parenDepth = 0;  // () depth
    NSInteger bracketDepth = 0;  // [] depth

    // Copy the UTF-16 units out once - one characterAtIndex: message per unit
    // adds up in the per-cell draw path. Cell values are short, so keep the
    // common case on the stack: the heap buffer is only for outliers.
    constexpr NSUInteger kStackChars = 256;
    unichar stackChars[kStackChars];
    std::vector<unichar> heapChars;
    unichar *chars = stackChars;
    if (length > kStackChars) {
        heapChars.resize(length);
        chars = heapChars.data();
    }
    [text getCharacters:chars range:NSMakeRange(0, length)];

    // Apply the dim color per contiguous run, not per character - each
    // addAttribute: call splits/merges attribute runs, and this is in the
    // per-cell draw path.
    NSInteger dimRunStart = -1;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = chars[i];
        BOOL dim;

        if (c == '(' || c == '[') {
            // Start of parentheses/bracket - dim from this character
            if (c == '(') parenDepth++;
            else bracketDepth++;
            dim = YES;
        } else if (c == ')' || c == ']') {
            // End of parentheses/bracket - dim this character too
            dim = YES;
            if (c == ')' && parenDepth > 0) parenDepth--;
            else if (c == ']' && bracketDepth > 0) bracketDepth--;
        } else {
            // Inside parentheses/brackets - dim
            dim = (parenDepth > 0 || bracketDepth > 0);
        }

        if (dim) {
            if (dimRunStart < 0) dimRunStart = (NSInteger)i;
        } else if (dimRunStart >= 0) {
            [result addAttribute:NSForegroundColorAttributeName
                           value:dimmedColor
                           range:NSMakeRange((NSUInteger)dimRunStart, i - (NSUInteger)dimRunStart)];
            dimRunStart = -1;
        }
    }
    if (dimRunStart >= 0) {
        [result addAttribute:NSForegroundColorAttributeName
                       value:dimmedColor
                       range:NSMakeRange((NSUInteger)dimRunStart, length - (NSUInteger)dimRunStart)];
    }

    return result;
}

// Immutable per-alignment paragraph styles — one allocation for the process
// lifetime instead of one per cell per frame.
static NSParagraphStyle *paragraphStyleForAlignment(ColumnAlignment alignment) {
    static NSParagraphStyle *left, *center, *right;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableParagraphStyle *s = [[NSMutableParagraphStyle alloc] init];
        s.lineBreakMode = NSLineBreakByTruncatingTail;
        s.alignment = NSTextAlignmentLeft;
        left = [s copy];
        s.alignment = NSTextAlignmentCenter;
        center = [s copy];
        s.alignment = NSTextAlignmentRight;
        right = [s copy];
    });
    switch (alignment) {
        case ColumnAlignmentCenter: return center;
        case ColumnAlignmentRight: return right;
        default: return left;
    }
}

// Draw track row with lazy column formatting
- (void)drawSparseTrackRow:(NSInteger)playlistIndex inRect:(NSRect)rect selected:(BOOL)selected playing:(BOOL)playing
                decoration:(RowDecoration *)decoration {
    if (playlistIndex < 0) return;

    // Get cached column values or request from delegate
    NSNumber *indexKey = @(playlistIndex);
    NSArray<NSString *> *columnValues = [_formattedValuesCache objectForKey:indexKey];
    if (!columnValues && _delegate && _delegateHasColumnValues) {
        columnValues = [_delegate playlistView:self columnValuesForPlaylistIndex:playlistIndex];
        if (columnValues) {
            [_formattedValuesCache setObject:columnValues forKey:indexKey];
        }
    }

    if (!columnValues) {
        if (_debugRendering) {
            NSString *diag = [NSString stringWithFormat:@"NIL VALUES idx%ld", (long)playlistIndex];
            NSDictionary *attrs = @{
                NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9 weight:NSFontWeightRegular],
                NSForegroundColorAttributeName: [NSColor systemOrangeColor]
            };
            [diag drawInRect:NSMakeRect(_groupColumnWidth + 4, rect.origin.y + 2, rect.size.width - _groupColumnWidth - 8, rect.size.height - 4) withAttributes:attrs];
        }
        return;
    }

    // Draw columns (shifted right by the decoration gutter when providers exist)
    CGFloat x = _groupColumnWidth + _decorationGutterWidth;
    NSColor *textColor = selected ? fb2k_ui::selectedTextColor() : fb2k_ui::textColor();
    // Only the dim-parentheses path reads this; deriving it unconditionally
    // allocated a color per selected row per frame that was never used.
    NSColor *dimmedColor = nil;
    if (_dimParentheses) {
        dimmedColor = selected ? [fb2k_ui::selectedTextColor() colorWithAlphaComponent:0.5]
                               : fb2k_ui::secondaryTextColor();
    }
    // Font size from shared UIStyles
    fb2k_ui::SizeVariant size = static_cast<fb2k_ui::SizeVariant>(_displaySize);
    NSFont *font = fb2k_ui::rowFont(size);

    // Calculate vertical centering with equal top/bottom padding
    CGFloat textHeight = font.ascender - font.descender;
    CGFloat verticalPadding = round((rect.size.height - textHeight) / 2.0);

    // Decoration status icon in the leading gutter column
    if (_decorationGutterWidth > 0 && decoration.iconId != 0) {
        NSString *glyph = glyphForIconId(decoration.iconId);
        if (glyph) {
            NSColor *iconColor = colorFromRGBA(decoration.iconRGBA)
                ?: (selected ? fb2k_ui::selectedTextColor() : fb2k_ui::secondaryTextColor());
            NSDictionary *iconAttrs = @{
                NSFontAttributeName: [NSFont systemFontOfSize:font.pointSize],
                NSForegroundColorAttributeName: iconColor
            };
            NSSize glyphSize = [glyph sizeWithAttributes:iconAttrs];
            CGFloat iconX = _groupColumnWidth + round((_decorationGutterWidth - glyphSize.width) / 2.0);
            [glyph drawAtPoint:NSMakePoint(iconX, rect.origin.y + verticalPadding)
                withAttributes:iconAttrs];
        }
    }

    for (NSUInteger colIndex = 0; colIndex < _columns.count; colIndex++) {
        ColumnDefinition *col = _columns[colIndex];

        // Center text vertically within row
        NSRect colRect = NSMakeRect(x + 4, rect.origin.y + verticalPadding,
                                    col.width - 8, textHeight);

        NSString *value = (colIndex < columnValues.count) ? columnValues[colIndex] : @"";

        // For first column, prepend play indicator if this is the playing track
        if (colIndex == 0 && playing) {
            value = [NSString stringWithFormat:@"\u25B6 %@", value];  // Play triangle
        }

        NSParagraphStyle *style = paragraphStyleForAlignment(col.alignment);

        // Queue column with accent style: use system accent color for non-empty values
        BOOL isQueueAccent = (_queueDisplayStyle == 1 &&
                              col.kind == ColumnKindQueuePosition &&
                              value.length > 0);
        NSColor *cellColor = isQueueAccent ? [NSColor controlAccentColor] : textColor;

        if (_dimParentheses && !isQueueAccent) {
            // Draw with dimmed parentheses
            NSAttributedString *attrStr = [self attributedString:value
                                                            font:font
                                                       textColor:cellColor
                                                      dimmedColor:dimmedColor
                                                  paragraphStyle:style];
            if (decoration.strikethrough) {
                NSMutableAttributedString *struck = [attrStr mutableCopy];
                [struck addAttribute:NSStrikethroughStyleAttributeName
                               value:@(NSUnderlineStyleSingle)
                               range:NSMakeRange(0, struck.length)];
                attrStr = struck;
            }
            [attrStr drawInRect:colRect];
        } else {
            // Draw normally (or queue accent)
            NSDictionary *attrs = @{
                NSFontAttributeName: font,
                NSForegroundColorAttributeName: cellColor,
                NSParagraphStyleAttributeName: style
            };
            if (decoration.strikethrough) {
                NSMutableDictionary *struck = [attrs mutableCopy];
                struck[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
                attrs = struck;
            }
            [value drawInRect:colRect withAttributes:attrs];
        }
        x += col.width;
    }
}

// Fill group column background (called BEFORE drawing row content).
// firstRow/lastRow come from the caller, which already derived them from the
// same dirtyRect: re-deriving them here cost two more rowAtPoint: probes (each
// a nested binary search) per draw.
- (void)fillGroupColumnBackgroundInRect:(NSRect)dirtyRect
                               firstRow:(NSInteger)firstRow
                                lastRow:(NSInteger)lastRow {
    // Skip background fill for glass mode - let the effect show through
    if (_glassBackground) return;
    if (_layout.groupStarts.count == 0) return;

    NSRect visibleRect = [self visibleRect];

    // Style 1: Leave header row area unfilled so header text at x=8 is visible
    // Styles 0, 2, 3: Fill entire column

    if (_layout.headerDisplayStyle == 1) {
        // Style 1: Fill only the track areas (below each header row). Every
        // fill is intersected with dirtyRect, so the dirtyRect-derived row
        // range covers exactly the same pixels the visibleRect range did.
        NSInteger firstGroupIndex = [self groupIndexForRow:firstRow];
        NSInteger lastGroupIndex = [self groupIndexForRow:lastRow];

        for (NSInteger g = firstGroupIndex; g <= lastGroupIndex && g < (NSInteger)_layout.groupStarts.count; g++) {
            NSInteger groupStartRow = [self rowForGroupHeader:g];
            CGFloat groupTop = [self yOffsetForRow:groupStartRow];
            CGFloat groupHeight = [self pixelHeightForGroup:g];
            CGFloat headerOffset = _layout.headerHeight;  // Style 1 has header rows

            // Fill only below the header row
            NSRect groupColRect = NSMakeRect(0, groupTop + headerOffset, _groupColumnWidth, groupHeight - headerOffset);
            if (NSIntersectsRect(groupColRect, dirtyRect)) {
                [fb2k_ui::backgroundColor() setFill];
                NSRectFill(NSIntersectionRect(groupColRect, dirtyRect));
            }
        }
    } else {
        // Styles 0, 2, 3: Fill entire group column with background
        NSRect groupColRect = NSMakeRect(0, NSMinY(visibleRect), _groupColumnWidth, visibleRect.size.height);
        if (NSIntersectsRect(groupColRect, dirtyRect)) {
            [fb2k_ui::backgroundColor() setFill];
            NSRectFill(NSIntersectionRect(groupColRect, dirtyRect));
        }
    }
}

// The groups from one height to another. Out of the rows on either side means up to that end.
- (NSRange)groupRangeFromY:(CGFloat)top toY:(CGFloat)bottom {
    const NSInteger lastRowOfAll = [self rowCount] - 1;
    NSInteger firstRow = [self rowAtPoint:NSMakePoint(0, top)];
    NSInteger lastRow = [self rowAtPoint:NSMakePoint(0, bottom)];
    if (firstRow < 0) firstRow = top <= 0 ? 0 : lastRowOfAll;
    if (lastRow < 0) lastRow = lastRowOfAll;
    const NSInteger firstGroup = [self groupIndexForRow:firstRow];
    const NSInteger lastGroup = [self groupIndexForRow:lastRow];
    if (firstGroup < 0 || lastGroup < firstGroup) return NSMakeRange(0, 0);
    return NSMakeRange((NSUInteger)firstGroup, (NSUInteger)(lastGroup - firstGroup + 1));
}

// The visible rect and not the dirty rect, which on a scroll is only the newly exposed strip, and on a return
// to rows already drawn only the column there.
- (void)prepareArtForDraw {
    if (!_delegateHasPrepareArt) return;
    NSRange groups = NSMakeRange(0, 0);
    NSRange visibleGroups = NSMakeRange(0, 0);
    if (_groupColumnWidth > 0 && _layout.groupStarts.count > 0 && [self rowCount] > 0) {
        const NSRect visible = [self visibleRect];
        if (NSIsEmptyRect(visible)) return;
        const CGFloat screen = visible.size.height;
        // An estimated group's first track is whichever comes at that number, so its art is nothing anyone wants.
        visibleGroups = [_layout detectedPartOfGroupRange:[self groupRangeFromY:NSMinY(visible) toY:NSMaxY(visible)]];
        groups = [_layout detectedPartOfGroupRange:[self groupRangeFromY:NSMinY(visible) - screen toY:NSMaxY(visible) + screen]];
    }
    [_delegate playlistView:self
        prepareArtForGroupRange:groups
              visibleGroupRange:visibleGroups
               layoutGeneration:_layoutGeneration];
}

- (void)prepareArt {
    if (self.window) [self prepareArtForDraw];
}

// What a cover is drawn at unless its group is too short for that.
- (CGFloat)configuredArtSize {
    // Style 2 sizes the art to whole rows (GroupPadding.h), so it ends the
    // same distance above the next album whatever the configured size.
    return _layout.headerDisplayStyle == 2 ? simplaylist::inlineArtSize(_albumArtSize, _layout.rowHeight)
                                           : _albumArtSize;
}

// Device pixels per point for a cover. A view with no window has 0, which counts as 1.
- (CGFloat)artScale {
    CGFloat scale = self.window.backingScaleFactor;
#if SIMPLAYLIST_PROBE
    if (self.probeArtScale > 0) scale = self.probeArtScale;
#endif
    return scale > 0 ? scale : 1;
}

- (int)artPixels {
    return simplaylist::art::artDecodePixels(MAX([self configuredArtSize], kMinArtSize), [self artScale]);
}

// Where a cover goes: on whole device pixels, and a whole number of them on a side, which is what makes a
// cover decoded to -artPixels a 1:1 draw into the layer. An odd gap in the group column centres it on half
// a point, and at 1x that resamples every pixel of it. Done in the view's own coordinates, as the layer's
// raster is the view's own and a scroll only moves it, so the rect stays where it is at any scroll. What the
// compositor makes of a layer that's been scrolled to no whole pixel is another matter, and not ours.
- (NSRect)artRectAtX:(CGFloat)x y:(CGFloat)y points:(CGFloat)points {
    const CGFloat scale = [self artScale];
    const CGFloat side = simplaylist::art::artDrawnPixels(points, scale) / scale;
    return NSMakeRect(simplaylist::art::artOnWholePixels(x, scale), simplaylist::art::artOnWholePixels(y, scale), side, side);
}

// On another display a cover may want another size. The next draw asks for it, before it looks any up.
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self setNeedsDisplay:YES];
}

// What a cover's arrival redraws: the group column in view, and further only if a cover at this size goes
// past it. Everything in it is drawn again as a full draw would, and art puts nothing outside it. Whole
// device pixels, so that a glyph or a line crossing the edge isn't blended in twice.
- (NSRect)artColumnRectInView {
    const NSRect visible = [self visibleRect];
    const simplaylist::art::ArtMarkRect column =
        simplaylist::art::artColumnInView(_groupColumnWidth, MAX([self configuredArtSize], kMinArtSize), [self artScale],
                                          NSMinX(visible), NSMinY(visible), NSWidth(visible), NSHeight(visible));
    return NSMakeRect(column.x, column.y, column.width, column.height);
}

// The layer keeps what it drew, so rows that come back into view bring no draw, and neither does a mark clipped
// to the view. So all of the column outside the view stays marked, which a place in view uses up as it draws
// and every change of place sets again. What comes back draws the column there, and a draw is what makes a plan.
- (void)markArtColumnOutsideView {
    if (_layout.groupStarts.count == 0) return;
    SPL_BEGIN(art_mark);
    const NSRect visible = [self visibleRect];
    const simplaylist::art::ArtColumnOutside outside =
        simplaylist::art::artColumnOutsideView(_groupColumnWidth, MAX([self configuredArtSize], kMinArtSize), [self artScale],
                                               NSHeight(self.bounds), NSMinX(visible), NSMinY(visible), NSWidth(visible),
                                               NSHeight(visible));
    for (int i = 0; i < outside.count; i++) {
        const simplaylist::art::ArtMarkRect &rect = outside.rects[i];
        [self setNeedsDisplayInRect:NSMakeRect(rect.x, rect.y, rect.width, rect.height)];
    }
    SPL_END(art_mark, outside.count);
}

// Where a group's cover goes, which a draw and the probe's reading of that draw have to agree on.
- (GroupArtPlace)artPlaceForGroup:(NSInteger)g {
    const CGFloat padding = simplaylist::art::kArtColumnGap;

    // Calculate group's row range
    NSInteger groupStartRow = [self rowForGroupHeader:g];
    CGFloat groupTop = [self yOffsetForRow:groupStartRow];
    CGFloat groupHeight = [self pixelHeightForGroup:g];

    // Style 0, 1: Album art is below header row
    // Style 2: Album art starts at header row Y (next to header text in content area)
    // Style 3: No header row, album art at group top
    CGFloat headerOffset = (_layout.headerDisplayStyle == 0 || _layout.headerDisplayStyle == 1) ? _layout.headerHeight : 0;

    const BOOL inlineStyle = (_layout.headerDisplayStyle == 2);
    CGFloat inset = inlineStyle ? simplaylist::kInlineArtInset : padding;
    CGFloat configuredSize = [self configuredArtSize];

    // Calculate available height for album art (below header if present, minus padding)
    CGFloat availableHeight = groupHeight - headerOffset - inset * 2;

    // Use configured size, bounded only by available height
    CGFloat artSize = MIN(configuredSize, availableHeight);
    artSize = MAX(artSize, kMinArtSize);

    // Album art position - below header row if present, otherwise at group top
    CGFloat artY = groupTop + headerOffset + inset;
    CGFloat artX = simplaylist::art::artColumnX(_groupColumnWidth, artSize);  // Center horizontally
    return GroupArtPlace{groupTop, groupHeight, artY + artSize, [self artRectAtX:artX y:artY points:artSize]};
}

// Draw album art for visible groups (called AFTER drawing row content)
- (void)drawAlbumArtInRect:(NSRect)dirtyRect firstRow:(NSInteger)firstRow lastRow:(NSInteger)lastRow {
    if (_layout.groupStarts.count == 0) return;

    // Find which groups are visible
    NSInteger firstGroupIndex = [self groupIndexForRow:firstRow];
    NSInteger lastGroupIndex = [self groupIndexForRow:lastRow];

    for (NSInteger g = firstGroupIndex; g <= lastGroupIndex && g < (NSInteger)_layout.groupStarts.count; g++) {
        // No art for an estimated group, and in style 3 no text under it either.
        if (![_layout isGroupDetected:g]) continue;

        NSInteger groupStart = [_layout.groupStarts[g] integerValue];
        const GroupArtPlace place = [self artPlaceForGroup:g];
        const NSRect artRect = place.rect;

        // Get album art from cache or delegate
        NSImage *albumArt = nil;
        if (_delegate && _delegateHasAlbumArt) {
            albumArt = [_delegate playlistView:self albumArtForGroupAtPlaylistIndex:groupStart];
        }
        SPL_NOTE_ART(albumArt);
        SPL_NOTE_ART_RECT(self, g, artRect, albumArt);

        if (albumArt) {
            [albumArt drawInRect:artRect
                        fromRect:NSZeroRect
                       operation:NSCompositingOperationSourceOver
                        fraction:1.0
                  respectFlipped:YES
                           hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
        } else {
            [self drawAlbumArtPlaceholderInRect:artRect];
        }

        // For style 3 (under album art), draw header text below album art in the group column
        if (_layout.headerDisplayStyle == 3) {
            [self drawInlineHeaderForGroup:g atGroupTop:place.groupTop artBottom:place.artBottom groupHeight:place.groupHeight];
        }
    }
}

- (void)drawDropIndicatorAtRow:(NSInteger)row {
    CGFloat y;
    NSInteger count = [self rowCount];
    if (row >= count) {
        // Drop at end - use total content height
        y = [self totalContentHeightCached];
    } else {
        y = [self yOffsetForRow:row];
    }

    // Draw a thick blue line
    [[NSColor systemBlueColor] setFill];
    NSRect indicatorRect = NSMakeRect(_groupColumnWidth, y - 1, self.bounds.size.width - _groupColumnWidth, 3);
    NSRectFill(indicatorRect);
}

- (void)drawEmptyStateInRect:(NSRect)rect {
    NSString *text = @"Playlist is empty";
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:14],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor]
    };
    NSSize textSize = [text sizeWithAttributes:attrs];
    // Center within the visible rect, not the dirty rect (partial redraws
    // would otherwise shift the message)
    NSRect visible = [self visibleRect];
    NSPoint point = NSMakePoint(
        NSMidX(visible) - textSize.width / 2,
        NSMidY(visible) - textSize.height / 2
    );
    [text drawAtPoint:point withAttributes:attrs];
}

- (void)drawFocusRingForRect:(NSRect)rect {
    // Only draw focus ring in columns area, not album art column
    // Use same color as selection background for consistency
    [fb2k_ui::selectedBackgroundColor() setStroke];
    NSRect focusRect = NSMakeRect(_groupColumnWidth, rect.origin.y,
                                  rect.size.width - _groupColumnWidth, rect.size.height);
    focusRect = NSInsetRect(focusRect, 1, 1);
    NSBezierPath *path = [NSBezierPath bezierPathWithRect:focusRect];
    path.lineWidth = 2;
    [path stroke];
}

#pragma mark - Group Column (Album Art)

- (void)drawAlbumArtPlaceholderInRect:(NSRect)rect {
    // Pre-rendered once by AlbumArtCache. Building the font, the attributes
    // dictionary and laying out the glyph here ran a full Core Text pass per
    // artless group per frame.
    [[AlbumArtCache placeholderImage] drawInRect:rect
                                        fromRect:NSZeroRect
                                       operation:NSCompositingOperationSourceOver
                                        fraction:1.0
                                  respectFlipped:YES
                                           hints:nil];
}

#pragma mark - Selection Management (state math in PlaylistSelectionModel)

// The selection/anchor/focus math lives in Core/PlaylistSelectionModel so it
// can be unit-tested without an NSView/host. The view converts rows to
// playlist indices, delegates the state change, then handles notification,
// scrolling and redraw.

- (void)selectRowAtIndex:(NSInteger)index {
    [self selectRowAtIndex:index extendSelection:NO];
}

- (void)selectRowAtIndex:(NSInteger)index extendSelection:(BOOL)extend {
    NSInteger totalRows = [self rowCount];
    if (index < 0 || index >= totalRows) return;

    // Convert row to playlist index
    NSInteger playlistIndex = [self playlistIndexForRow:index];
    if (playlistIndex < 0) return;  // Don't select headers

    [_selection selectPlaylistIndex:playlistIndex extendFromAnchor:extend];
    [self notifySelectionChanged];
    [self setNeedsDisplay:YES];
}

- (void)selectAll {
    // Select all playlist items (not row indices)
    if (_layout.itemCount == 0) return;
    [_selection selectAll];
    [self notifySelectionChanged];
    [self setNeedsDisplay:YES];
}

- (void)deselectAll {
    [_selection deselectAll];
    [self notifySelectionChanged];
    [self setNeedsDisplay:YES];
}

- (void)tracksMayHaveChanged {
    __weak SimPlaylistView *weakSelf = self;
    [_selection keepPressIfTrackIsAt:^id(NSInteger playlistIndex) {
        return [weakSelf trackAtPlaylistIndex:playlistIndex];
    }];
}

- (void)dropPress {
    [_selection dropPress];
}

- (nullable id)trackAtPlaylistIndex:(NSInteger)playlistIndex {
    if (![_delegate respondsToSelector:@selector(playlistView:trackAtPlaylistIndex:)]) return nil;
    return [_delegate playlistView:self trackAtPlaylistIndex:playlistIndex];
}

- (void)toggleSelectionAtIndex:(NSInteger)index {
    NSInteger totalRows = [self rowCount];
    if (index < 0 || index >= totalRows) return;

    // Convert row to playlist index
    NSInteger playlistIndex = [self playlistIndexForRow:index];
    if (playlistIndex < 0) return;  // Don't select headers

    [_selection togglePlaylistIndex:playlistIndex];
    [self notifySelectionChanged];
    [self setNeedsDisplay:YES];
}

// focusIndex lives in the selection model; both accessors are implemented so
// no ivar is synthesized (any leftover direct _focusIndex reference is a
// compile error rather than a silent desync).
- (NSInteger)focusIndex {
    return _selection.focusIndex;
}

- (void)setFocusIndex:(NSInteger)index {
    // Focus index is a playlist index
    if (index < -1 || index >= _layout.itemCount) return;
    _selection.focusIndex = index;
    [self setNeedsDisplay:YES];
}

// sourcePlaylistRef changes exactly when the panel switches playlists, which its number
// doesn't: a tab moving changes that with no switch, and removing the active playlist can
// switch with no change. The shift-selection anchor belongs to the playlist it was set in:
// carried across a switch it makes the next shift-click extend from an index in the previous
// playlist (and a following Delete remove that whole range).
- (void)setSourcePlaylistRef:(NSString *)ref {
    if (_sourcePlaylistRef != ref && ![_sourcePlaylistRef isEqualToString:ref]) {
        _selection.anchorIndex = -1;
    }
    _sourcePlaylistRef = [ref copy];
}

// selectedIndices: the getter is synthesized and returns the ivar, which
// aliases the selection model's stable NSMutableIndexSet (assigned in
// commonInit). A property-setter write must not replace that shared instance,
// so it funnels the contents instead.
- (void)setSelectedIndices:(NSMutableIndexSet *)selectedIndices {
    [_selectedIndices removeAllIndexes];
    if (selectedIndices) {
        [_selectedIndices addIndexes:selectedIndices];
    }
}

- (void)moveFocusBy:(NSInteger)delta extendSelection:(BOOL)extend {
    NSInteger newRow = [_selection moveFocusBy:delta extendSelection:extend];
    if (newRow < 0) return;  // No move (empty list or no valid track found)

    [self scrollRowToVisible:newRow];
    [self notifySelectionChanged];
    [self setNeedsDisplay:YES];
}

- (void)scrollRowToVisible:(NSInteger)row {
    if (row < 0 || row >= [self rowCount]) return;

    NSRect rowRect = [self rectForRow:row];
    [self scrollRectToVisible:rowRect];
}

- (void)notifySelectionChanged {
    if ([_delegate respondsToSelector:@selector(playlistView:selectionDidChange:)]) {
        [_delegate playlistView:self selectionDidChange:[_selectedIndices copy]];
    }
}

- (void)setPlayingIndex:(NSInteger)index {
    _playingIndex = index;
    [self setNeedsDisplay:YES];
}

#pragma mark - Mouse Events

- (void)mouseDown:(NSEvent *)event {
    // Ctrl+click is the Mac's secondary click: same selection and menu as a
    // right-click, and it must not start a selection change or a drag here.
    if (event.modifierFlags & NSEventModifierFlagControl) {
        [self rightMouseDown:event];
        return;
    }

    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger row = [self rowAtPoint:location];

    // Store for potential drag
    _dragStartInWindow = event.locationInWindow;
    _isDragging = NO;
    [_selection dropPress];

    if (row < 0) {
        [self deselectAll];
        return;
    }

    // Any track row, a group column's included: what a double-click plays when this press is its second, by the
    // track and not the row.
    NSInteger playlistIndex = [self playlistIndexForRow:row];
    if (playlistIndex >= 0) [_selection pressPlaylistIndex:playlistIndex track:[self trackAtPlaylistIndex:playlistIndex]];

    BOOL hasCmd = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
    BOOL hasShift = (event.modifierFlags & NSEventModifierFlagShift) != 0;

    // Check if clicked on group header or group column (album art area)
    BOOL isGroupHeader = [self isRowGroupHeader:row];
    BOOL isInGroupColumn = (location.x < _groupColumnWidth && _groupColumnWidth > 0 && _layout.groupStarts.count > 0);

    if (isGroupHeader || isInGroupColumn) {
        // Select all items in the group (cmd toggles, shift extends from anchor). An estimated group
        // isn't one to select: this falls through to the normal click, which takes a track and ignores
        // any other row.
        NSInteger groupIndex = [self groupIndexForRow:row];
        if ([_layout isGroupDetected:groupIndex]) {
            NSRange range = [self playlistIndexRangeForGroup:groupIndex];
            if (range.location != NSNotFound && range.length > 0) {
                [_selection clickGroupRange:range commandKey:hasCmd shiftKey:hasShift];
                [self notifySelectionChanged];
                [self setNeedsDisplay:YES];
                return;
            }
        }
    }

    if (hasCmd) {
        // Cmd+click: toggle selection
        [self toggleSelectionAtIndex:row];
        if (playlistIndex >= 0) {
            _selection.focusIndex = playlistIndex;
        }
    } else if (hasShift && _selection.focusIndex >= 0) {
        // Shift+click: extend selection
        [self selectRowAtIndex:row extendSelection:YES];
    } else {
        // Regular click: check if item is already selected
        BOOL alreadySelected = (playlistIndex >= 0 && [_selectedIndices containsIndex:playlistIndex]);

        if (alreadySelected && _selectedIndices.count > 1) {
            // Clicked on already-selected item in multi-selection
            // Defer selection change until mouseUp (allows multi-item drag)
            [_selection holdClickOnPress];
        } else {
            // Not selected or single selection - select immediately
            [self selectRowAtIndex:row extendSelection:NO];
        }
    }
}

- (void)mouseDragged:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];

    // Check drag threshold (5 pixels)
    CGFloat dx = event.locationInWindow.x - _dragStartInWindow.x;
    CGFloat dy = event.locationInWindow.y - _dragStartInWindow.y;
    if (!_isDragging && (dx * dx + dy * dy) < 25) {
        return;
    }

    if (_isDragging) return;  // Already started drag
    _isDragging = YES;
    [_selection dropHeldClick];  // Cancel pending selection change since drag started

    // Only drag if there's a selection. Reset the flag on this and the later
    // early return: no session begins, so the session-ended callback that
    // normally clears it never fires and a stale YES would suppress the focus
    // ring and anchor capture for the rest of the session.
    if (_selectedIndices.count == 0) {
        _isDragging = NO;
        return;
    }

    SimPlaylistDragStart *start = [self buildDragStart:_selectedIndices];
    // Nothing to put on the pasteboard: no file goes and the internal data didn't archive (setData:
    // requires nonnull), so abort the drag. As before, it leaves no drag data behind.
    if (!start.firstItem) {
        _isDragging = NO;
        _currentDragData = nil;
        _currentDragSnapshot = nil;
        return;
    }

    // Create a simple drag image
    NSImage *dragImage = [NSImage imageWithSize:NSMakeSize(200, 30) flipped:YES drawingHandler:^BOOL(NSRect dstRect) {
        [[NSColor colorWithWhite:0.3 alpha:0.7] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:dstRect xRadius:5 yRadius:5] fill];

        NSString *dragText = [NSString stringWithFormat:@"%lu items", (unsigned long)self->_selectedIndices.count];
        NSDictionary *attrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:12],
            NSForegroundColorAttributeName: [NSColor whiteColor]
        };
        NSSize textSize = [dragText sizeWithAttributes:attrs];
        [dragText drawAtPoint:NSMakePoint((dstRect.size.width - textSize.width) / 2,
                                           (dstRect.size.height - textSize.height) / 2)
               withAttributes:attrs];
        return YES;
    }];

    NSRect dragFrame = NSMakeRect(location.x - 100, location.y - 15, 200, 30);
    NSArray<NSDraggingImageComponent *> *(^imageProvider)(void) = ^{
        NSDraggingImageComponent *component = [[NSDraggingImageComponent alloc]
                                               initWithKey:NSDraggingImageComponentIconKey];
        component.contents = dragImage;
        component.frame = NSMakeRect(0, 0, 200, 30);
        return @[component];
    };

    // Always use a SINGLE NSDraggingItem — multiple items cause macOS to stack them
    // with per-item Y offsets, shifting the drag image far from the cursor.
    NSDraggingItem *dragItem = [[NSDraggingItem alloc] initWithPasteboardWriter:start.firstItem];
    dragItem.draggingFrame = dragFrame;
    dragItem.imageComponentsProvider = imageProvider;
    [self installDragStart:start];

    NSDraggingSession *session = [self beginDraggingSessionWithItems:@[dragItem] event:event source:self];

    // For multi-file Finder drops, write all file URLs to the session pasteboard
    if (start.fileWriters.count > 1) {
        [session.draggingPasteboard writeObjects:start.fileWriters];
    }
}

- (SimPlaylistDragStart *)buildDragStart:(NSIndexSet *)indices {
    // Create dragging item with selected row indices, source playlist, AND file paths.
    // This is the archived payload that Playlist Organizer and Queue Manager read.
    NSMutableDictionary *dragData = [NSMutableDictionary dictionary];
    dragData[@"sourcePlaylist"] = @(_sourcePlaylistIndex);
    // The same playlist by identity, for a reader that holds it past the next tab change.
    if (_sourcePlaylistRef) dragData[@"sourceRef"] = _sourcePlaylistRef;

    NSMutableArray<NSNumber *> *rowNumbers = [NSMutableArray array];
    [indices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        [rowNumbers addObject:@(idx)];
    }];
    dragData[@"indices"] = rowNumbers;

    // Capture file paths for Finder and for readers of the archived payload, and what the host keeps for each file
    BOOL hasPathsMethod = [_delegate respondsToSelector:@selector(playlistView:filePathsForPlaylistIndices:hostStats:)];
    std::vector<simplaylist::HostFileStats> hostStats;

    if (hasPathsMethod) {
        NSArray<NSString *> *paths = [_delegate playlistView:self filePathsForPlaylistIndices:indices hostStats:&hostStats];
        if (_debugRendering) {
            FB2K_console_formatter() << "[SimPlaylist] DRAG START: sourcePlaylist=" << _sourcePlaylistIndex
                                     << ", indices=" << rowNumbers.count
                                     << ", paths=" << (paths ? paths.count : 0);
        }
        if (paths && paths.count > 0) {
            dragData[@"paths"] = paths;
        }
    }

    // What a drop in this process acts on. Must be taken now: by the drop, the
    // indices may name other tracks, or another playlist.
    id snapshot = [_delegate respondsToSelector:@selector(playlistView:dragSnapshotForPlaylistIndices:)]
        ? [_delegate playlistView:self dragSnapshotForPlaylistIndices:indices]
        : nil;

    // Build file URLs for Finder compatibility. This loop walks the entire selection on the main
    // thread, and a share that isn't answering doesn't let a stat come back, so nothing here touches
    // a volume that isn't local, or follows a symlink that may lead to one: Finder reports a file
    // that's gone. dragNativePath says why it's not g_get_native_path here, and docs/DEVLOG.md what
    // else was found to stat a file.
    NSMutableArray<id<NSPasteboardWriting>> *fileWriters = [NSMutableArray array];
    __block BOOL promisesFileURLs = NO;
    SimPlaylistDragReads *dragReads = [[SimPlaylistDragReads alloc] init];
    NSArray<NSString *> *dragPaths = dragData[@"paths"];
    if (dragPaths) {
        // Each path's stats, by its place: none for one the delegate gave no stats for.
        const std::vector<simplaylist::HostFileStats> *statsByPath = hostStats.size() == dragPaths.count ? &hostStats : nullptr;
        simplaylist::runGuarded("Drag path resolution", ^{
            const std::vector<simplaylist::MountedVolume> volumes = simplaylist::mountedVolumes();
            filesystem::ptr reuse;
            for (NSUInteger at = 0; at < dragPaths.count; at++) {
                NSString *path = dragPaths[at];
                pfc::string8 nativePath;
                if (!simplaylist::dragNativePath(path.UTF8String, nativePath, reuse)) continue;
                const simplaylist::DragOffer offer = simplaylist::dragOfferForTrack(path.UTF8String, nativePath.c_str(), volumes);
                // Missing entries cost no NSString or NSURL.
                if (offer == simplaylist::DragOffer::leaveOut) continue;
                NSString *posix = [NSString stringWithUTF8String:nativePath.c_str()];
                if (!posix) continue;
                // Without isDirectory:, NSURL stats the path to find out.
                NSURL *url = [NSURL fileURLWithPath:posix isDirectory:NO];
                if (!url) continue;
                if (offer == simplaylist::DragOffer::url) {
                    [fileWriters addObject:url];
                } else {
                    const simplaylist::HostFileStats stats = statsByPath ? (*statsByPath)[at] : simplaylist::HostFileStats();
                    [fileWriters addObject:simplaylist::dragPromise(path, url, stats, dragReads)];
                    promisesFileURLs = YES;
                }
            }
        });
    }

    // Archive internal data for pasteboard (plist types only, so secure
    // coding is safe; the unarchive side is already class-restricted)
    NSError *archiveError = nil;
    NSData *internalData = [NSKeyedArchiver archivedDataWithRootObject:dragData
                                                 requiringSecureCoding:YES
                                                                 error:&archiveError];
    if (!internalData) {
        FB2K_console_formatter() << "[SimPlaylist] Drag data archive failed: "
                                 << (archiveError.localizedDescription.UTF8String ?: "unknown");
    }

    // The single NSDraggingItem's writer. Internal drag data is carried via _currentDragData (retrieved via
    // draggingSource), so the pasteboard writer only needs to handle Finder compatibility.
    id<NSPasteboardWriting> firstItem = nil;

    if (fileWriters.count > 0) {
        // Use SimPlaylistDragItem with first URL for Finder single-file drop
        SimPlaylistDragItem *writer = [[SimPlaylistDragItem alloc] init];
        NSObject<NSPasteboardWriting> *first = (NSObject<NSPasteboardWriting> *)fileWriters.firstObject;
        if ([first isKindOfClass:[SimPlaylistDragItem class]]) {
            writer.fileURL = ((SimPlaylistDragItem *)first).fileURL;
            writer.promisesFileURL = YES;
            writer.sameTrack = (SimPlaylistDragItem *)first;
            writer.reads = dragReads;
        } else {
            writer.fileURL = (NSURL *)first;
        }
        writer.internalData = internalData;
        firstItem = writer;
    } else if (internalData) {
        // No file URLs (cloud/non-local tracks): internal type only. If the archive failed
        // there is nothing to put on the pasteboard, and no first item.
        NSPasteboardItem *pbItem = [[NSPasteboardItem alloc] init];
        [pbItem setData:internalData forType:SimPlaylistPasteboardType];
        firstItem = pbItem;
    }

    return [[SimPlaylistDragStart alloc] initWithFirstItem:firstItem
                                               fileWriters:fileWriters
                                                  dragData:dragData
                                                  snapshot:snapshot
                                                     reads:dragReads
                                                  promised:promisesFileURLs];
}

- (void)installDragStart:(SimPlaylistDragStart *)start {
    // Store internal drag data on the view — retrieved via draggingSource in performDragOperation
    // This avoids putting custom pasteboard types alongside file URLs, which breaks Finder drops
    _currentDragData = start.dragData;
    _currentDragSnapshot = start.snapshot;
    _dragPromiseReads = start.promised ? start.reads : nil;
}

- (void)mouseUp:(NSEvent *)event {
    // If we had a pending click (multi-selection drag start) and no drag occurred,
    // now select just the clicked track
    if ([_selection commitHeldClick]) {
        [self notifySelectionChanged];
        [self setNeedsDisplay:YES];
    }

    // Handle double-click: on the track the second press was on, at its row now, not the row under the mouse,
    // which a correction with the mouse down renumbers. Nothing if that press wasn't on a track, or it's gone.
    if (event.clickCount == 2) {
        const NSInteger pressed = _selection.pressedPlaylistIndex;
        const NSInteger row = pressed >= 0 ? [self rowForPlaylistIndex:pressed] : -1;
        if (row >= 0 && [_delegate respondsToSelector:@selector(playlistView:didDoubleClickRow:)]) {
            [_delegate playlistView:self didDoubleClickRow:row];
        }
    }
    [_selection dropPress];
}

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger row = [self rowAtPoint:location];

    // If clicked row not selected, select it
    // Note: _selectedIndices contains playlist indices, not row indices
    if (row >= 0) {
        NSInteger playlistIndex = [self playlistIndexForRow:row];
        if (playlistIndex >= 0 && ![_selectedIndices containsIndex:playlistIndex]) {
            [self selectRowAtIndex:row];
        }
    }

    if ([_delegate respondsToSelector:@selector(playlistView:requestContextMenuForRows:atPoint:)]) {
        [_delegate playlistView:self requestContextMenuForRows:[_selectedIndices copy] atPoint:location];
    }
}

- (void)scrollWheel:(NSEvent *)event {
    // Ctrl+scroll resizes the group column (album art). A gesture the scroll view saw begin stays the scroll view's to
    // its end, Ctrl pressed partway or not, so it sees the gesture's end and its momentum's and ends its live scroll,
    // which the controller's knob test reads (S23). A Ctrl gesture and a wheel go as before (WheelRoute.h).
    const BOOL hasCtrl = (event.modifierFlags & NSEventModifierFlagControl) != 0;
    const bool resizes = _wheelRoute.resizes(wheelPhaseOf(event.phase), event.momentumPhase != NSEventPhaseNone,
                                             hasCtrl && _groupColumnWidth > 0);

    if (resizes) {
        // Resize group column. Clamp matches the header-bar group-column
        // resize; sensitivity is tuned per input device.
        static const CGFloat kGroupColumnMinWidth = 40;
        static const CGFloat kGroupColumnMaxWidth = 300;
        static const CGFloat kTrackpadResizeSensitivity = 0.5;   // reduce for precise deltas
        static const CGFloat kMouseWheelResizeSensitivity = 10;  // amplify line-based deltas

        CGFloat delta = event.scrollingDeltaY;
        delta *= event.hasPreciseScrollingDeltas ? kTrackpadResizeSensitivity
                                                 : kMouseWheelResizeSensitivity;

        CGFloat newWidth = _groupColumnWidth + delta;
        newWidth = MAX(kGroupColumnMinWidth, MIN(kGroupColumnMaxWidth, newWidth));

        if (newWidth != _groupColumnWidth) {
            // Only asks: the width comes back through the columns controller, with the
            // header bar's and the fit.
            if ([_delegate respondsToSelector:@selector(playlistView:didChangeGroupColumnWidth:)]) {
                [_delegate playlistView:self didChangeGroupColumnWidth:newWidth];
            }

            // Update layout
            [self invalidateIntrinsicContentSize];
            [self setNeedsDisplay:YES];
        }
    } else {
        // Normal scroll - pass to super (scroll view handles it)
        [super scrollWheel:event];
    }
}

#pragma mark - Keyboard Events

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    // Key equivalents walk the whole view tree, focused or not. Without this
    // gate Cmd+Z in another panel's text field would undo the playlist instead.
    if (self.window.firstResponder != self) return [super performKeyEquivalent:event];

    NSUInteger modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSString *chars = event.charactersIgnoringModifiers;
    if (chars.length == 0) return [super performKeyEquivalent:event];
    unichar key = [chars characterAtIndex:0];

    BOOL cmd = (modifiers & NSEventModifierFlagCommand) != 0;
    BOOL shift = (modifiers & NSEventModifierFlagShift) != 0;
    BOOL onlyCmd = (modifiers == NSEventModifierFlagCommand);
    BOOL cmdShift = (modifiers == (NSEventModifierFlagCommand | NSEventModifierFlagShift));

    if (cmd && (key == 'z' || key == 'Z')) {
        // Cmd+Z: undo, Cmd+Shift+Z: redo
        if (!cmdShift && !onlyCmd) {
            return [super performKeyEquivalent:event];
        }
        simplaylist::runGuarded("Undo/redo", ^{
            auto pm = playlist_manager::get();
            if (cmdShift) {
                pm->activeplaylist_redo_restore();
            } else {
                pm->activeplaylist_undo_restore();
            }
        });
        return YES;
    }

    if (onlyCmd && (key == 'f' || key == 'F')) {
        // Cmd+F: find and invoke the Search menu item in foobar2000's Edit menu
        NSMenu *mainMenu = [NSApp mainMenu];
        for (NSMenuItem *topItem in mainMenu.itemArray) {
            NSMenu *submenu = topItem.submenu;
            if (!submenu) continue;
            for (NSMenuItem *item in submenu.itemArray) {
                if ([item.title localizedCaseInsensitiveContainsString:@"search"] && item.action) {
                    // NO if nothing took the action, and then the menu bar gets its turn.
                    return [NSApp sendAction:item.action to:item.target from:item];
                }
            }
        }
        return NO;
    }
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    NSString *chars = event.charactersIgnoringModifiers;
    NSUInteger modifiers = event.modifierFlags;
    BOOL hasCmd = (modifiers & NSEventModifierFlagCommand) != 0;
    BOOL hasShift = (modifiers & NSEventModifierFlagShift) != 0;

    if (chars.length == 0) {
        [super keyDown:event];
        return;
    }

    unichar key = [chars characterAtIndex:0];

    switch (key) {
        case NSUpArrowFunctionKey:
            [self moveFocusBy:-1 extendSelection:hasShift];
            break;

        case NSDownArrowFunctionKey:
            [self moveFocusBy:1 extendSelection:hasShift];
            break;

        case NSPageUpFunctionKey:
            [self moveFocusBy:-[self visibleRowCount] extendSelection:hasShift];
            break;

        case NSPageDownFunctionKey:
            [self moveFocusBy:[self visibleRowCount] extendSelection:hasShift];
            break;

        // moveFocusBy: takes a delta in DISPLAY ROWS, not playlist indices. A
        // whole-list delta clamps to the first/last row and then skips back to
        // the nearest track, which is what Home/End mean. Deriving the delta
        // from focusIndex instead undershoots in grouped playlists, where a
        // track's row is always past its index by the headers above it.
        case NSHomeFunctionKey:
            [self moveFocusBy:-[self rowCount] extendSelection:hasShift];
            break;

        case NSEndFunctionKey:
            [self moveFocusBy:[self rowCount] extendSelection:hasShift];
            break;

        case ' ':  // Space - toggle play/pause (consistent with foobar2000 convention)
        {
            if (event.isARepeat) break;  // Holding the key must not flip it back and forth
            simplaylist::runGuarded("Play/pause", ^{
                auto pc = playback_control::get();
                if (pc->is_playing() || pc->is_paused()) {
                    pc->toggle_pause();
                } else {
                    pc->play_or_unpause();
                }
            });
            break;
        }

        case '\r':  // Return - execute default action on focused track
        case NSEnterCharacter:  // Keypad Enter
            if (event.isARepeat) break;  // Holding the key must not restart the track
            if (_selection.focusIndex >= 0 &&
                [_delegate respondsToSelector:@selector(playlistView:didDoubleClickRow:)]) {
                NSInteger row = [self rowForPlaylistIndex:_selection.focusIndex];
                if (row >= 0) {
                    [_delegate playlistView:self didDoubleClickRow:row];
                }
            }
            break;

        case NSDeleteCharacter:
        case NSBackspaceCharacter:
        case NSDeleteFunctionKey:  // Forward delete
            if ([_delegate respondsToSelector:@selector(playlistViewDidRequestRemoveSelection:)]) {
                [_delegate playlistViewDidRequestRemoveSelection:self];
            }
            break;

        default:
            if (hasCmd && (key == 'a' || key == 'A')) {
                [self selectAll];
            } else if (!hasCmd && (key == 'q' || key == 'Q')) {
                // Q: queue all selected tracks, once per press. A repeat stops
                // here instead of going up the responder chain.
                if (!event.isARepeat && _selectedIndices.count > 0 &&
                    [_delegate respondsToSelector:@selector(playlistView:didRequestQueueTracks:)]) {
                    [_delegate playlistView:self didRequestQueueTracks:[_selectedIndices copy]];
                }
            } else {
                [super keyDown:event];
            }
            break;
    }
}

- (NSInteger)visibleRowCount {
    NSRect visible = [self visibleRect];
    return (NSInteger)(visible.size.height / _layout.rowHeight);
}

#pragma mark - NSDraggingSource

- (NSDragOperation)draggingSession:(NSDraggingSession *)session
    sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    if (context == NSDraggingContextWithinApplication) {
        // Support both move and copy - destination decides based on modifier keys
        return NSDragOperationMove | NSDragOperationCopy;
    }
    // Move|Copy only - NSDragOperationEvery would also permit Delete/Link on
    // the user's actual music files at arbitrary destinations
    return _dragToFinderMove ? (NSDragOperationMove | NSDragOperationCopy) : NSDragOperationCopy;
}

- (void)draggingSession:(NSDraggingSession *)session
           endedAtPoint:(NSPoint)screenPoint
              operation:(NSDragOperation)operation {
    _isDragging = NO;
    _dropTargetRow = -1;
    _currentDragData = nil;
    _currentDragSnapshot = nil;
    // A drag takes the mouse-up, so the press it began with goes here, with the track it holds.
    [_selection dropPress];
    if (_dragPromiseReads) {
        SimPlaylistDragReads *reads = _dragPromiseReads;
        _dragPromiseReads = nil;
        retractDragPromises(session, screenPoint, operation, reads);
    }
    // Suppress focus ring briefly to avoid flash on wrong item during rebuild
    _suppressFocusRing = YES;
    [self setNeedsDisplay:YES];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_suppressFocusRing = NO;
        [strongSelf setNeedsDisplay:YES];
    });
}

#pragma mark - NSDraggingDestination

// Remote-URL schemes accepted for plain-text drops. Single source for
// draggingEntered/draggingUpdated/performDragOperation.
static BOOL isSupportedURLString(NSString *str) {
    return [str hasPrefix:@"http://"] || [str hasPrefix:@"https://"] ||
           [str hasPrefix:@"tidal://"] ||
           [str hasPrefix:@"soundcloud://"] || [str hasPrefix:@"mixcloud://"];
}

// Whether Option is down now: a drop of this process's drag copies with it and moves without. The probe build's
// list-operations trial holds it for the drops it drives (-probeSetOptionHeld:).
- (BOOL)optionKeyHeld {
#if SIMPLAYLIST_PROBE
    if (_probeOptionHeld >= 0) return _probeOptionHeld == 1;
#endif
    return ([NSEvent modifierFlags] & NSEventModifierFlagOption) != 0;
}

// Shared operation resolution for draggingEntered/draggingUpdated.
- (NSDragOperation)dragOperationForInfo:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    id source = [sender draggingSource];
    BOOL isSimPlaylistSource = [source isKindOfClass:[SimPlaylistView class]];

    if (isSimPlaylistSource && ((SimPlaylistView *)source).currentDragSnapshot) {
        // Option key = copy, otherwise move
        BOOL optionKeyHeld = [self optionKeyHeld];
        return optionKeyHeld ? NSDragOperationCopy : NSDragOperationMove;
    } else if (isSimPlaylistSource || [pb.types containsObject:SimPlaylistPasteboardType]) {
        // No snapshot: such a drop can only copy
        return NSDragOperationCopy;
    } else if ([pb.types containsObject:Fb2kLocationsPasteboardType] ||
               [pb.types containsObject:Fb2kLocationPasteboardType] ||
               [pb.types containsObject:NSPasteboardTypeFileURL]) {
        return NSDragOperationCopy;
    } else if ([pb.types containsObject:NSPasteboardTypeURL]) {
        // Web URLs (e.g., from Cloud Browser)
        return NSDragOperationCopy;
    } else if ([pb.types containsObject:NSPasteboardTypeString]) {
        // Plain text - check if it looks like a URL
        NSString *str = [pb stringForType:NSPasteboardTypeString];
        if (isSupportedURLString(str)) {
            return NSDragOperationCopy;
        }
    }
    return NSDragOperationNone;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return [self dragOperationForInfo:sender];
}

// Redraws only the indicator strips affected by a drop-target change.
- (void)updateDropTargetRow:(NSInteger)row {
    if (row == _dropTargetRow) return;
    [self invalidateDropIndicatorAtRow:_dropTargetRow];
    _dropTargetRow = row;
    [self invalidateDropIndicatorAtRow:row];
}

- (void)invalidateDropIndicatorAtRow:(NSInteger)row {
    if (row < 0) return;
    CGFloat y = (row >= [self rowCount]) ? [self totalContentHeightCached]
                                         : [self yOffsetForRow:row];
    [self setNeedsDisplayInRect:NSMakeRect(0, y - 2, self.bounds.size.width, 5)];
}

// Where the mouse is over the rows as they are now.
- (NSInteger)dropRowForInfo:(id<NSDraggingInfo>)sender {
    NSPoint location = [self convertPoint:[sender draggingLocation] fromView:nil];

    // Only positions near the cursor can win the distance test; 32 rows each
    // way covers any run of header/padding rows between albums while keeping
    // the scan O(1) per mouse-move instead of O(totalRows).
    return [_layout dropPositionNearY:location.y radius:32];
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    [self updateDropTargetRow:[self dropRowForInfo:sender]];

    // An empty list takes any drag, as a copy.
    return ([self rowCount] == 0) ? NSDragOperationCopy : [self dragOperationForInfo:sender];
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    _dropTargetRow = -1;
    [self setNeedsDisplay:YES];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    return YES;
}

// The unarchiver's class allowlist restricts which classes may appear, not
// where: a crafted pasteboard can still deliver an NSArray root, NSString
// indices or NSNumber paths, and typed sends on them would throw an uncaught
// unrecognized-selector exception. Accept only the exact shape
// {sourcePlaylist: NSNumber >= 0, sourceRef: NSString, indices: [NSNumber >= 0],
// paths: [NSString]}, sourceRef and paths being optional.
// Array sizes are capped to bound the drop handler's work on a hostile payload.
// The drop handler uses only the paths: without a snapshot, sourcePlaylist,
// sourceRef and indices name another process's playlists, not ours.
static NSDictionary *validatedDragData(id unarchived) {
    static const NSUInteger kMaxDragEntries = 1000000;
    if (![unarchived isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = unarchived;
    id sourcePlaylist = dict[@"sourcePlaylist"];
    id indices = dict[@"indices"];
    id paths = dict[@"paths"];
    if (sourcePlaylist && (![sourcePlaylist isKindOfClass:[NSNumber class]] ||
                           [sourcePlaylist integerValue] < 0)) return nil;
    id sourceRef = dict[@"sourceRef"];
    if (sourceRef && ![sourceRef isKindOfClass:[NSString class]]) return nil;
    if (indices) {
        if (!sourcePlaylist) return nil;  // indices are meaningless without a source
        if (![indices isKindOfClass:[NSArray class]]) return nil;
        if ([(NSArray *)indices count] > kMaxDragEntries) return nil;
        for (id v in (NSArray *)indices) {
            if (![v isKindOfClass:[NSNumber class]]) return nil;
            NSInteger idx = [v integerValue];
            if (idx < 0 || idx >= NSNotFound) return nil;
        }
    }
    if (paths) {
        if (![paths isKindOfClass:[NSArray class]]) return nil;
        if ([(NSArray *)paths count] > kMaxDragEntries) return nil;
        for (id v in (NSArray *)paths) {
            if (![v isKindOfClass:[NSString class]]) return nil;
        }
    }
    return dict;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    // A correction during the drag renumbers every row, and this can come before the next
    // -draggingUpdated: has looked.
    _dropTargetRow = [self dropRowForInfo:sender];

    NSPasteboard *pb = [sender draggingPasteboard];

    // Drag data is stored on the source view to avoid pasteboard type conflicts with Finder
    SimPlaylistView *sourceView = nil;
    if ([[sender draggingSource] isKindOfClass:[SimPlaylistView class]]) {
        sourceView = (SimPlaylistView *)[sender draggingSource];
    }

    // A drag from a view in this process (reorder, copy or move): the delegate
    // works out which from the snapshot, whichever playlist is showing by now.
    id snapshot = sourceView.currentDragSnapshot;
    if (snapshot) {
        // Option key = copy, otherwise move (same check as draggingUpdated)
        BOOL optionKeyHeld = [self optionKeyHeld];
        NSDragOperation operation = optionKeyHeld ? NSDragOperationCopy : NSDragOperationMove;
        if ([_delegate respondsToSelector:@selector(playlistView:didReceiveLocalDrag:atRow:operation:)]) {
            [_delegate playlistView:self didReceiveLocalDrag:snapshot atRow:_dropTargetRow operation:operation];
        }
        _dropTargetRow = -1;
        [self setNeedsDisplay:YES];
        return YES;
    }

    // No snapshot: another process's payload, or one whose capture failed. Copy only.
    NSDictionary *dragData = sourceView.currentDragData;
    if (!dragData && [pb.types containsObject:SimPlaylistPasteboardType]) {
        NSData *data = [pb dataForType:SimPlaylistPasteboardType];
        if (data) {
            NSError *unarchiveError = nil;
            id unarchived = [NSKeyedUnarchiver unarchivedObjectOfClasses:
                             [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class], [NSString class], nil]
                                                                fromData:data
                                                                   error:&unarchiveError];
            if (!unarchived) {
                FB2K_console_formatter() << "[SimPlaylist] Drag data unarchive failed: "
                                         << (unarchiveError.localizedDescription.UTF8String ?: "unknown");
            }
            dragData = validatedDragData(unarchived);
            if (unarchived && !dragData) {
                FB2K_console_formatter() << "[SimPlaylist] Ignoring drag data with unexpected shape";
            }
        }
    }

    if (dragData) {
        NSArray<NSString *> *paths = dragData[@"paths"];
        if (_debugRendering) {
            FB2K_console_formatter() << "[SimPlaylist] DROP without snapshot: paths=" << (paths ? paths.count : 0);
        }
        if (paths.count > 0 && [_delegate respondsToSelector:@selector(playlistView:didReceiveDroppedPaths:atRow:)]) {
            [_delegate playlistView:self didReceiveDroppedPaths:paths atRow:_dropTargetRow];
        }
        _dropTargetRow = -1;
        [self setNeedsDisplay:YES];
        return YES;
    }

    // Tidal browser drop
    if ([pb.types containsObject:TidalBrowserPasteboardType]) {
        BOOL handled = NO;
        NSData *data = [pb dataForType:TidalBrowserPasteboardType];
        if (data) {
            id unarchived = [NSKeyedUnarchiver unarchivedObjectOfClasses:
                             [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], nil]
                                                                fromData:data
                                                                   error:nil];
            NSArray<NSString *> *urlStrings = simplaylist::validatedTidalDragURLs(unarchived);
            if (urlStrings.count > 0) {
                FB2K_console_formatter() << "[SimPlaylist] Tidal browser drop: " << urlStrings.count << " tracks";

                NSMutableArray<NSURL *> *urls = [NSMutableArray array];
                for (NSString *urlStr in urlStrings) {
                    NSURL *url = [NSURL URLWithString:urlStr];
                    if (url) {
                        [urls addObject:url];
                    }
                }

                // The browser already ordered these (albums in list order,
                // a playlist in playlist order); a Finder-style sort by
                // album artist and album would undo it.
                if (urls.count > 0 && [_delegate respondsToSelector:@selector(playlistView:didReceiveOrderedURLs:atRow:)]) {
                    [_delegate playlistView:self didReceiveOrderedURLs:urls atRow:_dropTargetRow];
                    handled = YES;
                } else if (urls.count > 0 && [_delegate respondsToSelector:@selector(playlistView:didReceiveDroppedURLs:atRow:)]) {
                    [_delegate playlistView:self didReceiveDroppedURLs:urls atRow:_dropTargetRow];
                    handled = YES;
                }
            }
        }
        if (handled) {
            _dropTargetRow = -1;
            [self setNeedsDisplay:YES];
            return YES;
        }
        // Fall through to other handlers if Tidal data couldn't be read
    }

    // Preferred over the file URL: paths are already in fb2k form.
    if ([pb.types containsObject:Fb2kLocationsPasteboardType] ||
        [pb.types containsObject:Fb2kLocationPasteboardType]) {
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        NSMutableArray<NSNumber *> *subsongs = [NSMutableArray array];
        if (readFb2kLocations(pb, paths, subsongs)) {
            FB2K_console_formatter() << "[SimPlaylist] fb2k locations drop: " << paths.count << " tracks";
            if ([_delegate respondsToSelector:@selector(playlistView:didReceiveDroppedLocations:subsongs:atRow:)]) {
                [_delegate playlistView:self didReceiveDroppedLocations:paths subsongs:subsongs atRow:_dropTargetRow];
            }
            _dropTargetRow = -1;
            [self setNeedsDisplay:YES];
            return YES;
        }
        FB2K_console_formatter() << "[SimPlaylist] Ignoring fb2k locations drop with unexpected shape";
    }

    // File drop from Finder or media library
    if ([pb.types containsObject:NSPasteboardTypeFileURL]) {
        NSArray *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                          options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
        if (urls.count > 0) {
            if ([_delegate respondsToSelector:@selector(playlistView:didReceiveDroppedURLs:atRow:)]) {
                [_delegate playlistView:self didReceiveDroppedURLs:urls atRow:_dropTargetRow];
            }
        }
        _dropTargetRow = -1;
        [self setNeedsDisplay:YES];
        return YES;
    }

    // Web URL drop (e.g., from Cloud Browser)
    if ([pb.types containsObject:NSPasteboardTypeURL]) {
        NSArray *urls = [pb readObjectsForClasses:@[[NSURL class]] options:nil];
        if (urls.count > 0) {
            // Log scheme only — full URLs may carry signed query parameters
            FB2K_console_formatter() << "[SimPlaylist] received URL drop, scheme: "
                                     << ([[urls[0] scheme] UTF8String] ?: "unknown");
            if ([_delegate respondsToSelector:@selector(playlistView:didReceiveDroppedURLs:atRow:)]) {
                [_delegate playlistView:self didReceiveDroppedURLs:urls atRow:_dropTargetRow];
            }
        }
        _dropTargetRow = -1;
        [self setNeedsDisplay:YES];
        return YES;
    }

    // Plain text URL drop
    if ([pb.types containsObject:NSPasteboardTypeString]) {
        NSString *str = [pb stringForType:NSPasteboardTypeString];
        if (isSupportedURLString(str)) {
            // Handle multi-line URL strings (e.g., multiple tidal:// tracks)
            NSArray<NSString *> *lines = [str componentsSeparatedByString:@"\n"];
            NSMutableArray<NSURL *> *urls = [NSMutableArray array];
            for (NSString *line in lines) {
                NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (trimmed.length > 0) {
                    NSURL *url = [NSURL URLWithString:trimmed];
                    if (url) {
                        // Log scheme only — full URLs may carry signed query parameters
                        if (urls.count == 0) {
                            FB2K_console_formatter() << "[SimPlaylist] received string URL drop, scheme: "
                                                     << (url.scheme.UTF8String ?: "unknown");
                        }
                        [urls addObject:url];
                    }
                }
            }

            if (urls.count > 0 && [_delegate respondsToSelector:@selector(playlistView:didReceiveDroppedURLs:atRow:)]) {
                [_delegate playlistView:self didReceiveDroppedURLs:urls atRow:_dropTargetRow];
            }
        }
        _dropTargetRow = -1;
        [self setNeedsDisplay:YES];
        return YES;
    }

    _dropTargetRow = -1;
    [self setNeedsDisplay:YES];
    return NO;
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)sender {
    _dropTargetRow = -1;
    [self setNeedsDisplay:YES];
}

@end

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistView (OpenPathProbe)

- (void)probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast {
    NSInteger firstRow = [self rowAtPoint:NSMakePoint(0, NSMinY(rect))];
    NSInteger lastRow = [self rowAtPoint:NSMakePoint(0, NSMaxY(rect))];
    NSInteger totalRows = [self rowCount];
    if (firstRow < 0) firstRow = 0;
    if (lastRow < 0 || lastRow >= totalRows) lastRow = totalRows - 1;
    *outFirst = firstRow;
    *outLast = lastRow;
}

- (NSInteger)probeGroupCount {
    return (NSInteger)[_layout detectedPartOfGroupRange:NSMakeRange(0, self.groupStarts.count)].length;
}

- (BOOL)probeEstimatedGroupInView {
    if (_layout.groupStarts.count == 0 || [self rowCount] == 0) return NO;
    const NSRect visible = [self visibleRect];
    if (NSIsEmptyRect(visible)) return NO;
    const NSRange groups = [self groupRangeFromY:NSMinY(visible) toY:NSMaxY(visible)];
    return groups.length > 0 && !NSEqualRanges(groups, [_layout detectedPartOfGroupRange:groups]);
}

- (NSInteger)probeSubgroupCount {
    return (NSInteger)self.subgroupStarts.count;
}

- (NSInteger)probeFirstSubgroupPlaylistIndex {
    return self.subgroupStarts.count > 0 ? self.subgroupStarts.firstObject.integerValue : -1;
}

- (NSUInteger)probeSelectedCount {
    return self.selectedIndices.count;
}

- (NSInteger)probePlayingIndex {
    return self.playingIndex;
}

- (void)probeSetPlayingIndex:(NSInteger)index {
    self.playingIndex = index;
}

- (void)probeSetArtScale:(CGFloat)scale {
    self.probeArtScale = scale;
}

- (uint64_t)probeLayoutGeneration {
    return self.layoutGeneration;
}

- (BOOL)probeIsRowPadding:(NSInteger)row {
    return [self isRowPaddingRow:row];
}

- (RowDecoration *)probeRowDecorationAt:(NSInteger)playlistIndex {
    if (![_delegate respondsToSelector:@selector(playlistView:rowDecorationForPlaylistIndex:)]) return nil;
    return [_delegate playlistView:self rowDecorationForPlaylistIndex:playlistIndex];
}

- (GroupDecoration *)probeGroupDecorationAt:(NSInteger)groupIndex {
    if (![_delegate respondsToSelector:@selector(playlistView:groupDecorationForGroupIndex:)]) return nil;
    return [_delegate playlistView:self groupDecorationForGroupIndex:groupIndex];
}

- (void)probeSetOptionHeld:(BOOL)held {
    _probeOptionHeld = held ? 1 : 0;
}

- (SimPlaylistDragStart *)probeBeginDrag:(NSIndexSet *)indices {
    // -mouseDragged:'s order past its threshold: dragging, the held click dropped, and no drag with nothing selected.
    _isDragging = YES;
    [_selection dropHeldClick];
    if (indices.count == 0) {
        _isDragging = NO;
        return nil;
    }
    SimPlaylistDragStart *start = [self buildDragStart:indices];
    if (!start.firstItem) {
        _isDragging = NO;
        _currentDragData = nil;
        _currentDragSnapshot = nil;
        return nil;
    }
    [self installDragStart:start];
    return start;
}

- (void)probeEndDrag {
    // -draggingSession:endedAtPoint:operation:'s state, in its order.
    _isDragging = NO;
    _dropTargetRow = -1;
    _currentDragData = nil;
    _currentDragSnapshot = nil;
    [_selection dropPress];
    _dragPromiseReads = nil;
    _probeOptionHeld = -1;
    [self setNeedsDisplay:YES];
}

- (void)probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit {
    if (_groupColumnWidth <= 0 || _layout.groupStarts.count == 0 || [self rowCount] == 0) return;
    const NSRect visible = [self visibleRect];
    if (NSIsEmptyRect(visible)) return;
    const NSRange groups = [_layout detectedPartOfGroupRange:[self groupRangeFromY:NSMinY(visible) toY:NSMaxY(visible)]];
    for (NSUInteger g = groups.location; g < NSMaxRange(groups) && g < _layout.groupStarts.count; g++) {
        visit((NSInteger)g, [self artPlaceForGroup:(NSInteger)g].rect);
    }
}

@end
#endif  // SIMPLAYLIST_PROBE
