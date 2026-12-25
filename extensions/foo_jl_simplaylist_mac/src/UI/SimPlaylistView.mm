//
//  SimPlaylistView.mm
//  foo_simplaylist_mac
//
//  Main playlist view with virtual scrolling
//

#import "SimPlaylistView.h"
#import "SimPlaylistView+Styles.h"
#import "SimPlaylistView+Links.h"
#import "SimPlaylistView+Edit.h"
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistViewDrawing.h"
#import <QuartzCore/QuartzCore.h>
#import "SimPlaylistDragItem.h"
#import "AlbumArtPlaceholder.h"
#import "IconGlyphs.h"
#import "../Core/ArtWashImage.h"
#import "../Core/ColumnDefinition.h"
#include "simplaylist/GroupLayout.h"
#include "simplaylist/HeadingText.h"
#include "simplaylist/ListGeometry.h"
#include "simplaylist/ListPaintRules.h"
#import "../Core/GroupLists.h"
#import "../Core/PlaylistLayoutModel.h"
#import "../Core/PlaylistSelectionModel.h"
#import "../Core/DecorationStore.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/SimPlaylistSettings.h"
#import "../Core/SimPlaylistNotifications.h"
#include "simplaylist/SourceWalk.h"
#include "simplaylist/WheelRoute.h"
#include "../Core/CoreNames.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"
#include "../../../../shared/jl_pasteboard.h"

#include <cmath>
#include <vector>

using simplaylist::drawing::colorFromRGBA;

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
@property (nonatomic, assign) BOOL debugRendering;   // Show diagnostic text on rendering anomalies
@property (nonatomic, assign) long linkClick;  // A click on a link: 0 opens it, 1 edits the tag (link_click)
@property (nonatomic, assign) BOOL dragToFinderMove;  // A drag to Finder moves files by default, instead of copying
@property (nonatomic, strong) NSDictionary *currentDragData;  // Internal drag data, passed via draggingSource
@property (nonatomic, strong) id currentDragSnapshot;  // Delegate's capture at drag start, read via draggingSource. Never archived.
@property (nonatomic, copy) NSString *currentDragToken;  // The playlistToken the drag began in, for a destination to compare
// The delegate's -playlistViewTakesMovesAsCopies: for the drag over the view: -1 until asked, then 0 or 1.
@property (nonatomic, assign) NSInteger movesAsCopies;
@property (nonatomic, strong) SimPlaylistDragReads *dragPromiseReads;  // This session's pasteboard has URLs a stat hasn't seen, if set
// Formatted column values, filled lazily during draw. An NSCache, so it drops rows past its count limit or under memory
// pressure, and the data source may be asked again for a row at any time; -clearFormattedValuesCache drops every row.
@property (nonatomic, strong) NSCache<NSNumber *, NSArray<NSString *> *> *formattedValuesCache;
// Pure geometry/index model — owns the row-mapping arithmetic. The view mirrors
// its geometry ivars into this model (see the custom setters below) and forwards
// all mapping queries to it. Extracted for unit-testing without an NSView/host.
@property (nonatomic, strong) PlaylistLayoutModel *layout;
// Pure selection state machine — owns selectedIndices/focus/anchor and the
// multi-select math. The view's _selectedIndices ivar aliases its set, to read.
@property (nonatomic, strong) PlaylistSelectionModel *selection;
@property (nonatomic, assign) uint64_t layoutGeneration;  // Moves on with every -reloadData
#if SIMPLAYLIST_PROBE
@property (nonatomic, assign) CGFloat probeArtScale;  // 0: the window's
@property (nonatomic, assign) NSInteger probeOptionHeld;  // -1: the keyboard's. 0 up, 1 down
@property (nonatomic, assign) NSUInteger probeStatusWheelCount;  // wheel events handed to the scroll view
#endif
// What a drag of these playlist indices puts on the pasteboard and keeps, with no session and no event: what the delegate
// says it carries (playlistView:dragSourceForIndices:), and its one item's writer. nil if the delegate gives none. Sets
// nothing on the view.
- (nullable SimPlaylistDragStart *)buildDragStart:(NSIndexSet *)indices;
// The drag state a drop and the session's end read: the payload, the capture, and the reads if anything is promised.
- (void)installDragStart:(SimPlaylistDragStart *)start;
// Where List's things are, for the view as it is now: for one question or one draw.
- (simplaylist::ListGeometry)listGeometry;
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
    // The selection model's set, which never changes identity: what selectedIndices returns, and what the draw, the
    // drag and the key handlers read. Only the model writes it.
    NSIndexSet *_selectedIndices;
    // The clip's width as the watch on its frame last saw it, from the time the view became its document: a change from
    // this goes to the delegate (-clipFrameDidChange:).
    CGFloat _clipWidth;
    // The first draw has ended and the delegate has been told (-noteFirstDraw).
    BOOL _firstDrawSent;
    // Find's marks (H4): nil, or the matches, and the current one.
    NSIndexSet *_findMatches;
    NSInteger _findCurrentIndex;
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
    // Alias the selection model's stable set: drawing code, drag and key handlers
    // read it directly, selectedIndices hands it out.
    _selectedIndices = _selection.selectedIndices;
    _playingIndex = -1;
    _echoIndex = -1;
    _findCurrentIndex = -1;
    _isDragging = NO;
    _dropTargetRow = -1;
    _movesAsCopies = -1;
#if SIMPLAYLIST_PROBE
    _probeOptionHeld = -1;
#endif

    // SPARSE GROUP MODEL - lives on _layout (its init sets the empty defaults);
    // the view's geometry properties are pure forwarders to it. Only the
    // header text below stays as a view ivar (the model has no use for it).
    _groupHeaders = @[];
    _formattedValuesCache = [[NSCache alloc] init];
    // About 1000 rows' values. The limit isn't strict: past it NSCache evicts some, in no order it promises.
    _formattedValuesCache.countLimit = 1000;
    _rowsTextCache = [[NSCache alloc] init];
    _rowsTextCache.countLimit = 1000;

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
        jl_pb::kEntities,       // The JL entity list (W10)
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
    [_links.timer invalidate];
    // A turn later, as this may run within the monitor's own block, which holds the view for its call (K6).
    if (id monitor = _links.monitor) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSEvent removeMonitor:monitor];
        });
    }
}

- (void)takeSettings:(const simplaylist::SimPlaylistSettings &)settings {
    // Row metrics live on the layout model
    const simplaylist::RowMetrics rows = simplaylist::rowMetrics(settings);
    _layout.rowHeight = rows.rowHeight;
    _layout.albumInset = rows.albumInset;
    _layout.headerHeight = rows.headerHeight;
    _layout.headerDisplayStyle = rows.headerStyle;
    _albumArtSize = settings.albumArtSize;
    _inlineAlbumSpacing = rows.spacingRows;
    _displaySize = settings.displaySize;
    _queueDisplayStyle = settings.queueStyle;
    _showNowPlayingShading = settings.nowPlayingShading;
    _dimParentheses = settings.dimParentheses;
    _showGroupDuration = settings.showGroupDuration;

    _debugRendering = settings.debugRendering;
    _dragToFinderMove = settings.dragToFinderMove;
    _linkClick = settings.linkClick;
    _albumColors = settings.albumColors;
    _displayStyle = (simplaylist::DisplayStyle)settings.displayStyle;
    _gridTileSize = settings.gridTileSize;
}

- (void)applySettings:(const simplaylist::SimPlaylistSettings &)settings {
    [self applySettings:settings transparent:settings.glass glassFinish:settings.glass];
}

- (void)applySettings:(const simplaylist::SimPlaylistSettings &)settings
           transparent:(BOOL)transparent glassFinish:(BOOL)glassFinish {
    const BOOL usedCaption = [self showsArtCaption];
    const simplaylist::DisplayStyle style = _displayStyle;
    const NSInteger displaySize = _displaySize;
    const CGFloat rowHeight = _layout.rowHeight;
    [self takeSettings:settings];
    if (style != _displayStyle || displaySize != _displaySize || rowHeight != _layout.rowHeight) {
        [self links_cancelPending];
        [self closeTagEdit];  // the texts are elsewhere, and of another size (S47)
    }
    if (usedCaption != [self showsArtCaption]) [self updateTrackingAreas];
    _glassBackground = transparent;
    _glassFinish = glassFinish;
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
    [self edit_becameFirstResponder];
    [self setNeedsDisplay:YES];
    // What Selection Properties shows follows the first responder (D209).
    [_delegate playlistViewDidBecomeFirstResponder:self];
    return YES;
}

- (BOOL)resignFirstResponder {
    [self links_cancelPending];  // the user went on elsewhere (K6)
    [self setNeedsDisplay:YES];
    return YES;
}

- (void)setLinksOffered:(BOOL)linksOffered {
    if (linksOffered == _linksOffered) return;
    _linksOffered = linksOffered;
    [self links_offeredChanged];
}

- (void)setShowsBrowser:(BOOL)showsBrowser {
    if (showsBrowser == _showsBrowser) return;
    _showsBrowser = showsBrowser;
    [self links_offeredChanged];
}

- (void)setDecorationsEnabled:(BOOL)decorationsEnabled {
    _decorationsEnabled = decorationsEnabled;
    [self updateTrackingAreas];  // (Un)register the decorator tooltip rect
}

// The width inputs size the document at once. None of them changes its height, so none can move the clip's vertical
// scroll offset. The height inputs don't: they change only inside -applyDisplayLayout:, which sizes once with
// everything in, and -applySettings:, which a layout follows.
- (void)setColumns:(NSArray<ColumnDefinition *> *)columns {
    if (_columns != columns) [_formattedValuesCache removeAllObjects];
    NSArray<ColumnDefinition *> *before = _columns;
    _columns = columns;
    [self edit_columnsChangedFrom:before to:columns inStyle:simplaylist::kDisplayStyleList];
    if (_linksOffered) [self links_layoutReloaded];  // a link's place is its column's number
    [self updateDocumentSize];
}

- (void)setRowsColumns:(NSArray<ColumnDefinition *> *)rowsColumns {
    NSArray<ColumnDefinition *> *before = _rowsColumns;
    _rowsColumns = [rowsColumns copy];
    [_rowsTextCache removeAllObjects];
    [self edit_columnsChangedFrom:before to:_rowsColumns inStyle:simplaylist::kDisplayStyleRows];
    if (_linksOffered) [self links_layoutReloaded];
    if (self.drawsRowsColumns) [self setNeedsDisplay:YES];
}

- (BOOL)drawsRowsColumns {
    return _displayStyle == simplaylist::kDisplayStyleRows;
}

- (void)setGroupColumnWidth:(CGFloat)groupColumnWidth {
    _groupColumnWidth = groupColumnWidth;
    [self updateDocumentSize];
}

- (void)setDecorationGutterWidth:(CGFloat)decorationGutterWidth {
    _decorationGutterWidth = decorationGutterWidth;
    [self updateDocumentSize];
}

- (BOOL)showsArtCaption {
    return _displayStyle == simplaylist::kDisplayStyleList && _layout.headerDisplayStyle == 3;
}

// The caption can have as little as one line beneath a small sleeve. Keep the
// complete title and optional total available without expanding the group.
- (NSString *)artCaptionForRow:(NSInteger)row {
    const NSInteger group = [_layout groupIndexForRow:row];
    if (group < 0 || group >= (NSInteger)_groupHeaders.count || ![_layout isGroupDetected:group]) return nil;
    // What comes after the title, which stays the text it is.
    return [_groupHeaders[group] stringByAppendingString:jl::ns(simplaylist::headingCaption({}, [self shownSecondsOfGroup:group]))];
}

// 0 for none.
- (double)shownSecondsOfGroup:(NSInteger)group {
    return _showGroupDuration && group < (NSInteger)_groupDurations.count ? _groupDurations[group].doubleValue : 0;
}

- (NSString *)accessibilityHelp {
    if ([self showsArtCaption] && _groupColumnWidth > 0 && self.focusIndex >= 0) {
        NSString *caption = [self artCaptionForRow:[self rowForPlaylistIndex:self.focusIndex]];
        if (caption.length) return caption;
    }
    return [super accessibilityHelp];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    [self removeAllToolTips];
    if (_decorationsEnabled || [self showsArtCaption]) {
        [self addToolTipRect:self.bounds owner:self userData:NULL];
    }
    if (_linksOffered || _links.area) [self links_updateTrackingArea];
}

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    NSInteger row = [self rowAtPoint:point];
    if (row < 0) return nil;
    if ([self showsArtCaption] && point.x < _groupColumnWidth) return [self artCaptionForRow:row];
    if (!_decorationsEnabled) return nil;
    NSInteger playlistIndex = [self playlistIndexForRow:row];
    if (playlistIndex < 0) return nil;
    RowDecoration *decoration = [_dataSource playlistView:self rowDecorationForIndex:playlistIndex];
    return decoration.tooltip.length > 0 ? decoration.tooltip : nil;
}

#pragma mark - Data Management

- (void)updateDocumentSize {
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

    // Only when the size changed. The layer redraws only when asked (NSViewLayerContentsRedrawOnSetNeedsDisplay), so a
    // new size alone would leave what it drew stretched over the new bounds.
    if (!NSEqualSizes(self.frame.size, contentSize)) {
        [self setFrameSize:contentSize];
        [self setNeedsDisplay:YES];
    }
    [self edit_placeField];
}

- (void)reloadData {
    _layoutGeneration++;
    [self updateDocumentSize];
    [self setNeedsDisplay:YES];
    if (_linksOffered) [self links_layoutReloaded];
}

#pragma mark - The clip's frame

// The view watches its clip's frame while it's a scroll view's document: the one place a resize, a scroller showing or
// hiding, or anything else that changes what the clip shows reaches the document (M14).
- (void)viewWillMoveToSuperview:(NSView *)newSuperview {
    [super viewWillMoveToSuperview:newSuperview];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSViewFrameDidChangeNotification object:nil];
}

// Out of its window the wait of a clicked link has nothing to go on with (K6), nor has the mouse a place over the view.
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [super viewWillMoveToWindow:newWindow];
    if (newWindow == self.window) return;
    [self links_cancelPending];
    _edit.away++;
    [self closeTagEdit];
    if (_linksOffered) [self links_mouseGone];
}

- (void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    if (![self.superview isKindOfClass:[NSClipView class]]) return;
    NSClipView *clip = (NSClipView *)self.superview;
    _clipWidth = NSWidth(clip.bounds);
    clip.postsFrameChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(clipFrameDidChange:)
                                                 name:NSViewFrameDidChangeNotification
                                               object:clip];
}

// A new width goes to the delegate first, which fits the columns to it, so a content width from before can't show a
// horizontal scroller for a moment; then the document takes its size, a change in height alone included; then the art
// column outside the new visible rect is marked. A scroller that shows or hides on the way changes the clip again, and
// that change comes back here inside this one, from the width as it is by then.
- (void)clipFrameDidChange:(NSNotification *)notification {
    SPL_SCOPE(frame_cb);
    if (_displayStyle == simplaylist::kDisplayStyleGrid) [self grid_clipFrameWillChange];
    NSClipView *clip = notification.object;
    const CGFloat width = NSWidth(clip.bounds);
    if (width != _clipWidth) {
        _clipWidth = width;
        [_delegate playlistView:self visibleWidthDidChange:width];
    }
    [self updateDocumentSize];
    if (_grid.clipDepth > 0) [self grid_clipFrameChangeEnded];
    // A bounds notification doesn't come for a size the frame brought, and what's in view has changed all the same.
    [self markArtColumnOutsideView];
}

- (void)cancelPendingLink {
    [self links_cancelPending];
}

- (void)closeTagEdit {
    [self edit_cancel];
}

// What the clip shows has moved under a mouse that hasn't (K6): the controller's watch on the clip's bounds calls this.
- (void)viewportDidMove {
    if (_linksOffered) [self links_viewportMoved];
}

// The order is load-bearing. The padding cache has to exist before the subgroup row cache,
// and the frame height depends on both. Setting everything first means no reader sees half a
// layout, and the frame changes once rather than clamping the scroll offset on the way.
- (void)applyDisplayLayout:(const simplaylist::DisplayLayout &)layout {
    [_layout setDisplayLayout:layout];
    _groupHeaders = simplaylist::arrayOf(layout.groupHeaders);
    if (_grid.openStart >= 0) [self grid_keepOpenGroupAcrossPush];  // Grid's open group, while a detected group starts there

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

#pragma mark - Hidden and shown again

// The view or an ancestor hidden, as JL Shell hides a page, under a mouse that may never leave it: no link is under it
// (K6), and no click waits or edits a tag (S47).
- (void)viewDidHide {
    [super viewDidHide];
    [self links_cancelPending];
    _edit.away++;
    [self closeTagEdit];
    if (_linksOffered) [self links_mouseGone];
}

// The view can be seen where it couldn't: a hidden ancestor shown again, which reaches every descendant's viewDidUnhide (a
// shell page selected, which only toggles hidden), or the view put back into a window while nothing above it is hidden (a
// tab view's tab selected). Neither opens a playlist, so neither lands, and the welcome sheet's coordinator, waiting on a
// hidden panel, hears it here (SimPlaylistNotifications.h, p8-design L8). Nothing in the view changes.
static void postRevealedIfShown(SimPlaylistView *view) {
    if (!view.window || view.isHiddenOrHasHiddenAncestor) return;
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistViewRevealedNotification object:view];
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    postRevealedIfShown(self);
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name : @[NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification]) {
        [center removeObserver:self name:name object:nil];
        if (self.window) [center addObserver:self selector:@selector(windowKeyChanged:) name:name object:self.window];
    }
    postRevealedIfShown(self);
}

- (void)windowKeyChanged:(NSNotification *)notification {
    if (_selectedIndices.count) [self setNeedsDisplay:YES];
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
// probe counts in core/simplaylist/tests/RowMappingBudgetTests.cpp.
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
    [_rowsTextCache removeAllObjects];
    [self links_textsChanged];
}

- (void)queuePositionsChanged {
    const BOOL list = [ColumnDefinition showsQueuePosition:_columns];
    const BOOL rows = [ColumnDefinition showsQueuePosition:_rowsColumns];
    if (!list && !rows) return;
    [self clearFormattedValuesCache];
    if (self.drawsRowsColumns ? rows : list) [self setNeedsDisplay:YES];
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
    if (_displayStyle == simplaylist::kDisplayStyleRows) return NSMakeSize(0, [self totalContentHeightCached]);
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_contentSize];
    return jl::cg([self listGeometry].contentSize([self columnWidths]));
}

- (std::vector<double>)columnWidths {
    std::vector<double> widths;
    widths.reserve(_columns.count);
    for (ColumnDefinition *column in _columns) widths.push_back(column.width);
    return widths;
}

- (simplaylist::ListGeometry)listGeometry {
    simplaylist::ListMetrics metrics;
    metrics.groupWidth = _groupColumnWidth;
    metrics.gutter = _decorationGutterWidth;
    metrics.view = jl::size(self.bounds.size);
    metrics.scale = [self artScale];
    metrics.artSide = [self configuredArtSize];
    metrics.spacingRows = _inlineAlbumSpacing;
    metrics.albumColors = _albumColors;
    return simplaylist::ListGeometry(_layout.model, metrics);
}

// Pixel geometry — forwards to PlaylistLayoutModel (pure, unit-testable).
- (CGFloat)yOffsetForRow:(NSInteger)row {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_yOffsetForIndex:row];
    return [_layout yOffsetForRow:row];
}

- (NSRect)rectForRow:(NSInteger)row {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_rectForIndex:row];
    return jl::cg([self listGeometry].rowBox(row));
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_indexAtPoint:point];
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

#pragma mark - The viewport, by playlist index

// The controller's viewport session reaches the clip through these (its ViewportProbe, SimPlaylistPanelSide in
// SimPlaylistPanelSide.mm), as the probe does through the controller's forwards. The clip is the enclosing scroll
// view's: with none, they do nothing and read nothing.

// The session's ViewportProbe::viewportHeight.
- (CGFloat)viewportHeight {
    return self.enclosingScrollView.contentView.bounds.size.height;
}

// The session's ViewportProbe::rowHeight (SimPlaylistPanelSide), for the detection window's reach.
- (CGFloat)windowPointsPerTrack {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_windowPointsPerTrack];
    return _layout.rowHeight;
}

// The controller's style switch pin (core/simplaylist/StylePreview.h, ViewportMark): no reload since it was read.
- (uint64_t)reloadGeneration {
    return _layoutGeneration;
}

// Capture the current viewport position as a pixel-exact anchor: the first
// visible track's playlist index plus the pixel delta between the viewport top
// and that row's top. NO, with neither out-parameter written, when there is
// nothing to anchor to. The session's ViewportProbe::capture.
- (BOOL)anchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_anchorIndex:outIndex offset:outOffset];
    NSScrollView *scrollView = self.enclosingScrollView;
    if (!scrollView) return NO;
    if (self.itemCount == 0) return NO;

    NSRect visibleRect = scrollView.contentView.bounds;
    if (visibleRect.size.height <= 0) return NO;

    // The offset is negative when header/padding rows sit between the viewport top and that track, so the restore
    // reveals the same header block above it.
    const std::optional<simplaylist::ScrollAnchor> anchor = [self listGeometry].anchorAt(NSMinY(visibleRect));
    if (!anchor) return NO;
    *outIndex = (NSInteger)anchor->index;
    *outOffset = anchor->offset;
    return YES;
}

// That track's offset as -anchorIndex:offset: would give it if it were the first in view. The session's
// ViewportProbe::offsetOf, asked once at each correction for its drift (D21).
- (BOOL)offsetOfPlaylistIndex:(NSInteger)playlistIndex offset:(double *)outOffset {
    NSScrollView *scrollView = self.enclosingScrollView;
    if (!scrollView) return NO;
    const NSInteger row = [self rowForPlaylistIndex:playlistIndex];
    if (row < 0) return NO;
    *outOffset = NSMinY(scrollView.contentView.bounds) - [self yOffsetForRow:row];
    return YES;
}

// Scroll so the given track's row top sits `offset` pixels below the viewport
// top (offset may be negative to reveal its group header above it). The
// session's ViewportProbe::apply.
- (void)scrollToPlaylistIndex:(NSInteger)playlistIndex pixelOffset:(CGFloat)offset {
    NSInteger row = [self rowForPlaylistIndex:playlistIndex];
    if (row < 0) return;
    [self scrollViewportToY:[self yOffsetForRow:row] + offset];
    if (_displayStyle == simplaylist::kDisplayStyleGrid) [self grid_noteAppliedIndex:playlistIndex offset:offset];
}

// Scroll so the given track's row is vertically centered in the viewport. The session's ViewportProbe::center.
- (void)scrollPlaylistIndexToCenter:(NSInteger)playlistIndex {
    NSInteger row = [self rowForPlaylistIndex:playlistIndex];
    if (row < 0) return;
    [self scrollViewportToY:simplaylist::centringTop(jl::rect([self rectForRow:row]), [self viewportHeight])];
}

// Absolute, clamped vertical scroll. Unlike scrollRectToVisible (minimal
// scrolling, which lets a restored anchor land at the bottom edge), this
// positions the viewport top exactly.
- (void)scrollViewportToY:(CGFloat)y {
    NSScrollView *scrollView = self.enclosingScrollView;
    NSClipView *clipView = scrollView.contentView;
    const double top = simplaylist::clampedTop(y, NSHeight(self.frame), NSHeight(clipView.bounds));
    [clipView scrollToPoint:NSMakePoint(clipView.bounds.origin.x, top)];
    [scrollView reflectScrolledClipView:clipView];
}

#pragma mark - Drawing (Virtual Scrolling - SPARSE MODEL)

- (void)drawRect:(NSRect)dirtyRect {
    // The display pass comes when the runloop gets to it, and in a background launch not at all while the window is
    // covered, so a line from a draw (a column's formatting failed) is in no list operation's (SPL_CONSOLE_ASIDE).
    SPL_CONSOLE_ASIDE();
    SPL_BEGIN(draw);
    [super drawRect:dirtyRect];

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
        [self noteFirstDraw];
        return;
    }

    // Draw using sparse model
    [self drawSparseModelInRect:dirtyRect];
    SPL_END(draw);
    SPL_ON_DRAW(self, dirtyRect);
    [self noteFirstDraw];
}

// Once in the view's life, after everything the first draw drew: the delegate's playlistViewDidFirstDraw:, when it has
// one (p9s-design S5). Nothing is drawn here.
- (void)noteFirstDraw {
    if (_firstDrawSent) return;
    _firstDrawSent = YES;
    id<SimPlaylistViewDelegate> delegate = _delegate;
    if ([delegate respondsToSelector:@selector(playlistViewDidFirstDraw:)]) [delegate playlistViewDidFirstDraw:self];
}

#pragma mark - Sparse Model Drawing

- (void)drawSparseModelInRect:(NSRect)dirtyRect {
    if (_displayStyle == simplaylist::kDisplayStyleRows) { [self rows_drawModelInRect:dirtyRect]; return; }
    if (_displayStyle == simplaylist::kDisplayStyleGrid) { [self grid_drawModelInRect:dirtyRect]; return; }
    // Derive row range from dirtyRect so we draw exactly what AppKit says needs
    // drawing. AppKit issues a dirty rect only for the newly exposed strip on
    // scroll — deriving from dirtyRect ensures those rows are always covered.
    const simplaylist::ListGeometry geometry = [self listGeometry];
    const jl::Rect dirty = jl::rect(dirtyRect);
    const simplaylist::RowSpan rows = geometry.rowsIn(dirty.y, dirty.bottom());

    // Decorator providers: let the data source batch-resolve decorations for the
    // visible range + overscan (off-main; results land via invalidation), and
    // in header style 3 the groups those rows meet.
    // Zero providers registered => decorationsEnabled is NO and this whole
    // block is a single branch.
    if (_decorationsEnabled) {
        const simplaylist::RowSpan ahead = geometry.withOverscan(rows);
        [_dataSource playlistView:self
            prepareDecorationsForRowRange:NSMakeRange(ahead.first, ahead.last - ahead.first + 1)];
        if (geometry.headingUnderCover()) [self prepareInlineHeaderDecorationsForRows:ahead geometry:geometry];
    }

    // STEP 1: Fill group column background FIRST (before any content)
    // This ensures header text drawn later won't be covered
    // Not for glass mode, where the effect shows through.
    if (geometry.hasGroupColumn() && !_glassBackground) {
        [fb2k_ui::backgroundColor() setFill];
        for (const jl::Rect &fill : geometry.groupColumnFills(rows, jl::rect([self visibleRect]), dirty)) {
            NSRectFill(jl::cg(fill));
        }
    }

    // STEP 1b: album colors (experimental), over the fills and under the rows: each group's wash across the full width.
    // Its covers are looked up here, once a group, and Step 3 draws those. With album colors off, nothing here.
    simplaylist::GroupCovers covers;
    const BOOL washes = _albumColors && geometry.hasGroupColumn();
    if (washes) [self drawAlbumWashesInRect:dirtyRect rows:rows geometry:geometry covers:&covers];

    // STEP 2: Draw only visible rows (typically ~30 rows)
    // Draw every row in the range without a per-row dirtyRect intersection test —
    // the range comes from dirtyRect itself, and the extra test would re-introduce
    // the sub-pixel boundary mismatches that left unrendered strips at scroll edges.
    // A draw that stays in the group column is a different matter: all of a row starts to the right of it
    // but style 1's header text, and laying out every cell for nothing is most of what a draw costs. It's
    // what a cover's arrival and a return to rows already drawn ask for, and artColumnRightEdge keeps those
    // inside this test at any width of a column that holds its cover. A cover wider than its column is marked
    // past the width, and that draw lays out the rows as a full one does.
    for (NSInteger row = rows.first; row <= rows.last; row++) {
        if (geometry.drawsRow(row, dirty)) [self drawSparseRow:row inRect:jl::cg(geometry.rowBox(row))];
    }

    // STEP 3: Draw album art on top (after all row content)
    if (geometry.hasGroupColumn()) {
        SPL_BEGIN(draw_art);
        [self drawAlbumArtForRows:rows geometry:geometry covers:washes ? &covers : nullptr];
        SPL_END(draw_art);
    }

    // Draw focus ring - only on valid track rows, not during drag operations
    if (!_isDragging && _dropTargetRow < 0 && !_suppressFocusRing &&
        self.window.firstResponder == self && _selection.focusIndex >= 0 && _selection.focusIndex < _layout.itemCount) {
        NSInteger focusRow = [self rowForPlaylistIndex:_selection.focusIndex];
        // Verify this row maps back to a valid track (not header/subgroup/padding)
        if (focusRow >= 0 && focusRow >= rows.first && focusRow <= rows.last) {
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

// Header style 3 (p9s-design G2): its badges are under the covers (drawInlineHeaderForGroup:), and with no header rows
// the row range the draw prepares names no group. So the groups those rows meet, detected ones only, go to the data source
// for their group decorations, as Grid's captions' do (grid_prepareGroupDecorationsForRect:layout:). Only where the draw
// puts the covers and their text: with no group column there's nothing to show a badge in.
- (void)prepareInlineHeaderDecorationsForRows:(simplaylist::RowSpan)rows geometry:(const simplaylist::ListGeometry &)geometry {
    const NSRange groups = simplaylist::nsRange(geometry.detectedGroupsOf(rows));
    if (groups.length > 0) [_dataSource playlistView:self prepareDecorationsForGroupRange:groups];
}

- (void)drawDiagnostic:(const std::string &)text color:(NSColor *)color inRow:(NSRect)row {
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: color
    };
    [jl::ns(text) drawInRect:jl::cg([self listGeometry].diagnosticBox(jl::rect(row))) withAttributes:attrs];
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
            [self drawDiagnostic:simplaylist::unmappedRowText(_layout.model, row) color:[NSColor systemRedColor] inRow:rect];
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
    // The echo (W17, D225): never at -1, and the playing row wins on the same row.
    const BOOL isEcho = !isPlaying && playlistIndex >= 0 && playlistIndex == _echoIndex;

    // Row decoration (decorator providers): cache-only lookup, tint drawn
    // UNDER the selection/playing background.
    RowDecoration *decoration = nil;
    const NSRect content = NSMakeRect(_groupColumnWidth, NSMinY(rect), NSWidth(rect) - _groupColumnWidth, NSHeight(rect));
    if (_decorationsEnabled && playlistIndex >= 0) {
        decoration = [_dataSource playlistView:self rowDecorationForIndex:playlistIndex];
        NSColor *tint = colorFromRGBA(decoration.tintRGBA);
        if (tint) {
            [tint setFill];
            NSRectFillUsingOperation(content, NSCompositingOperationSourceOver);
        }
    }

    // Find's mark (H4), under the selection and the playing row's fills, as a decoration's tint.
    const BOOL isFindMatch = playlistIndex >= 0 && _findMatches && [_findMatches containsIndex:playlistIndex];
    if (isFindMatch) simplaylist::drawing::fillFindMatch(content, playlistIndex == _findCurrentIndex);

    if (isSelected || (_showNowPlayingShading && (isPlaying || isEcho))) {
        [self drawTrackBackground:content row:row index:playlistIndex selected:isSelected echo:isEcho];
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
        // The current match's outline, over the selection, so it shows on a selected row too.
        if (isFindMatch && playlistIndex == _findCurrentIndex) simplaylist::drawing::outlineFindCurrent(content);
    }
}

// List, Rows and the expanded Grid share one selection and playback treatment.
- (void)drawTrackBackground:(NSRect)rect row:(NSInteger)row index:(NSInteger)index selected:(BOOL)selected echo:(BOOL)echo {
    using namespace simplaylist::drawing;
    if (selected) {
        // In Grid only the open album's tracks can be contiguous.
        const auto joins = [&](NSInteger delta) {
            const BOOL neighbour = index + delta >= 0 && [_selectedIndices containsIndex:index + delta];
            return simplaylist::selectionJoins(_layout.model, row, index, delta, neighbour,
                                               _displayStyle == simplaylist::kDisplayStyleGrid);
        };
        drawSelection(rect, selectionFill(self.window), !joins(-1), !joins(1), _glassFinish);
    } else {
        [(echo ? echoBackgroundColor() : fb2k_ui::nowPlayingBackgroundColor()) setFill];
        if (_albumColors) NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);
        else NSRectFill(rect);
    }
}

// Draw group header row - text position depends on headerDisplayStyle
// Style 0: Above tracks (text in content area after album art column)
// Style 1: Album art aligned (text aligned with album art left edge)
// Style 2: Header row, but album art starts at same Y (text in content area)
// Style 3: Only the top inset and divider, with the caption below the cover
// An estimated group's row is a blank band: no text, time, badge or line.
- (void)drawSparseHeaderRow:(NSInteger)groupIndex inRect:(NSRect)rect {
    if (groupIndex < 0 || groupIndex >= (NSInteger)_groupHeaders.count) return;
    if (![_layout isGroupDetected:groupIndex]) return;

    const simplaylist::ListGeometry geometry = [self listGeometry];
    const jl::Rect row = jl::rect(rect);
    if (const std::optional<jl::Rect> line = geometry.divider(groupIndex, row)) simplaylist::drawing::fillLine(*line);
    if (geometry.headingUnderCover()) return;
    simplaylist::drawing::drawHeading([self headingForGroup:groupIndex], jl::cg(geometry.headingRow(row)),
                                      geometry.headingLeft(groupIndex), geometry.headingHasRule(), [self artScale]);
}

- (NSAttributedString *)headingForGroup:(NSInteger)groupIndex {
    NSDictionary *attrs = @{NSFontAttributeName: simplaylist::drawing::albumFont(_displaySize),
                            NSForegroundColorAttributeName: fb2k_ui::textColor()};
    return [self headerAttributedStringForGroup:groupIndex titleAttrs:attrs];
}

// Where a List group's heading is drawn, in any header style: the text alone, its lines under the cover in style 3. Empty
// for a group with none.
- (NSRect)headingTextRectForGroup:(NSInteger)groupIndex {
    if (groupIndex < 0 || groupIndex >= (NSInteger)_groupHeaders.count || ![_layout isGroupDetected:groupIndex]) {
        return NSZeroRect;
    }
    const simplaylist::ListGeometry geometry = [self listGeometry];
    if (!geometry.headingUnderCover()) {
        const NSInteger row = [self rowForGroupHeader:groupIndex];
        if (![self isRowGroupHeader:row]) return NSZeroRect;
        return jl::cg(simplaylist::headingBox(jl::size([self headingForGroup:groupIndex].size),
                                              geometry.headingRow(geometry.rowBox(row)), geometry.headingLeft(groupIndex)));
    }
    const jl::Rect lines = geometry.captionBox(geometry.artPlace(groupIndex));
    if (lines.empty()) return NSZeroRect;
    const NSSize drawn = [[self inlineHeadingForGroup:groupIndex]
                             boundingRectWithSize:jl::cg(lines).size
                                          options:NSStringDrawingUsesLineFragmentOrigin |
                                                  NSStringDrawingTruncatesLastVisibleLine
                                          context:nil].size;
    return jl::cg(simplaylist::captionTextBox(jl::size(drawn), lines));
}

// Style 3's heading, wrapped and centred in the group column under the cover, once that's drawn. Nothing with no room.
- (void)drawInlineHeaderForGroup:(NSInteger)groupIndex inRect:(const jl::Rect &)lines {
    if (groupIndex < 0 || groupIndex >= (NSInteger)_groupHeaders.count || lines.empty()) return;
    [[self inlineHeadingForGroup:groupIndex] drawWithRect:jl::cg(lines)
                                                  options:NSStringDrawingUsesLineFragmentOrigin |
                                                          NSStringDrawingTruncatesLastVisibleLine
                                                  context:nil];
}

- (NSAttributedString *)inlineHeadingForGroup:(NSInteger)groupIndex {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = NSTextAlignmentCenter;
    style.lineBreakMode = NSLineBreakByWordWrapping;  // Wrap to multiple lines

    NSDictionary *titleAttrs = @{
        NSFontAttributeName: jl::font(simplaylist::smallFont(_displaySize, 600)),
        NSForegroundColorAttributeName: fb2k_ui::textColor(),
        NSParagraphStyleAttributeName: style
    };

    return [self headerAttributedStringForGroup:groupIndex titleAttrs:titleAttrs];
}

// A group's heading (HeadingText.h's runs): the title in titleAttrs, then its duration and a decoration provider's badge.
- (NSAttributedString *)headerAttributedStringForGroup:(NSInteger)groupIndex
                                            titleAttrs:(NSDictionary *)titleAttrs {
    NSParagraphStyle *paragraph = titleAttrs[NSParagraphStyleAttributeName];
    NSFont *titleFont = titleAttrs[NSFontAttributeName] ?: [NSFont systemFontOfSize:12];
    simplaylist::HeadingParts parts;
    parts.seconds = [self shownSecondsOfGroup:groupIndex];
    // Grid captions have two lines. Reserve the second for the total only
    // when the title fits on the first. The open heading stays on one line.
    parts.durationBelow = _displayStyle == simplaylist::kDisplayStyleGrid && paragraph;
    std::string badge, glyph;
    if (_decorationsEnabled) {
        GroupDecoration *decoration = [_dataSource playlistView:self groupDecorationForGroup:groupIndex];
        badge = jl::str(decoration.badgeText);
        glyph = jl::str(glyphForIconId(decoration.iconId));
        parts.badge = badge;
        parts.badgeGlyph = glyph;
        parts.badgeRgba = decoration.badgeRGBA;
    }

    // The title is the text and the attributes given, so only the runs after it are taken from there.
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:_groupHeaders[groupIndex]
                                                                               attributes:titleAttrs];
    const std::vector<simplaylist::HeadingRun> runs =
        simplaylist::headingRuns(parts, simplaylist::textFont(titleFont.pointSize, 600));
    for (size_t i = 1; i < runs.size(); i++) {
        NSMutableDictionary *attrs = [@{
            NSFontAttributeName: jl::font(runs[i].font),
            NSForegroundColorAttributeName: simplaylist::drawing::inkColor(runs[i].ink, self.window)
        } mutableCopy];
        attrs[NSParagraphStyleAttributeName] = paragraph;
        [result appendAttributedString:[[NSAttributedString alloc] initWithString:jl::ns(runs[i].text) attributes:attrs]];
    }
    // A heading under the mouse that links (K6).
    if (_links.hover.place == BrowserLinks::kHeaderPlace && groupIndex < (NSInteger)_layout.groupStarts.count &&
        _links.hover.index == [_layout.groupStarts[groupIndex] integerValue]) {
        return simplaylist::drawing::underlined(result);
    }
    return result;
}

// Draw subgroup header row - indented, smaller text with line
- (void)drawSparseSubgroupRow:(NSString *)subgroupText inRect:(NSRect)rect {
    if (!subgroupText || subgroupText.length == 0) return;

    NSFont *font = jl::font(simplaylist::smallFont(_displaySize, 500));
    NSDictionary *attrs = @{NSFontAttributeName: font, NSForegroundColorAttributeName: simplaylist::drawing::supportingText()};
    NSAttributedString *text = [[NSAttributedString alloc] initWithString:subgroupText attributes:attrs];
    simplaylist::drawing::drawHeading(text, rect, [self listGeometry].subgroupLeft(), true, [self artScale]);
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

    // Copy the UTF-16 units out once: this runs per cell in the draw path, and a message per unit adds up. Cell values are
    // short, so the common case stays on the stack: the heap buffer is only for outliers.
    const NSUInteger length = text.length;
    constexpr NSUInteger kStackChars = 256;
    char16_t stackChars[kStackChars];
    std::vector<char16_t> heapChars;
    char16_t *chars = stackChars;
    if (length > kStackChars) {
        heapChars.resize(length);
        chars = heapChars.data();
    }
    [text getCharacters:reinterpret_cast<unichar *>(chars) range:NSMakeRange(0, length)];
    simplaylist::eachDimmedRun(std::u16string_view(chars, length), [&](size_t begin, size_t end) {
        [result addAttribute:NSForegroundColorAttributeName value:dimmedColor range:NSMakeRange(begin, end - begin)];
    });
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

// A track's column values, from the cache or else the data source, as its row draws them; nil while there are none.
- (NSArray<NSString *> *)columnValuesForIndex:(NSInteger)playlistIndex {
    NSNumber *indexKey = @(playlistIndex);
    NSArray<NSString *> *columnValues = [_formattedValuesCache objectForKey:indexKey];
    if (!columnValues && _dataSource) {
        columnValues = [_dataSource playlistView:self columnValuesForIndex:playlistIndex];
        if (columnValues) {
            // Format built-in numeric fields once, never mutate provider-owned strings.
            NSMutableArray<NSString *> *display = nil;
            for (NSUInteger i = 0; i < MIN(columnValues.count, _columns.count); ++i) {
                NSString *value = [_columns[i] displayValue:columnValues[i]];
                if (value != columnValues[i]) {
                    if (!display) display = [columnValues mutableCopy];
                    display[i] = value;
                }
            }
            if (display) columnValues = display;
            [_formattedValuesCache setObject:columnValues forKey:indexKey];
        }
    }
    return columnValues;
}

// A row's fonts, made once a row.
struct CellFonts {
    NSFont *faces[3];  // by CellFace
    explicit CellFonts(NSInteger displaySize) {
        using simplaylist::CellFace;
        for (const CellFace face : {CellFace::Row, CellFace::Title, CellFace::Digits}) {
            faces[(size_t)face] = jl::font(simplaylist::faceFont(face, displaySize));
        }
    }
    CGFloat textHeight() const { return faces[0].ascender - faces[0].descender; }
    NSFont *of(ColumnDefinition *column) const {
        return faces[(size_t)simplaylist::cellFace((simplaylist::columns::Presentation)column.presentation)];
    }
};

static NSTextAlignment textAlignmentOf(ColumnAlignment alignment) {
    switch (alignment) {
        case ColumnAlignmentCenter: return NSTextAlignmentCenter;
        case ColumnAlignmentRight: return NSTextAlignmentRight;
        default: return NSTextAlignmentLeft;
    }
}

// The mark before the first column's text: the playing row's, or the echo's (W17), which the playing row wins over.
- (NSString *)firstColumnMarkForIndex:(NSInteger)playlistIndex {
    if (playlistIndex == _playingIndex) return simplaylist::drawing::playingMark();
    return playlistIndex == _echoIndex ? simplaylist::drawing::echoMark() : @"";
}

- (NSInteger)columnAtX:(CGFloat)x {
    return (NSInteger)[self listGeometry].columnAt([self columnWidths], x);
}

// A List cell and where its text is drawn, its mark included, and *value what the column holds.
- (simplaylist::TextCell)cellForIndex:(NSInteger)playlistIndex
                              column:(NSInteger)column
                                text:(NSString *_Nullable *_Nullable)value {
    simplaylist::TextCell out;
    const NSInteger row = [self rowForPlaylistIndex:playlistIndex];
    if (row < 0 || column < 0 || column >= (NSInteger)_columns.count) return out;
    const simplaylist::ListGeometry geometry = [self listGeometry];
    ColumnDefinition *definition = _columns[(NSUInteger)column];
    const CellFonts fonts(_displaySize);
    const double x = geometry.columnX([self columnWidths], (size_t)column);
    out.cell = jl::cg(geometry.cellBox(jl::rect([self rectForRow:row]), x, definition.width, fonts.textHeight()));
    out.font = fonts.of(definition);
    out.alignment = textAlignmentOf(definition.alignment);
    NSArray<NSString *> *values = [self columnValuesForIndex:playlistIndex];
    if (column >= (NSInteger)values.count) return out;
    NSString *text = values[(NSUInteger)column];
    if (value) *value = text;
    if (text.length == 0) return out;
    if (column == 0) text = [[self firstColumnMarkForIndex:playlistIndex] stringByAppendingString:text];
    const NSSize drawn = [text sizeWithAttributes:@{NSFontAttributeName: out.font}];
    out.text = simplaylist::drawing::textRectInCell(drawn, out.cell, out.alignment);
    return out;
}

- (NSRect)cellTextRectForIndex:(NSInteger)playlistIndex column:(NSInteger)column text:(NSString *_Nullable *_Nullable)value {
    return [self cellForIndex:playlistIndex column:column text:value].text;
}

- (std::vector<NSRect>)cellPartRectsForIndex:(NSInteger)playlistIndex
                                      column:(NSInteger)column
                                      ranges:(const std::vector<NSRange> &)ranges {
    NSString *text = nil;
    const simplaylist::TextCell cell = [self cellForIndex:playlistIndex column:column text:&text];
    if (text.length == 0) return std::vector<NSRect>(ranges.size(), NSZeroRect);
    NSString *mark = column == 0 ? [self firstColumnMarkForIndex:playlistIndex] : @"";
    std::vector<NSRange> drawn = ranges;
    for (NSRange &range : drawn) range.location += mark.length;
    return simplaylist::drawing::partRects([mark stringByAppendingString:text], cell.font, drawn, cell.cell, cell.alignment);
}

// Draw track row with lazy column formatting
- (void)drawSparseTrackRow:(NSInteger)playlistIndex inRect:(NSRect)rect selected:(BOOL)selected playing:(BOOL)playing
                decoration:(RowDecoration *)decoration {
    if (playlistIndex < 0) return;
    // The echo (W17): its mark before the first column's text, unless the row is the playing one.
    const BOOL echo = !playing && playlistIndex == _echoIndex;

    NSArray<NSString *> *columnValues = [self columnValuesForIndex:playlistIndex];

    if (!columnValues) {
        if (_debugRendering) {
            [self drawDiagnostic:simplaylist::missingValuesText(playlistIndex) color:[NSColor systemOrangeColor] inRow:rect];
        }
        return;
    }

    // Draw columns (shifted right by the decoration gutter when providers exist)
    const simplaylist::ListGeometry geometry = [self listGeometry];
    CGFloat x = geometry.columnsLeft();
    NSWindow *window = self.window;
    NSColor *tones[4] = {};  // by CellTone, each made for the first cell that has it
    const auto toneColor = [&](simplaylist::CellTone tone) {
        NSColor *__strong &color = tones[(size_t)tone];
        if (!color) color = simplaylist::drawing::inkColor(simplaylist::cellInk(tone, selected), window);
        return color;
    };
    NSColor *dimmedColor = _dimParentheses ? simplaylist::drawing::inkColor(simplaylist::dimmedInk(selected), window) : nil;
    const CellFonts fonts(_displaySize);
    const CGFloat textHeight = fonts.textHeight();
    const int hoveredPlace = [self links_hoveredPlaceAtIndex:playlistIndex];  // -1 but for the link under the mouse (K6)
    NSRange hoveredPart = _links.hoverRange;  // one genre of several (S48), in the drawn text once a mark is before it
    if (hoveredPlace == 0 && hoveredPart.location != NSNotFound) {
        hoveredPart.location += [self firstColumnMarkForIndex:playlistIndex].length;
    }

    // Decoration status icon in the leading gutter column
    if (_decorationGutterWidth > 0 && decoration.iconId != 0) {
        NSString *glyph = glyphForIconId(decoration.iconId);
        if (glyph) {
            NSDictionary *iconAttrs = @{
                NSFontAttributeName: fonts.faces[(size_t)simplaylist::CellFace::Row],
                NSForegroundColorAttributeName:
                    simplaylist::drawing::inkColor(simplaylist::iconInk(decoration.iconRGBA, selected), window)
            };
            const jl::Rect slot = geometry.iconSlot(jl::rect(rect));
            [glyph drawAtPoint:jl::cg(simplaylist::iconPoint([glyph sizeWithAttributes:iconAttrs].width, textHeight, slot))
                withAttributes:iconAttrs];
        }
    }

    for (NSUInteger colIndex = 0; colIndex < _columns.count; colIndex++) {
        ColumnDefinition *col = _columns[colIndex];

        const NSRect colRect = jl::cg(simplaylist::ListGeometry::cellBox(jl::rect(rect), x, col.width, textHeight));

        NSString *value = (colIndex < columnValues.count) ? columnValues[colIndex] : @"";

        if (colIndex == 0 && (playing || echo)) {
            value = [[self firstColumnMarkForIndex:playlistIndex] stringByAppendingString:value];
        }

        NSParagraphStyle *style = paragraphStyleForAlignment(col.alignment);

        const bool isQueueAccent = simplaylist::queueAccent((simplaylist::columns::Kind)col.kind, _queueDisplayStyle, value.length > 0);
        NSFont *cellFont = fonts.of(col);
        NSColor *cellColor = toneColor(simplaylist::cellTone((simplaylist::columns::Presentation)col.presentation, selected,
                                                             colIndex == 0 && (playing || echo), isQueueAccent));

        if (_dimParentheses && !isQueueAccent) {
            // Draw with dimmed parentheses
            NSAttributedString *attrStr = [self attributedString:value
                                                            font:cellFont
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
            if (hoveredPlace == (int)colIndex) {
                attrStr = hoveredPart.location == NSNotFound ? simplaylist::drawing::underlined(attrStr)
                                                             : simplaylist::drawing::underlined(attrStr, hoveredPart);
            }
            [attrStr drawInRect:colRect];
        } else {
            // Draw normally (or queue accent)
            NSDictionary *attrs = @{
                NSFontAttributeName: cellFont,
                NSForegroundColorAttributeName: cellColor,
                NSParagraphStyleAttributeName: style
            };
            if (decoration.strikethrough) {
                NSMutableDictionary *struck = [attrs mutableCopy];
                struck[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
                attrs = struck;
            }
            if (hoveredPlace == (int)colIndex && hoveredPart.location != NSNotFound) {
                NSAttributedString *whole = [[NSAttributedString alloc] initWithString:value attributes:attrs];
                [simplaylist::drawing::underlined(whole, hoveredPart) drawInRect:colRect];
            } else {
                if (hoveredPlace == (int)colIndex) attrs = simplaylist::drawing::underlined(attrs);
                [value drawInRect:colRect withAttributes:attrs];
            }
        }
        x += col.width;
    }
}

// The groups from one height to another. Out of the rows on either side means up to that end.
- (NSRange)groupRangeFromY:(CGFloat)top toY:(CGFloat)bottom {
    return simplaylist::nsRange([self listGeometry].groupsBetween(top, bottom));
}

// The visible rect and not the dirty rect, which on a scroll is only the newly exposed strip, and on a return
// to rows already drawn only the column there.
- (void)prepareArtForDraw {
    if (_displayStyle == simplaylist::kDisplayStyleRows) { [self rows_prepareArtForDraw]; return; }
    if (_displayStyle == simplaylist::kDisplayStyleGrid) { [self grid_prepareArtForDraw]; return; }
    if (!_dataSource) return;
    // An estimated group's first track is whichever comes at that number, so its art is nothing anyone wants.
    const std::optional<simplaylist::ArtWanted> wanted = [self listGeometry].artWanted(jl::rect([self visibleRect]));
    if (!wanted) return;
    [_dataSource playlistView:self
        prepareArtForGroupRange:simplaylist::nsRange(wanted->groups)
              visibleGroupRange:simplaylist::nsRange(wanted->visible)
               layoutGeneration:_layoutGeneration];
}

- (void)prepareArt {
    if (self.window) [self prepareArtForDraw];
}

// What a cover is drawn at unless its group is too short for that.
- (CGFloat)configuredArtSize {
    return simplaylist::configuredArtSide(_displayStyle, _layout.headerDisplayStyle, _albumArtSize, _layout.rowHeight, _displaySize,
                                          _gridTileSize);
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
    return [self listGeometry].artPixels();
}

// Where a cover goes: on whole device pixels, and a whole number of them on a side, which is what makes a
// cover decoded to -artPixels a 1:1 draw into the layer. An odd gap in the group column centres it on half
// a point, and at 1x that resamples every pixel of it. Done in the view's own coordinates, as the layer's
// raster is the view's own and a scroll only moves it, so the rect stays where it is at any scroll. What the
// compositor makes of a layer that's been scrolled to no whole pixel is another matter, and not ours.
- (NSRect)artRectAtX:(CGFloat)x y:(CGFloat)y points:(CGFloat)points {
    return jl::cg(simplaylist::artBox(x, y, points, [self artScale]));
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
    if (_displayStyle == simplaylist::kDisplayStyleRows) return [self rows_artColumnRectInView];
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_artColumnRectInView];
    return jl::cg([self listGeometry].artRedraw(jl::rect([self visibleRect])));
}

// The layer keeps what it drew, so rows that come back into view bring no draw, and neither does a mark clipped
// to the view. So all of the column outside the view stays marked, which a place in view uses up as it draws
// and every change of place sets again. What comes back draws the column there, and a draw is what makes a plan.
- (void)markArtColumnOutsideView {
    if (_displayStyle == simplaylist::kDisplayStyleRows) { [self rows_markArtColumnOutsideView]; return; }
    if (_displayStyle == simplaylist::kDisplayStyleGrid) { [self grid_markArtColumnOutsideView]; return; }
    if (_layout.groupStarts.count == 0) return;
    [self markOutsideView:[self listGeometry].artOutside(jl::rect([self visibleRect]))];
}

- (void)markOutsideView:(const simplaylist::art::ArtColumnOutside &)outside {
    SPL_BEGIN(art_mark);
    for (int i = 0; i < outside.count; i++) {
        const simplaylist::art::ArtMarkRect &rect = outside.rects[i];
        [self setNeedsDisplayInRect:NSMakeRect(rect.x, rect.y, rect.width, rect.height)];
    }
    SPL_END(art_mark, outside.count);
}

// Draw album art for visible groups (called AFTER drawing row content). covers, with album colors on, holds what the wash
// pass looked up; with them off it's null, and each cover is looked up here.
- (void)drawAlbumArtForRows:(simplaylist::RowSpan)rows
                   geometry:(const simplaylist::ListGeometry &)geometry
                     covers:(const simplaylist::GroupCovers *)covers {
    const NSInteger firstGroupIndex = [self groupIndexForRow:rows.first];
    const NSInteger lastGroupIndex = [self groupIndexForRow:rows.last];

    for (NSInteger g = firstGroupIndex; g <= lastGroupIndex && g < (NSInteger)_layout.groupStarts.count; g++) {
        // No art for an estimated group, and in style 3 no text under it either.
        if (![_layout isGroupDetected:g]) continue;

        NSInteger groupStart = [_layout.groupStarts[g] integerValue];
        const simplaylist::ArtPlace place = geometry.artPlace(g);
        const NSRect artRect = jl::cg(place.art);

        // Get album art from the data source
        NSImage *albumArt = nil;
        if (covers && covers->holds(g)) {
            albumArt = covers->at(g);
        } else if (_dataSource) {
            albumArt = [_dataSource playlistView:self albumArtForGroupAtIndex:groupStart];
        }
        SPL_NOTE_ART(albumArt);
        SPL_NOTE_ART_RECT(self, g, artRect, albumArt);

        if (albumArt) {
            simplaylist::drawing::drawCover(albumArt, artRect, [self artScale],
                                           simplaylist::coverHasSheen(_glassFinish, place.art.w));
        } else {
            [self drawAlbumArtPlaceholderInRect:artRect];
        }

        if (geometry.headingUnderCover()) [self drawInlineHeaderForGroup:g inRect:geometry.captionBox(place)];
    }
}

#pragma mark - Album colors (experimental)

// The wash pass (Step 1b): each group the rows meet, its cover looked up once into covers, which Step 3 draws, and its
// band washed where its cover has a wash, glowing around the cover where Step 3 puts it. Only while album colors are on
// and the group column shows.
- (void)drawAlbumWashesInRect:(NSRect)dirtyRect
                         rows:(simplaylist::RowSpan)rows
                     geometry:(const simplaylist::ListGeometry &)geometry
                       covers:(simplaylist::GroupCovers *)covers {
    const NSInteger firstGroup = [self groupIndexForRow:rows.first];
    const NSInteger lastGroup = MIN([self groupIndexForRow:rows.last], (NSInteger)_layout.groupStarts.count - 1);
    if (firstGroup < 0 || lastGroup < firstGroup) return;
    covers->first = firstGroup;
    covers->images.assign((size_t)(lastGroup - firstGroup + 1), nil);
    const BOOL dark = [self drawsDarkAppearance];
    for (NSInteger g = firstGroup; g <= lastGroup; g++) {
        // An estimated group has no cover, as in Step 3.
        if (![_layout isGroupDetected:g] || !_dataSource) continue;
        NSImage *cover = [_dataSource playlistView:self albumArtForGroupAtIndex:[_layout.groupStarts[g] integerValue]];
        covers->images[(size_t)(g - firstGroup)] = cover;
        [self fillWashOfCover:cover
                         band:jl::cg(geometry.washBand(g))
                    coverRect:jl::cg(geometry.artPlace(g).art)
                    dirtyRect:dirtyRect
                         dark:dark];
    }
}

- (BOOL)drawsDarkAppearance {
    NSAppearanceName name = [NSAppearance.currentDrawingAppearance
        bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    return [name isEqualToString:NSAppearanceNameDarkAqua];
}

// The glow's round mask, made once.
static CGImageRef albumGlowMask() {
    static CGImageRef mask = [] {
        constexpr int side = simplaylist::kGlowMaskSide;
        std::vector<uint8_t> grey = simplaylist::glowMask();
        CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
        CGContextRef context = gray ? CGBitmapContextCreate(grey.data(), side, side, 8, side, gray,
                                                            (CGBitmapInfo)kCGImageAlphaNone)
                                    : nullptr;
        CGImageRef image = context ? CGBitmapContextCreateImage(context) : nullptr;
        if (context) CGContextRelease(context);
        if (gray) CGColorSpaceRelease(gray);
        return image;
    }();
    return mask;
}

- (void)fillWashOfCover:(NSImage *)cover
                   band:(NSRect)band
              coverRect:(NSRect)coverRect
              dirtyRect:(NSRect)dirtyRect
                   dark:(BOOL)dark {
    simplaylist::art::ArtWash wash;
    if (!simplaylist::art::washOf(cover, &wash)) return;
    const simplaylist::art::WashColor &colour = wash.forAppearance(dark);
    const NSRect clip = NSIntersectionRect(band, dirtyRect);
    if (NSIsEmptyRect(clip) || !(colour.topAlpha > 0)) return;
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    if (!context) return;
    static CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextSaveGState(context);
    CGContextSetBlendMode(context, kCGBlendModeNormal);
    CGContextClipToRect(context, clip);
    if (!NSIsEmptyRect(coverRect)) {
        // Even across the band at the floor alpha.
        const CGFloat components[4] = {colour.r, colour.g, colour.b, colour.floorAlpha};
        CGColorRef even = CGColorCreate(srgb, components);
        if (even) {
            CGContextSetFillColorWithColor(context, even);
            CGContextFillRect(context, clip);
            CGColorRelease(even);
        }
        // Then the cover's colours around it: its 4 x 4 cells scaled smoothly to the square, through the round mask.
        const CGRect glow = jl::cg(simplaylist::glowSquare(jl::rect(coverRect)));
        if (colour.glowAlpha > 0 && CGRectIntersectsRect(glow, clip)) {
            CGImageRef cells = simplaylist::art::glowImageOf(cover, dark);
            CGImageRef mask = albumGlowMask();
            if (cells && mask) {
                // The view is flipped: turned over within the square, the cells' top row, the cover's top, is drawn at
                // the top. The mask is round, so it reads the same either way.
                CGContextTranslateCTM(context, 0, CGRectGetMinY(glow) + CGRectGetMaxY(glow));
                CGContextScaleCTM(context, 1, -1);
                CGContextClipToMask(context, glow, mask);
                CGContextSetAlpha(context, colour.glowAlpha);
                CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
                CGContextDrawImage(context, glow, cells);
            }
        }
    } else {
        // No cover beside the band (Grid's open block): from topAlpha at its top to floorAlpha.
        const CGFloat components[8] = {colour.r, colour.g, colour.b, colour.topAlpha,
                                       colour.r, colour.g, colour.b, colour.floorAlpha};
        const CGFloat locations[2] = {0, 1};
        CGGradientRef gradient = CGGradientCreateWithColorComponents(srgb, components, locations, 2);
        if (gradient) {
            const CGFloat fade = simplaylist::washFade(NSHeight(band));
            // y grows downward in the view, so the top is the gradient's start; past its end the floor alpha holds.
            CGContextDrawLinearGradient(context, gradient, CGPointMake(NSMinX(band), NSMinY(band)),
                                        CGPointMake(NSMinX(band), NSMinY(band) + fade),
                                        kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
            CGGradientRelease(gradient);
        }
    }
    CGContextRestoreGState(context);
}

- (NSRect)albumColorsRedrawRect {
    return jl::cg([self listGeometry].washRedraw(jl::rect([self visibleRect])));
}

// All of the full width outside the view: above and below it, and in the rows it shows, left and right of it when List is
// scrolled sideways, which the art column's marks have too. Hidden, all of it.
- (void)albumColorsMarkOutsideView {
    [self markOutsideView:[self listGeometry].washOutside(jl::rect([self visibleRect]))];
}

- (void)drawDropIndicatorAtRow:(NSInteger)row {
    [fb2k_ui::dropIndicatorColor() setFill];
    NSRectFill(jl::cg([self listGeometry].dropMark(row)));
}

- (void)drawEmptyStateInRect:(NSRect)rect {
    NSString *text = jl::ns(simplaylist::kEmptyListText);
    NSDictionary *attrs = @{
        NSFontAttributeName: jl::font(simplaylist::emptyListFont()),
        NSForegroundColorAttributeName: fb2k_ui::secondaryTextColor()
    };
    // Center within the visible rect, not the dirty rect (partial redraws
    // would otherwise shift the message)
    const jl::Point at = simplaylist::centredText(jl::size([text sizeWithAttributes:attrs]), jl::rect([self visibleRect]));
    [text drawAtPoint:jl::cg(at) withAttributes:attrs];
}

- (void)drawFocusRingForRect:(NSRect)rect {
    // Only draw focus ring in columns area, not album art column
    const BOOL selected = _selection.focusIndex >= 0 && [_selectedIndices containsIndex:_selection.focusIndex];
    [simplaylist::drawing::inkColor(simplaylist::focusInk(selected), self.window) setStroke];
    [simplaylist::drawing::pathOf(simplaylist::focusRing([self listGeometry].besideGroups(jl::rect(rect)), selected)) stroke];
}

#pragma mark - Group Column (Album Art)

- (void)drawAlbumArtPlaceholderInRect:(NSRect)rect {
    // Pre-rendered once by AlbumArtPlaceholder. Building the font, the attributes
    // dictionary and laying out the glyph here ran a full Core Text pass per
    // artless group per frame.
    simplaylist::drawing::drawCover(AlbumArtPlaceholder.placeholderImage, rect, [self artScale], false);
}

#pragma mark - Selection Management (state math in PlaylistSelectionModel)

// The selection/anchor/focus math lives in core/simplaylist/SelectionModel so it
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
    if (_selection.pressedPlaylistIndex < 0) _grid.pressedTileStart = -1;  // Grid's tile press: that press's index
    _grid.toggledTileStart = -1;  // a double-click's tile, by index with no track: it may be another group's now
    [self links_dropPressed];     // a link's press (K6): likewise
    [self edit_tracksMayHaveChanged];
    [self grid_tracksMayHaveChanged];  // Grid's anchor hint, while its index still gives its track
}

- (void)dropPress {
    [_selection dropPress];
    _grid.pressedTileStart = _grid.toggledTileStart = -1;  // Grid's tile press and double-click's tile (Y11)
    _grid.hint.valid = false;  // Grid's anchor hint and the track it took, one of the host's handles too (Y9)
    _grid.hint.track = nil;
    _grid.openTrack = nil;  // and the open group's track: a push after this would close the group
}

- (nullable id)trackAtPlaylistIndex:(NSInteger)playlistIndex {
    return [_delegate playlistView:self pressedTrackAtIndex:playlistIndex];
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

// playlistToken changes exactly when the panel switches playlists, which its number
// doesn't: a tab moving changes that with no switch, and removing the active playlist can
// switch with no change. The shift-selection anchor belongs to the playlist it was set in:
// carried across a switch it makes the next shift-click extend from an index in the previous
// playlist (and a following Delete remove that whole range).
- (void)setPlaylistToken:(NSString *)token {
    if (_playlistToken != token && ![_playlistToken isEqualToString:token]) {
        _selection.anchorIndex = -1;
        _grid.openStart = -1;  // Grid's open group is the playlist's it was opened in, in any style (p6-design 2.4)
        _grid.openTrack = nil;  // and the track it opened on, one of the host's handles
        _grid.pressedTileStart = _grid.toggledTileStart = -1;  // and its tile press and double-click's tile (Y11)
        _movesAsCopies = -1;  // a drag over the view is over another playlist now
    }
    _playlistToken = [token copy];
}

// The ivar aliases the selection model's stable set (assigned in commonInit), handed out as it is: the
// draw path reads it, so no copy.
- (NSIndexSet *)selectedIndices {
    return _selectedIndices;
}

- (void)applySelection:(NSIndexSet *)selection {
    [_selection replaceSelection:selection];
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
    [_delegate playlistView:self selectionDidChange:[_selectedIndices copy]];
}

- (void)setPlayingIndex:(NSInteger)index {
    _playingIndex = index;
    [self setNeedsDisplay:YES];
}

- (void)setEchoIndex:(NSInteger)index {
    if (index == _echoIndex) return;
    _echoIndex = index;
    [self setNeedsDisplay:YES];
}

- (void)setFindMatches:(NSIndexSet *)matches current:(NSInteger)current {
    if (current == _findCurrentIndex && (matches == _findMatches || [matches isEqualToIndexSet:_findMatches])) return;
    _findMatches = [matches copy];
    _findCurrentIndex = current;
    [self setNeedsDisplay:YES];
}

- (void)revealPlaylistIndex:(NSInteger)playlistIndex {
    if (playlistIndex < 0 || playlistIndex >= _layout.itemCount) return;
    NSRect rect;
    if (_displayStyle == simplaylist::kDisplayStyleGrid) {
        rect = [self grid_rectForIndex:playlistIndex];
    } else {
        const NSInteger row = [self rowForPlaylistIndex:playlistIndex];
        if (row < 0) return;
        rect = [self rectForRow:row];
    }
    const jl::Rect visible = jl::rect(self.enclosingScrollView.contentView.documentVisibleRect);
    if (const std::optional<double> top = simplaylist::revealingTop(jl::rect(rect), visible)) [self scrollViewportToY:*top];
}

- (void)selectAndFocusPlaylistIndex:(NSInteger)playlistIndex {
    if (playlistIndex < 0 || playlistIndex >= _layout.itemCount) return;
    [_selection selectPlaylistIndex:playlistIndex extendFromAnchor:NO];
    [self revealPlaylistIndex:playlistIndex];
    [self notifySelectionChanged];
    [self setNeedsDisplay:YES];
}

#pragma mark - Mouse Events

- (void)mouseMoved:(NSEvent *)event {
    if (!_linksOffered) return [super mouseMoved:event];
    [self links_mouseAt:event.locationInWindow asksHeaders:YES cursor:NO];
}

// Only on the way into the links' tracking area (K6); -mouseMoved: sets the cursor from there on. With no link to reach,
// AppKit's own.
- (void)cursorUpdate:(NSEvent *)event {
    if (![self links_mouseAt:event.locationInWindow asksHeaders:NO cursor:YES]) [super cursorUpdate:event];
}

- (void)mouseExited:(NSEvent *)event {
    if (!_linksOffered) return [super mouseExited:event];
    [self links_mouseGone];
}

- (void)mouseDown:(NSEvent *)event {
    [self edit_userLeft];
    [self pendingLinkSawEvent:event];  // a clicked link's wait ends with any press (K6)
    [self links_dropPressed];
    if (_displayStyle == simplaylist::kDisplayStyleGrid && [self grid_mouseDown:event]) return;
    // Ctrl+click is the Mac's secondary click: same selection and menu as a
    // right-click, and it must not start a selection change or a drag here.
    if (event.modifierFlags & NSEventModifierFlagControl) {
        [self rightMouseDown:event];
        return;
    }

    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger row = [self rowAtPoint:location];
    [self edit_pressedAt:event.locationInWindow event:event];  // before this press selects: its mouse-up may edit (S47)
    if (_linksOffered) [self links_pressedAt:event.locationInWindow];  // it selects as any press; its mouse-up may go there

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
    [self links_dragBegan];  // a drag from a link is a drag (K6)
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
    // requires nonnull), or the delegate gave nothing to drag, so abort the drag. As before, it leaves
    // no drag data behind.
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
    // What the drag carries, from the delegate: the payload and its archive, each file's writer and the capture
    // (Integration/DragSourceBuilder.h).
    SimPlaylistDragSource *source = [_delegate playlistView:self dragSourceForIndices:indices];
    if (!source) return nil;

    id<NSPasteboardWriting> firstItem = [SimPlaylistDragItem firstItemForWriters:source.fileWriters
                                                                    internalData:source.internalData
                                                                   entitiesPlist:source.entitiesPlist
                                                                           reads:source.reads];

    return [[SimPlaylistDragStart alloc] initWithFirstItem:firstItem
                                               fileWriters:source.fileWriters
                                                  dragData:source.dragData
                                                  snapshot:source.capture
                                                     reads:source.reads
                                                  promised:source.promised];
}

- (void)installDragStart:(SimPlaylistDragStart *)start {
    // Store internal drag data on the view — retrieved via draggingSource in performDragOperation
    // This avoids putting custom pasteboard types alongside file URLs, which breaks Finder drops
    _currentDragData = start.dragData;
    _currentDragSnapshot = start.snapshot;
    _currentDragToken = [_playlistToken copy];
    _dragPromiseReads = start.promised ? start.reads : nil;
}

- (void)mouseUp:(NSEvent *)event {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) [self grid_mouseUp:event];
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
        if (row >= 0) {
            [_delegate playlistView:self activateIndex:pressed];
        }
    }
    [_selection dropPress];
    [self links_mouseUp:event];
}

- (void)rightMouseDown:(NSEvent *)event {
    [self edit_userLeft];
    [self pendingLinkSawEvent:event];
    [self links_dropPressed];
    if (_displayStyle == simplaylist::kDisplayStyleGrid && [self grid_rightMouseDown:event]) return;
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

    [_delegate playlistView:self
        contextMenuForIndices:[_selectedIndices copy]
                 clickedIndex:[self clickedIndexAtPoint:location row:row]
                      atPoint:location];
}

// The track a right-click there is on: the row's, or the first of its group's on a header or in the group column, as a
// press there takes the group. -1 for an estimated group, a padding row and empty space.
- (NSInteger)clickedIndexAtPoint:(NSPoint)point row:(NSInteger)row {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_clickedIndexAtPoint:point];
    if (row < 0) return -1;
    const BOOL inGroupColumn = point.x < _groupColumnWidth && _groupColumnWidth > 0 && _layout.groupStarts.count > 0;
    if (!inGroupColumn && ![self isRowGroupHeader:row] && ![self isRowSubgroupHeader:row]) {
        return [self playlistIndexForRow:row];
    }
    const NSInteger group = [self groupIndexForRow:row];
    if (![_layout isGroupDetected:group]) return -1;
    const NSRange range = [self playlistIndexRangeForGroup:group];
    return range.location != NSNotFound && range.length > 0 ? (NSInteger)range.location : -1;
}

- (void)scrollWheel:(NSEvent *)event {
    [self links_scrolled:event];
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
            [_delegate playlistView:self didChangeGroupColumnWidth:newWidth];

            // Update layout
            [self setNeedsDisplay:YES];
        }
    } else {
        // Normal scroll - pass to super (scroll view handles it)
#if SIMPLAYLIST_PROBE
        _probeStatusWheelCount++;
#endif
        [super scrollWheel:event];
    }
}

#pragma mark - Keyboard Events

// Backspace, as either character a keyboard gives, or forward delete.
static BOOL isDeleteKey(unichar key) {
    return key == NSDeleteCharacter || key == NSBackspaceCharacter || key == NSDeleteFunctionKey;
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    // Key equivalents walk the whole view tree, focused or not. Without this
    // gate Cmd+Z in another panel's text field would undo the playlist instead.
    if (self.window.firstResponder != self) return [super performKeyEquivalent:event];

    NSUInteger modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSString *chars = event.charactersIgnoringModifiers;
    if (chars.length == 0) return [super performKeyEquivalent:event];
    unichar key = [chars characterAtIndex:0];

    BOOL cmd = (modifiers & NSEventModifierFlagCommand) != 0;
    BOOL onlyCmd = (modifiers == NSEventModifierFlagCommand);
    BOOL cmdShift = (modifiers == (NSEventModifierFlagCommand | NSEventModifierFlagShift));

    if (cmd && (key == 'z' || key == 'Z')) {
        // Cmd+Z: undo, Cmd+Shift+Z: redo, the delegate's to do. With none, the key isn't the view's.
        if (!cmdShift && !onlyCmd) {
            return [super performKeyEquivalent:event];
        }
        if (!_delegate) return [super performKeyEquivalent:event];
        if (cmdShift) {
            [_delegate playlistViewRequestsRedo:self];
        } else {
            [_delegate playlistViewRequestsUndo:self];
        }
        return YES;
    }

    if (onlyCmd && (key == 'f' || key == 'F')) {
        // Cmd+F: the panel's find bar (H4, unified-search design S37). With no delegate, the key isn't the view's.
        if (!_delegate) return [super performKeyEquivalent:event];
        [_delegate playlistViewRequestsFind:self];
        return YES;
    }

    if ((onlyCmd || cmdShift) && (key == 'g' || key == 'G')) {
        // Cmd+G, Cmd+Shift+G: the find bar's next and previous match while it's open; NO, and the menu bar gets its turn.
        if (!_delegate) return [super performKeyEquivalent:event];
        if ([_delegate playlistView:self requestsFindNextBackward:cmdShift]) return YES;
    }

    // Command with a Delete key: the delegate's when it takes the key (S43, K1), before a menu item bound to it can.
    // Otherwise the menu bar's, then -keyDown:'s.
    if (cmd && isDeleteKey(key) && [_delegate playlistView:self handlesDeleteKey:event]) return YES;
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    [self pendingLinkSawEvent:event];
    if (_displayStyle == simplaylist::kDisplayStyleGrid && [self grid_keyDown:event]) return;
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
            if ([self upGoesToField:event]) break;
            [self moveFocusBy:-1 extendSelection:hasShift];
            break;

        case NSDownArrowFunctionKey:
            [self moveFocusBy:1 extendSelection:hasShift];
            break;

        case NSLeftArrowFunctionKey:
        case NSRightArrowFunctionKey: {  // S46: the Browser's other source; the key goes on where the delegate has none
            const NSEventModifierFlags held = modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagShift |
                                                           NSEventModifierFlagOption | NSEventModifierFlagControl);
            if (held == 0 && [_delegate respondsToSelector:@selector(playlistView:showsSourceBy:)] &&
                [_delegate playlistView:self showsSourceBy:key == NSRightArrowFunctionKey ? 1 : -1]) {
                break;
            }
            [super keyDown:event];
            break;
        }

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

        case ' ':  // Space - toggle play/pause (consistent with foobar2000 convention), the delegate's to do
        {
            // With no delegate, the key isn't the view's, repeats included.
            if (!_delegate) {
                [super keyDown:event];
                break;
            }
            if (event.isARepeat) break;  // Holding the key must not flip it back and forth
            [_delegate playlistViewRequestsPlayPause:self];
            break;
        }

        case '\r':  // Return - execute default action on focused track
        case NSEnterCharacter:  // Keypad Enter
            if (event.isARepeat) break;  // Holding the key must not restart the track
            // W16, K14: Option alone of the four modifiers goes to the delegate first (Show in Browser with Browsing on);
            // its NO is the Return below, as every modifier always was.
            if ((modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption |
                              NSEventModifierFlagControl)) == NSEventModifierFlagOption &&
                [_delegate playlistView:self
                    handleReturnWithModifiers:(modifiers & NSEventModifierFlagDeviceIndependentFlagsMask)
                                   focusIndex:_selection.focusIndex]) {
                break;
            }
            if (_selection.focusIndex >= 0) {
                NSInteger row = [self rowForPlaylistIndex:_selection.focusIndex];
                if (row >= 0) {
                    [_delegate playlistView:self activateIndex:_selection.focusIndex];
                }
            }
            break;

        case NSDeleteCharacter:
        case NSBackspaceCharacter:
        case NSDeleteFunctionKey:  // Forward delete
            if ([_delegate playlistView:self handlesDeleteKey:event]) break;  // S43, K1: the Browser gives up no track
            [_delegate playlistView:self removeIndices:_selectedIndices];
            break;

        default:
            if (hasCmd && (key == 'a' || key == 'A')) {
                [self selectAll];
            } else if (!hasCmd && (key == 'q' || key == 'Q')) {
                // Q: queue all selected tracks, once per press. A repeat stops
                // here instead of going up the responder chain.
                if (!event.isARepeat && _selectedIndices.count > 0) {
                    [_delegate playlistView:self queueIndices:[_selectedIndices copy]];
                }
            } else {
                [super keyDown:event];
            }
            break;
    }
}

// S49: Up on the first track, where the delegate has a search field above the list.
- (BOOL)upGoesToField:(NSEvent *)event {
    SourceKey key;
    key.held = event.isARepeat;
    key.modified = (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift |
                                           NSEventModifierFlagOption | NSEventModifierFlagControl)) != 0;
    return _displayStyle != simplaylist::kDisplayStyleGrid && upGoesToField(key, (long)_selection.focusIndex) &&
           [_delegate respondsToSelector:@selector(playlistViewMovesUpToField:)] && [_delegate playlistViewMovesUpToField:self];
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

// Whether Option is down now: a drop of this process's drag copies with it and moves without. The probe build's
// list-operations trial holds it for the drops it drives (-probeSetOptionHeld:).
- (BOOL)optionKeyHeld {
#if SIMPLAYLIST_PROBE
    if (_probeOptionHeld >= 0) return _probeOptionHeld == 1;
#endif
    return ([NSEvent modifierFlags] & NSEventModifierFlagOption) != 0;
}

// Whether a Move from source's drag copies here: from another playlist, with either one giving up no track to a Move or
// taking none by it (S43, K1), as -[PlaylistCommands receiveCapture:atInsertionIndex:move:] decides again at the drop.
// Inside one playlist a Move reorders. The delegate is asked once while the drag is over the view, not at every move.
- (BOOL)moveCopiesFrom:(SimPlaylistView *)source {
    NSString *from = source.currentDragToken;
    if (from && [from isEqualToString:_playlistToken]) return NO;
    if (source.dragFromProtected) return YES;
    if (_movesAsCopies < 0) _movesAsCopies = [_delegate playlistViewTakesMovesAsCopies:self] ? 1 : 0;
    return _movesAsCopies == 1;
}

// Shared operation resolution for draggingEntered/draggingUpdated.
- (NSDragOperation)dragOperationForInfo:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    id source = [sender draggingSource];
    BOOL isSimPlaylistSource = [source isKindOfClass:[SimPlaylistView class]];

    if (isSimPlaylistSource && ((SimPlaylistView *)source).currentDragSnapshot) {
        // Option key = copy, otherwise move, but for a move that copies (S43, K1)
        if ([self optionKeyHeld] || [self moveCopiesFrom:(SimPlaylistView *)source]) return NSDragOperationCopy;
        return NSDragOperationMove;
    } else if (isSimPlaylistSource || [pb.types containsObject:SimPlaylistPasteboardType]) {
        // No snapshot: such a drop can only copy
        return NSDragOperationCopy;
    } else if ([pb.types containsObject:jl_pb::kEntities]) {
        // Another component's entity list, from its type alone: no data is read while the drag moves
        return NSDragOperationCopy;
    } else if ([pb.types containsObject:Fb2kLocationsPasteboardType] ||
               [pb.types containsObject:Fb2kLocationPasteboardType] ||
               [pb.types containsObject:NSPasteboardTypeFileURL]) {
        return NSDragOperationCopy;
    } else if ([pb.types containsObject:NSPasteboardTypeURL]) {
        // Web URLs (e.g., from Cloud Browser)
        return NSDragOperationCopy;
    } else if ([pb.types containsObject:NSPasteboardTypeString]) {
        // Plain text - check if it looks like a URL, as a drop does
        NSString *str = [pb stringForType:NSPasteboardTypeString];
        if ([SimPlaylistDropPayload isSupportedURLString:str]) {
            return NSDragOperationCopy;
        }
    }
    return NSDragOperationNone;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    _movesAsCopies = -1;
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
    if (_displayStyle == simplaylist::kDisplayStyleGrid) { [self grid_invalidateDropIndicatorAtRow:row]; return; }
    if (row < 0) return;
    [self setNeedsDisplayInRect:jl::cg([self listGeometry].dropMarkArea(row))];
}

// Where the mouse is over the rows as they are now.
- (NSInteger)dropRowForInfo:(id<NSDraggingInfo>)sender {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_dropRowForInfo:sender];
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

// The drop as SimPlaylistDropPayload reads it, from the pasteboard and from the source view when the drag began in a view
// of this process, given to the delegate with where it goes in the playlist (-1 for the end). The delegate prints the
// read's console lines.
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    [self edit_userLeft];
    // A correction during the drag renumbers every row, and this can come before the next
    // -draggingUpdated: has looked.
    _dropTargetRow = [self dropRowForInfo:sender];

    // Drag data is stored on the source view to avoid pasteboard type conflicts with Finder
    SimPlaylistView *sourceView = nil;
    if ([[sender draggingSource] isKindOfClass:[SimPlaylistView class]]) {
        sourceView = (SimPlaylistView *)[sender draggingSource];
    }
    id snapshot = sourceView.currentDragSnapshot;
    // Option key = copy, otherwise move (same check as draggingUpdated)
    SimPlaylistDropPayload *drop = [SimPlaylistDropPayload payloadFromPasteboard:[sender draggingPasteboard]
                                                                    localCapture:snapshot
                                                                   localDragData:sourceView.currentDragData
                                                                      optionHeld:snapshot ? [self optionKeyHeld] : NO];
    if (drop) {
        [_delegate playlistView:self didReceiveDrop:drop atInsertionIndex:[self insertionPlaylistIndexForDropRow:_dropTargetRow]];
    }

    _dropTargetRow = -1;
    [self setNeedsDisplay:YES];
    return drop && drop.kind != SimPlaylistDropKindRefused;
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)sender {
    _dropTargetRow = -1;
    [self setNeedsDisplay:YES];
}

@end

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistView (OpenPathProbe)

- (void)probeRowsInRect:(NSRect)rect first:(NSInteger *)outFirst last:(NSInteger *)outLast {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) { [self grid_probeRowsInRect:rect first:outFirst last:outLast]; return; }
    const simplaylist::RowSpan rows = [self listGeometry].rowsIn(NSMinY(rect), NSMaxY(rect));
    *outFirst = rows.first;
    *outLast = rows.last;
}

- (NSInteger)probeGroupCount {
    return (NSInteger)[_layout detectedPartOfGroupRange:NSMakeRange(0, self.groupStarts.count)].length;
}

- (BOOL)probeEstimatedGroupInView {
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return [self grid_probeEstimatedTileInView];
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

- (NSInteger)probeEchoIndex {
    return self.echoIndex;
}

- (void)probeSetEchoIndex:(NSInteger)index {
    self.echoIndex = index;
}

- (void)probeSetArtScale:(CGFloat)scale {
    self.probeArtScale = scale;
}

- (uint64_t)probeLayoutGeneration {
    return self.layoutGeneration;
}

- (NSInteger)probeRowsColumnsDrawn {
    return _displayStyle == simplaylist::kDisplayStyleRows ? [self rows_probeColumnsDrawn] : -1;
}

- (NSInteger)probeDisplayStyle {
    return self.displayStyle;
}

- (BOOL)probeIsRowPadding:(NSInteger)row {
    return [self isRowPaddingRow:row];
}

- (RowDecoration *)probeRowDecorationAt:(NSInteger)playlistIndex {
    return [_dataSource playlistView:self rowDecorationForIndex:playlistIndex];
}

- (GroupDecoration *)probeGroupDecorationAt:(NSInteger)groupIndex {
    return [_dataSource playlistView:self groupDecorationForGroup:groupIndex];
}

- (NSRect)spl_probeIconSlotForRow:(NSInteger)row {
    if (_decorationGutterWidth <= 0 || [self playlistIndexForRow:row] < 0) return NSZeroRect;
    if (_displayStyle == simplaylist::kDisplayStyleRows) return [self rows_spl_probeIconSlotForRow:row];
    if (_displayStyle == simplaylist::kDisplayStyleGrid) return NSZeroRect;
    // -drawSparseTrackRow:'s gutter column, right of the group column, the row's full height.
    return jl::cg([self listGeometry].iconSlot(jl::rect([self rectForRow:row])));
}

- (NSUInteger)probeStatusWheelScrolls {
    return _probeStatusWheelCount;
}

- (void)probeSetOptionHeld:(BOOL)held {
    _probeOptionHeld = held ? 1 : 0;
}

- (SimPlaylistDragStart *)probeBeginDrag:(NSIndexSet *)indices {
    // -mouseDragged:'s order past its threshold: the links told, dragging, the held click dropped, and no drag with nothing
    // selected.
    [self links_dragBegan];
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
    if (_displayStyle == simplaylist::kDisplayStyleRows) { [self rows_probeEachArtRectInView:visit]; return; }
    if (_displayStyle == simplaylist::kDisplayStyleGrid) { [self grid_probeEachArtRectInView:visit]; return; }
    if (_groupColumnWidth <= 0 || _layout.groupStarts.count == 0 || [self rowCount] == 0) return;
    const NSRect visible = [self visibleRect];
    if (NSIsEmptyRect(visible)) return;
    const NSRange groups = [_layout detectedPartOfGroupRange:[self groupRangeFromY:NSMinY(visible) toY:NSMaxY(visible)]];
    for (NSUInteger g = groups.location; g < NSMaxRange(groups) && g < _layout.groupStarts.count; g++) {
        visit((NSInteger)g, jl::cg([self listGeometry].artPlace((int64_t)g).art));
    }
}

- (NSRect)probeShownRectOfDrawnArt:(NSRect)rect {
    if (_displayStyle == simplaylist::kDisplayStyleRows) return [self rows_probeShownRectOfDrawnArt:rect];
    return rect;
}

- (NSInteger)probeGridColumns {
    return _displayStyle == simplaylist::kDisplayStyleGrid ? [self grid_probeColumns] : 0;
}

- (NSRect)probeGridTileRect:(NSInteger)group {
    return _displayStyle == simplaylist::kDisplayStyleGrid ? [self grid_probeTileRect:group] : NSZeroRect;
}

- (BOOL)probeGridArtWanted:(NSInteger *)outWanted visible:(NSInteger *)outVisible bytes:(uint64_t *)outBytes {
    if (_displayStyle != simplaylist::kDisplayStyleGrid) return NO;
    return [self grid_probeArtWanted:outWanted visible:outVisible bytes:outBytes];
}

- (BOOL)probeGridToggleGroupAt:(NSInteger)playlistIndex {
    return _displayStyle == simplaylist::kDisplayStyleGrid && [self grid_probeToggleGroupAt:playlistIndex];
}

- (NSInteger)probeGridOpenStart {
    return _grid.openStart;
}

- (NSInteger)probeGridGroupStartBeside:(NSInteger)playlistIndex {
    return _displayStyle == simplaylist::kDisplayStyleGrid ? [self grid_probeGroupStartBeside:playlistIndex] : -1;
}

@end
#endif  // SIMPLAYLIST_PROBE
