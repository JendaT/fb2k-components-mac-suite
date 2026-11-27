//
//  SVPlaylistPageViewController.mm
//  foo_jl_shellvanced_mac
//

#import "SVPlaylistPageViewController.h"
#include <initializer_list>
#include <string>
#include <unordered_map>
#include <vector>
#include "../fb2k_sdk.h"
#include "../../../../shared/UpNext.h"   // after the SDK include
#include "../Core/ShellCore.h"
#include "../Core/PlaylistPageCore.h"
#include "../Integration/ShellPlaylists.h"
#import "SVCoverMosaic.h"

static const CGFloat kCoverSize = 200.0;
static const CGFloat kPad = 24.0;
static const CGFloat kHeaderHeight = kCoverSize + 2 * kPad;
static const CGFloat kRowHeight = 52.0;
static const CGFloat kThumbSize = 40.0;
static const CGFloat kPlayButtonSize = 48.0;
static const CGFloat kAlbumColumnMinWidth = 600.0;   // table narrower than this: Album column hidden
static const t_size kInlineDurationLimit = 2000;     // above this the total is summed off the main thread

static NSString *const kColNum   = @"num";
static NSString *const kColTitle = @"title";
static NSString *const kColAlbum = @"album";
static NSString *const kColTime  = @"time";

static NSString *const kEmptyText = @"This playlist is empty — drag tracks here or use Add to playlist";

static NSImage *SVSymbol(NSString *name, CGFloat points, NSFontWeight weight, NSString *desc) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:desc];
    if (!img) return nil;
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:points weight:weight];
    return [img imageWithSymbolConfiguration:cfg] ?: img;
}

// Read at play time: SimPlaylist's "double-click keeps the queue" setting (default on).
static bool SVPreserveQueueSetting() {
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid())
            return store->getConfigInt("foo_simplaylist_mac.doubleclick_preserves_queue", 1) != 0;
    } catch (...) {}
    return true;
}

#pragma mark - Small views

// Rounded square with a placeholder symbol behind the image (header mosaic, row thumbnails).
@interface SVPlaylistCoverView : NSView
@property (nonatomic, strong, nullable) NSImage *image;
- (instancetype)initWithCornerRadius:(CGFloat)radius symbolSize:(CGFloat)symbolSize shadow:(BOOL)shadow;
@end

@interface SVPlaylistCoverPlate : NSView
@end

@implementation SVPlaylistCoverPlate
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self.layer.backgroundColor = [[NSColor labelColor] colorWithAlphaComponent:0.08].CGColor;
    }];
}
@end

@implementation SVPlaylistCoverView {
    SVPlaylistCoverPlate *_plate;
    NSImageView *_placeholder;
    NSImageView *_imageView;
    CGFloat _radius;
    BOOL _shadow;
}

- (instancetype)initWithCornerRadius:(CGFloat)radius symbolSize:(CGFloat)symbolSize shadow:(BOOL)shadow {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _radius = radius;
        _shadow = shadow;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.wantsLayer = YES;

        _plate = [[SVPlaylistCoverPlate alloc] initWithFrame:NSZeroRect];
        _plate.wantsLayer = YES;
        _plate.layer.cornerRadius = radius;
        _plate.layer.masksToBounds = YES;
        _plate.translatesAutoresizingMaskIntoConstraints = NO;

        _placeholder = [NSImageView imageViewWithImage:SVSymbol(@"music.note.list", symbolSize, NSFontWeightRegular, nil)];
        _placeholder.contentTintColor = [NSColor tertiaryLabelColor];
        _placeholder.translatesAutoresizingMaskIntoConstraints = NO;

        _imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        _imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _imageView.translatesAutoresizingMaskIntoConstraints = NO;

        [self addSubview:_plate];
        [_plate addSubview:_placeholder];
        [_plate addSubview:_imageView];
        [NSLayoutConstraint activateConstraints:@[
            [_plate.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_plate.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [_plate.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_plate.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [_placeholder.centerXAnchor constraintEqualToAnchor:_plate.centerXAnchor],
            [_placeholder.centerYAnchor constraintEqualToAnchor:_plate.centerYAnchor],
            [_imageView.leadingAnchor constraintEqualToAnchor:_plate.leadingAnchor],
            [_imageView.trailingAnchor constraintEqualToAnchor:_plate.trailingAnchor],
            [_imageView.topAnchor constraintEqualToAnchor:_plate.topAnchor],
            [_imageView.bottomAnchor constraintEqualToAnchor:_plate.bottomAnchor],
        ]];
        if (shadow) {
            self.layer.shadowColor = [NSColor blackColor].CGColor;
            self.layer.shadowOpacity = 0.28f;
            self.layer.shadowRadius = 14;
            self.layer.shadowOffset = CGSizeMake(0, -5);
        }
    }
    return self;
}

- (void)layout {
    [super layout];
    if (_shadow) {
        CGPathRef path = CGPathCreateWithRoundedRect(self.bounds, _radius, _radius, nullptr);
        self.layer.shadowPath = path;
        CGPathRelease(path);
    }
}

- (NSImage *)image { return _imageView.image; }
- (void)setImage:(NSImage *)image {
    _imageView.image = image;
    _placeholder.hidden = image != nil;
}
@end

// Round accent Play button: white play glyph on a controlAccentColor circle.
@interface SVPlaylistPlayButton : NSButton
@end

@implementation SVPlaylistPlayButton {
    NSTrackingArea *_tracking;
    BOOL _hovered;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.bordered = NO;
        self.title = @"";
        self.buttonType = NSButtonTypeMomentaryChange;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.toolTip = @"Play";
        self.accessibilityLabel = @"Play";
    }
    return self;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                               owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)mouseEntered:(NSEvent *)event { _hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event  { _hovered = NO;  self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirtyRect {
    NSColor *fill = [NSColor controlAccentColor];
    if (!self.enabled) fill = [fill colorWithAlphaComponent:0.35];
    else if (self.cell.isHighlighted) fill = [fill shadowWithLevel:0.18] ?: fill;
    else if (_hovered) fill = [fill highlightWithLevel:0.12] ?: fill;
    [fill setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(self.bounds, 0.5, 0.5)] fill];

    NSImage *glyph = SVSymbol(@"play.fill", 19, NSFontWeightSemibold, nil);
    if (!glyph) return;
    NSSize gs = glyph.size;
    NSRect gr = NSMakeRect(NSMidX(self.bounds) - gs.width / 2 + 1.5,   // optical centre of a triangle
                           NSMidY(self.bounds) - gs.height / 2, gs.width, gs.height);
    NSColor *tint = [NSColor colorWithWhite:1 alpha:self.enabled ? 1 : 0.7];
    NSImage *tinted = [NSImage imageWithSize:gs flipped:NO drawingHandler:^BOOL(NSRect dst) {
        [glyph drawInRect:dst];
        [tint set];
        NSRectFillUsingOperation(dst, NSCompositingOperationSourceAtop);
        return YES;
    }];
    [tinted drawInRect:gr];
}
@end

// Borderless SF Symbol button: secondary tint, primary on hover.
@interface SVPlaylistIconButton : NSButton
+ (instancetype)buttonWithSymbol:(NSString *)symbol label:(NSString *)label target:(id)target action:(SEL)action;
@end

@implementation SVPlaylistIconButton {
    NSTrackingArea *_tracking;
}
+ (instancetype)buttonWithSymbol:(NSString *)symbol label:(NSString *)label target:(id)target action:(SEL)action {
    SVPlaylistIconButton *b = [[self alloc] initWithFrame:NSZeroRect];
    b.bordered = NO;
    b.buttonType = NSButtonTypeMomentaryChange;
    b.image = SVSymbol(symbol, 20, NSFontWeightRegular, label);
    b.imagePosition = NSImageOnly;
    b.contentTintColor = [NSColor secondaryLabelColor];
    b.target = target;
    b.action = action;
    b.toolTip = label;
    b.accessibilityLabel = label;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    return b;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                               owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)mouseEntered:(NSEvent *)event { if (self.enabled) self.contentTintColor = [NSColor labelColor]; }
- (void)mouseExited:(NSEvent *)event  { self.contentTintColor = [NSColor secondaryLabelColor]; }
@end

// "#" column: index, ▶ while the row is hovered, speaker for the playing row.
@interface SVPlaylistIndexCell : NSTableCellView
@property (nonatomic, readonly) NSButton *playButton;
@property (nonatomic) BOOL rowHovered;
@property (nonatomic) BOOL playing;
@end

@implementation SVPlaylistIndexCell {
    NSImageView *_speaker;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSTextField *label = [NSTextField labelWithString:@""];
        label.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
        label.textColor = [NSColor secondaryLabelColor];
        label.alignment = NSTextAlignmentRight;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        self.textField = label;

        _playButton = [[NSButton alloc] initWithFrame:NSZeroRect];
        _playButton.bordered = NO;
        _playButton.buttonType = NSButtonTypeMomentaryChange;
        _playButton.image = SVSymbol(@"play.fill", 12, NSFontWeightRegular, @"Play");
        _playButton.imagePosition = NSImageOnly;
        _playButton.contentTintColor = [NSColor labelColor];
        _playButton.toolTip = @"Play";
        _playButton.translatesAutoresizingMaskIntoConstraints = NO;

        _speaker = [NSImageView imageViewWithImage:SVSymbol(@"speaker.wave.2.fill", 13, NSFontWeightRegular, @"Playing")];
        _speaker.contentTintColor = [NSColor controlAccentColor];
        _speaker.translatesAutoresizingMaskIntoConstraints = NO;

        for (NSView *v in @[label, _playButton, _speaker]) [self addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
            [label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_playButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
            [_playButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_playButton.widthAnchor constraintEqualToConstant:24],
            [_playButton.heightAnchor constraintEqualToConstant:24],
            [_speaker.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
            [_speaker.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
        [self updateState];
    }
    return self;
}
- (void)setRowHovered:(BOOL)rowHovered { if (_rowHovered != rowHovered) { _rowHovered = rowHovered; [self updateState]; } }
- (void)setPlaying:(BOOL)playing { if (_playing != playing) { _playing = playing; [self updateState]; } }
- (void)updateState {
    self.textField.hidden = _rowHovered || _playing;
    _playButton.hidden = !_rowHovered;
    _speaker.hidden = !_playing || _rowHovered;
}
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    [super setBackgroundStyle:style];
    const BOOL emphasized = style == NSBackgroundStyleEmphasized;
    _speaker.contentTintColor = emphasized ? [NSColor alternateSelectedControlTextColor] : [NSColor controlAccentColor];
    _playButton.contentTintColor = emphasized ? [NSColor alternateSelectedControlTextColor] : [NSColor labelColor];
}
@end

// "Title" column: 40 pt rounded thumbnail, title over artist.
@interface SVPlaylistTrackCell : NSTableCellView
@property (nonatomic, readonly) SVPlaylistCoverView *thumb;
@property (nonatomic, readonly) NSTextField *artistField;
@property (nonatomic) uintptr_t handleKey;   // guards async thumbnails against cell reuse
@property (nonatomic) BOOL playing;
@end

@implementation SVPlaylistTrackCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _thumb = [[SVPlaylistCoverView alloc] initWithCornerRadius:4 symbolSize:14 shadow:NO];

        NSTextField *title = [NSTextField labelWithString:@""];
        title.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        title.lineBreakMode = NSLineBreakByTruncatingTail;
        title.translatesAutoresizingMaskIntoConstraints = NO;
        [title setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.textField = title;

        _artistField = [NSTextField labelWithString:@""];
        _artistField.font = [NSFont systemFontOfSize:12];
        _artistField.textColor = [NSColor secondaryLabelColor];
        _artistField.lineBreakMode = NSLineBreakByTruncatingTail;
        _artistField.translatesAutoresizingMaskIntoConstraints = NO;
        [_artistField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

        for (NSView *v in @[_thumb, title, _artistField]) [self addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [_thumb.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [_thumb.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_thumb.widthAnchor constraintEqualToConstant:kThumbSize],
            [_thumb.heightAnchor constraintEqualToConstant:kThumbSize],
            [title.leadingAnchor constraintEqualToAnchor:_thumb.trailingAnchor constant:12],
            [title.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4],
            [title.bottomAnchor constraintEqualToAnchor:self.centerYAnchor constant:1],
            [_artistField.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
            [_artistField.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4],
            [_artistField.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:2],
        ]];
        [self updateTitleColor];
    }
    return self;
}
- (void)setPlaying:(BOOL)playing { _playing = playing; [self updateTitleColor]; }
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    [super setBackgroundStyle:style];
    [self updateTitleColor];
}
- (void)updateTitleColor {
    if (self.backgroundStyle == NSBackgroundStyleEmphasized) {
        self.textField.textColor = [NSColor alternateSelectedControlTextColor];
        _artistField.textColor = [[NSColor alternateSelectedControlTextColor] colorWithAlphaComponent:0.75];
    } else {
        self.textField.textColor = _playing ? [NSColor controlAccentColor] : [NSColor labelColor];
        _artistField.textColor = [NSColor secondaryLabelColor];
    }
}
@end

// Full-width rounded hover tint; selection drawn rounded, merged across adjacent selected rows.
@interface SVPlaylistRowView : NSTableRowView
@property (nonatomic) BOOL hovered;
@end

@implementation SVPlaylistRowView
- (void)setHovered:(BOOL)hovered {
    if (_hovered == hovered) return;
    _hovered = hovered;
    self.needsDisplay = YES;
    for (NSView *v in self.subviews)
        if ([v isKindOfClass:[SVPlaylistIndexCell class]]) ((SVPlaylistIndexCell *)v).rowHovered = hovered;
}
- (void)drawBackgroundInRect:(NSRect)dirtyRect {
    [super drawBackgroundInRect:dirtyRect];
    if (!_hovered || self.selected) return;
    [[[NSColor labelColor] colorWithAlphaComponent:0.06] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0, 1) xRadius:6 yRadius:6] fill];
}
- (void)drawSelectionInRect:(NSRect)dirtyRect {
    NSColor *c = self.emphasized ? [NSColor selectedContentBackgroundColor] : [NSColor unemphasizedSelectedContentBackgroundColor];
    [c setFill];
    NSRect r = self.bounds;
    const CGFloat top = self.previousRowSelected ? 0 : 1, bottom = self.nextRowSelected ? 0 : 1;
    r.origin.y += top;
    r.size.height -= top + bottom;
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:6 yRadius:6] fill];
    // Square off the edges shared with a selected neighbour (row views are flipped: y=0 is the top).
    if (self.previousRowSelected) NSRectFill(NSMakeRect(r.origin.x, r.origin.y, r.size.width, r.size.height / 2));
    if (self.nextRowSelected) NSRectFill(NSMakeRect(r.origin.x, NSMidY(r), r.size.width, r.size.height / 2));
}
@end

// Table that forwards plain key presses (Return, Q) to the page and tracks the hovered row.
@interface SVPlaylistTrackTable : NSTableView
@property (nonatomic, copy, nullable) BOOL (^keyHandler)(NSEvent *event);
@property (nonatomic, copy, nullable) void (^hoverHandler)(NSInteger oldRow, NSInteger newRow);
@property (nonatomic, readonly) NSInteger hoveredRow;
- (void)updateHoverFromMouse;
@end

@implementation SVPlaylistTrackTable {
    NSTrackingArea *_hoverTracking;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) _hoveredRow = -1;
    return self;
}
- (void)keyDown:(NSEvent *)event {
    if (self.keyHandler && self.keyHandler(event)) return;
    [super keyDown:event];   // Space included: passed up to the shell / PlayVanced
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_hoverTracking) [self removeTrackingArea:_hoverTracking];
    _hoverTracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                  options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                                          NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                                    owner:self userInfo:nil];
    [self addTrackingArea:_hoverTracking];
}
- (void)setHovered:(NSInteger)row {
    if (row == _hoveredRow) return;
    NSInteger old = _hoveredRow;
    _hoveredRow = row;
    if (self.hoverHandler) self.hoverHandler(old, row);
}
- (void)hoverAtWindowPoint:(NSPoint)p {
    NSPoint local = [self convertPoint:p fromView:nil];
    [self setHovered:NSPointInRect(local, self.visibleRect) ? [self rowAtPoint:local] : -1];
}
- (void)mouseMoved:(NSEvent *)event   { [super mouseMoved:event]; [self hoverAtWindowPoint:event.locationInWindow]; }
- (void)mouseEntered:(NSEvent *)event { [super mouseEntered:event]; [self hoverAtWindowPoint:event.locationInWindow]; }
- (void)mouseExited:(NSEvent *)event  { [super mouseExited:event]; [self setHovered:-1]; }
- (void)updateHoverFromMouse {
    if (!self.window) { [self setHovered:-1]; return; }
    [self hoverAtWindowPoint:self.window.mouseLocationOutsideOfEventStream];
}
@end

#pragma mark - Controller

// Per-row strings, formatted when the row is first displayed.
struct SVRowText {
    NSString *title = nil;   // nil = not formatted yet
    NSString *artist = nil;
    NSString *album = nil;
    NSString *length = nil;
};

@interface SVPlaylistPageViewController () <NSTableViewDataSource, NSTableViewDelegate>
- (void)sv_itemsChangedInPlaylist:(t_size)playlist structural:(BOOL)structural;
- (void)sv_playlistsChanged;
- (void)sv_playlistRenamed:(t_size)index to:(NSString *)name;
- (void)sv_playingTrackChanged:(metadb_handle_ptr)track;
- (void)sv_dropObservers;
@end

namespace {

bool g_pageShutDown = false;
NSHashTable<SVPlaylistPageViewController *> *g_livePages = nil;   // weak; for on_quit

// Forwards changes to the page (playlist callbacks run on the main thread).
class SVPlaylistPageObserver : public playlist_callback_impl_base {
public:
    explicit SVPlaylistPageObserver(SVPlaylistPageViewController *owner)
        : playlist_callback_impl_base(flag_on_items_added | flag_on_items_removed | flag_on_items_reordered |
                                      flag_on_items_modified | flag_on_items_replaced |
                                      flag_on_playlist_created | flag_on_playlists_reorder |
                                      flag_on_playlists_removed | flag_on_playlist_renamed),
          m_owner(owner) {}

    void on_items_added(t_size p, t_size, metadb_handle_list_cref, const bit_array&) override { items(p, YES); }
    void on_items_removed(t_size p, const bit_array&, t_size, t_size) override { items(p, YES); }
    void on_items_reordered(t_size p, const t_size*, t_size) override { items(p, YES); }
    void on_items_replaced(t_size p, const bit_array&, const pfc::list_base_const_t<t_on_items_replaced_entry>&) override { items(p, YES); }
    void on_items_modified(t_size p, const bit_array&) override { items(p, NO); }

    void on_playlist_created(t_size, const char*, t_size) override { [m_owner sv_playlistsChanged]; }
    void on_playlists_reorder(const t_size*, t_size) override { [m_owner sv_playlistsChanged]; }
    void on_playlists_removed(const bit_array&, t_size, t_size) override { [m_owner sv_playlistsChanged]; }
    void on_playlist_renamed(t_size index, const char* name, t_size len) override {
        [m_owner sv_playlistRenamed:index to:SVToNS(std::string(name, strnlen(name, len)))];
    }

private:
    void items(t_size p, BOOL structural) { [m_owner sv_itemsChangedInPlaylist:p structural:structural]; }
    __weak SVPlaylistPageViewController *m_owner;
};

class SVPlaylistPagePlayObserver : public play_callback_impl_base {
public:
    explicit SVPlaylistPagePlayObserver(SVPlaylistPageViewController *owner)
        : play_callback_impl_base(flag_on_playback_new_track | flag_on_playback_stop), m_owner(owner) {}

    void on_playback_new_track(metadb_handle_ptr track) override { [m_owner sv_playingTrackChanged:track]; }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        if (reason != play_control::stop_reason_starting_another) [m_owner sv_playingTrackChanged:metadb_handle_ptr()];
    }

private:
    __weak SVPlaylistPageViewController *m_owner;
};

// Unregisters the pages' callbacks while foobar's services still exist (mirrors SVPlaylistCallbacksShutdown).
class sv_playlist_page_initquit : public initquit {
public:
    void on_quit() override {
        g_pageShutDown = true;
        for (SVPlaylistPageViewController *page in g_livePages.allObjects) [page sv_dropObservers];
    }
};
FB2K_SERVICE_FACTORY(sv_playlist_page_initquit);

} // namespace

@implementation SVPlaylistPageViewController {
    // Header
    SVPlaylistCoverView *_cover;
    NSTextField *_captionLabel;
    NSTextField *_titleLabel;
    NSTextField *_metaLabel;
    SVPlaylistPlayButton *_playButton;
    SVPlaylistIconButton *_shuffleButton;
    SVPlaylistIconButton *_moreButton;
    SVPlaylistIconButton *_filterButton;

    // Table
    SVPlaylistTrackTable *_table;
    NSScrollView *_scroll;
    NSTableColumn *_albumColumn;
    NSTextField *_emptyLabel;

    // Data
    NSString *_playlistName;
    t_size _index;                       // current index of the shown playlist (kept current on every structure event)
    metadb_handle_list _handles;         // snapshot of the playlist; row == playlist item index
    std::vector<uintptr_t> _ptrs;        // same handles as raw pointers (selection / playing lookups)
    std::vector<SVRowText> _rows;        // lazy per-row strings
    titleformat_object::ptr _rowScript;
    double _totalSeconds;
    BOOL _totalKnown;
    NSUInteger _durationToken;
    NSUInteger _mosaicToken;
    metadb_handle_ptr _playingHandle;
    NSInteger _playingRow;

    // Live updates
    BOOL _reloadScheduled, _pendingStructural, _pendingData, _pendingRemoved;
    SVPlaylistPageObserver *_playlistObserver;
    SVPlaylistPagePlayObserver *_playObserver;
}

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    if ((self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil])) {
        _index = pfc_infinite;
        _playingRow = -1;
        if (!g_livePages) g_livePages = [NSHashTable weakObjectsHashTable];
        [g_livePages addObject:self];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self sv_dropObservers];
}

- (NSString *)playlistName { return _playlistName; }
- (NSTableView *)tableView { [self view]; return _table; }

- (void)focusFilter {
    // Task 5: in-page filter.
}

#pragma mark Observers

- (void)ensureObservers {
    if (g_pageShutDown) return;
    try {
        if (!_playlistObserver) _playlistObserver = new SVPlaylistPageObserver(self);
        if (!_playObserver) {
            _playObserver = new SVPlaylistPagePlayObserver(self);
            metadb_handle_ptr now;
            if (playback_control::get()->get_now_playing(now)) _playingHandle = now;
        }
    } catch (...) {
        console::info("[ShellVanced] failed to register playlist page callbacks");
    }
}

- (void)sv_dropObservers {
    // After on_quit the pointers are already gone; never touch the managers again.
    delete _playlistObserver;
    _playlistObserver = nullptr;
    delete _playObserver;
    _playObserver = nullptr;
}

#pragma mark View

- (void)loadView {
    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 760, 560)];
    root.material = NSVisualEffectMaterialSidebar;           // same backdrop as the album page
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateFollowsWindowActiveState;
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.view = root;

    // --- Header
    NSView *header = [[NSView alloc] initWithFrame:NSZeroRect];
    header.translatesAutoresizingMaskIntoConstraints = NO;

    _cover = [[SVPlaylistCoverView alloc] initWithCornerRadius:8 symbolSize:64 shadow:YES];
    _cover.accessibilityLabel = @"Playlist cover";

    _captionLabel = [NSTextField labelWithString:@"Playlist"];
    _captionLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    _captionLabel.textColor = [NSColor secondaryLabelColor];
    _captionLabel.translatesAutoresizingMaskIntoConstraints = NO;

    _titleLabel = [NSTextField labelWithString:@""];
    _titleLabel.font = [NSFont systemFontOfSize:40 weight:NSFontWeightBold];
    _titleLabel.textColor = [NSColor labelColor];
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.maximumNumberOfLines = 1;
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];

    _metaLabel = [NSTextField labelWithString:@""];
    _metaLabel.font = [NSFont systemFontOfSize:13];
    _metaLabel.textColor = [NSColor secondaryLabelColor];
    _metaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_metaLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

    _playButton = [[SVPlaylistPlayButton alloc] initWithFrame:NSZeroRect];
    _playButton.target = self;
    _playButton.action = @selector(playClicked:);

    _shuffleButton = [SVPlaylistIconButton buttonWithSymbol:@"shuffle" label:@"Shuffle" target:self action:@selector(shuffleClicked:)];
    _moreButton = [SVPlaylistIconButton buttonWithSymbol:@"ellipsis" label:@"More" target:self action:@selector(moreClicked:)];
    _filterButton = [SVPlaylistIconButton buttonWithSymbol:@"magnifyingglass" label:@"Filter" target:self action:@selector(filterClicked:)];

    for (NSView *v in @[_cover, _captionLabel, _titleLabel, _metaLabel, _playButton, _shuffleButton, _moreButton, _filterButton])
        [header addSubview:v];
    [root addSubview:header];

    // --- Track table
    _table = [[SVPlaylistTrackTable alloc] initWithFrame:NSZeroRect];
    _table.style = NSTableViewStyleFullWidth;
    _table.backgroundColor = [NSColor clearColor];
    _table.gridStyleMask = NSTableViewGridNone;
    _table.rowHeight = kRowHeight;
    _table.intercellSpacing = NSMakeSize(8, 0);
    _table.allowsMultipleSelection = YES;
    _table.allowsEmptySelection = YES;
    _table.allowsColumnReordering = NO;
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(rowDoubleClicked:);
    _table.accessibilityLabel = @"Tracks";

    struct Col { NSString *ident; NSString *title; CGFloat min, max, width; NSTextAlignment align; };
    const Col cols[] = {
        {kColNum,   @"#",     40,  40,   40,  NSTextAlignmentRight},
        {kColTitle, @"Title", 160, 4000, 360, NSTextAlignmentLeft},
        {kColAlbum, @"Album", 120, 4000, 240, NSTextAlignmentLeft},
        {kColTime,  nil,      64,  64,   64,  NSTextAlignmentRight},
    };
    NSDictionary *headerAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
    };
    for (const Col &c : cols) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:c.ident];
        col.minWidth = c.min;
        col.maxWidth = c.max;
        col.width = c.width;
        col.resizingMask = (c.max > 1000) ? NSTableColumnAutoresizingMask : NSTableColumnNoResizing;
        col.sortDescriptorPrototype = nil;
        col.headerCell.alignment = c.align;
        if (c.title) {
            col.title = c.title;
            col.headerCell.attributedStringValue = [[NSAttributedString alloc] initWithString:c.title attributes:headerAttrs];
        } else {   // ⏱: clock glyph
            NSTextAttachment *clock = [[NSTextAttachment alloc] init];
            NSImage *glyph = SVSymbol(@"clock", 11, NSFontWeightMedium, @"Duration");
            clock.image = glyph;
            if (glyph) clock.bounds = NSMakeRect(0, -1.5, glyph.size.width, glyph.size.height);
            NSMutableAttributedString *s = [[NSAttributedString attributedStringWithAttachment:clock] mutableCopy];
            [s addAttributes:headerAttrs range:NSMakeRange(0, s.length)];
            col.headerCell.attributedStringValue = s;
            col.headerToolTip = @"Duration";
        }
        [_table addTableColumn:col];
        if ([c.ident isEqualToString:kColAlbum]) _albumColumn = col;
    }

    __weak SVPlaylistPageViewController *weakSelf = self;
    _table.keyHandler = ^BOOL(NSEvent *event) { return [weakSelf handleTableKey:event]; };
    _table.hoverHandler = ^(NSInteger oldRow, NSInteger newRow) { [weakSelf hoverMovedFrom:oldRow to:newRow]; };

    _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    _scroll.hasVerticalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.borderType = NSNoBorder;
    _scroll.drawsBackground = NO;
    _scroll.documentView = _table;
    [root addSubview:_scroll];

    _scroll.contentView.postsBoundsChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(scrolled:)
                                                 name:NSViewBoundsDidChangeNotification object:_scroll.contentView];

    _emptyLabel = [NSTextField wrappingLabelWithString:kEmptyText];
    _emptyLabel.font = [NSFont systemFontOfSize:14];
    _emptyLabel.textColor = [NSColor secondaryLabelColor];
    _emptyLabel.alignment = NSTextAlignmentCenter;
    _emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyLabel.hidden = YES;
    [root addSubview:_emptyLabel];

    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:root.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [header.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [header.heightAnchor constraintEqualToConstant:kHeaderHeight],

        [_cover.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:kPad],
        [_cover.topAnchor constraintEqualToAnchor:header.topAnchor constant:kPad],
        [_cover.widthAnchor constraintEqualToConstant:kCoverSize],
        [_cover.heightAnchor constraintEqualToConstant:kCoverSize],

        [_captionLabel.leadingAnchor constraintEqualToAnchor:_cover.trailingAnchor constant:kPad],
        [_captionLabel.bottomAnchor constraintEqualToAnchor:_titleLabel.topAnchor constant:-2],

        [_titleLabel.leadingAnchor constraintEqualToAnchor:_captionLabel.leadingAnchor],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:header.trailingAnchor constant:-kPad],
        [_titleLabel.bottomAnchor constraintEqualToAnchor:_metaLabel.topAnchor constant:-6],

        [_metaLabel.leadingAnchor constraintEqualToAnchor:_captionLabel.leadingAnchor],
        [_metaLabel.trailingAnchor constraintLessThanOrEqualToAnchor:header.trailingAnchor constant:-kPad],
        [_metaLabel.bottomAnchor constraintEqualToAnchor:_playButton.topAnchor constant:-16],

        [_playButton.leadingAnchor constraintEqualToAnchor:_captionLabel.leadingAnchor],
        [_playButton.bottomAnchor constraintEqualToAnchor:_cover.bottomAnchor],
        [_playButton.widthAnchor constraintEqualToConstant:kPlayButtonSize],
        [_playButton.heightAnchor constraintEqualToConstant:kPlayButtonSize],

        [_shuffleButton.leadingAnchor constraintEqualToAnchor:_playButton.trailingAnchor constant:20],
        [_shuffleButton.centerYAnchor constraintEqualToAnchor:_playButton.centerYAnchor],
        [_moreButton.leadingAnchor constraintEqualToAnchor:_shuffleButton.trailingAnchor constant:18],
        [_moreButton.centerYAnchor constraintEqualToAnchor:_playButton.centerYAnchor],
        [_filterButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-kPad],
        [_filterButton.centerYAnchor constraintEqualToAnchor:_playButton.centerYAnchor],
        [_filterButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:_moreButton.trailingAnchor constant:12],

        [_scroll.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:kPad - 8],
        [_scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-(kPad - 8)],
        [_scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],

        [_emptyLabel.centerXAnchor constraintEqualToAnchor:_scroll.centerXAnchor],
        [_emptyLabel.centerYAnchor constraintEqualToAnchor:_scroll.centerYAnchor],
        [_emptyLabel.widthAnchor constraintLessThanOrEqualToAnchor:_scroll.widthAnchor constant:-2 * kPad],
    ]];
    [self updateEnabledState];
}

- (void)viewDidLayout {
    [super viewDidLayout];
    const BOOL hide = NSWidth(_scroll.frame) < kAlbumColumnMinWidth;
    if (_albumColumn.hidden != hide) {
        _albumColumn.hidden = hide;
        [_table sizeToFit];
    }
}

- (void)scrolled:(NSNotification *)note { [_table updateHoverFromMouse]; }

#pragma mark Loading

- (void)showPlaylistNamed:(NSString *)name {
    [self view];   // make sure the UI exists
    if (g_pageShutDown) return;
    if (name.length == 0 || [name isEqualToString:SVToNS(shellcore::kNowPlayingPlaylistName)]) {
        [self clearPage];
        return;
    }
    if ([_playlistName isEqualToString:name] && _index != pfc_infinite) {
        if (!_cover.image) [self loadMosaic];   // a nil mosaic just asks again (cheap when cached)
        return;
    }
    [self ensureObservers];
    _playlistName = [name copy];
    _index = SVFindPlaylistExact(SVToStd(name));
    _titleLabel.stringValue = name;
    _cover.image = nil;
    _totalKnown = NO;
    [self reloadRowsKeepingSelection:NO];
    [_table deselectAll:nil];
    if (_table.numberOfRows > 0) [_table scrollRowToVisible:0];
    [self loadMosaic];
}

- (void)clearPage {
    ++_durationToken;
    ++_mosaicToken;
    _playlistName = nil;
    _index = pfc_infinite;
    _handles.remove_all();
    _ptrs.clear();
    _rows.clear();
    _playingRow = -1;
    _totalKnown = NO;
    _titleLabel.stringValue = @"";
    _metaLabel.stringValue = @"";
    _cover.image = nil;
    [_table reloadData];
    [self updateEmptyState];
    [self updateEnabledState];
}

// Re-snapshots the playlist. Scroll position is kept by reloadData; selection is
// carried over by handle (duplicates matched in order) when `keep` is set.
- (void)reloadRowsKeepingSelection:(BOOL)keep {
    std::unordered_map<uintptr_t, int> selected;
    if (keep) {
        NSIndexSet *sel = _table.selectedRowIndexes;
        for (NSUInteger i = sel.firstIndex; i != NSNotFound; i = [sel indexGreaterThanIndex:i])
            if (i < _ptrs.size()) selected[_ptrs[i]]++;
    }

    _handles.remove_all();
    if (_index != pfc_infinite) {
        try { playlist_manager::get()->playlist_get_all_items(_index, _handles); } catch (...) { _handles.remove_all(); }
    }
    const t_size n = _handles.get_count();
    _ptrs.resize(n);
    for (t_size i = 0; i < n; i++) _ptrs[i] = (uintptr_t)_handles[i].get_ptr();
    _rows.clear();
    _rows.resize(n);
    _playingRow = [self computePlayingRow];

    [self recomputeTotal];
    [_table reloadData];

    if (keep) {
        NSMutableIndexSet *newSel = [NSMutableIndexSet indexSet];
        if (!selected.empty()) {
            for (t_size i = 0; i < n; i++) {
                auto it = selected.find(_ptrs[i]);
                if (it != selected.end() && it->second > 0) { [newSel addIndex:i]; it->second--; }
            }
        }
        if (![newSel isEqualToIndexSet:_table.selectedRowIndexes])
            [_table selectRowIndexes:newSel byExtendingSelection:NO];
    }
    [self updateEmptyState];
    [self updateEnabledState];
    [_table updateHoverFromMouse];
}

- (void)recomputeTotal {
    const NSUInteger token = ++_durationToken;
    const t_size n = _handles.get_count();
    if (n <= kInlineDurationLimit) {
        double total = 0;
        try {
            for (t_size i = 0; i < n; i++) { const double l = _handles[i]->get_length(); if (l > 0) total += l; }
        } catch (...) {}
        _totalSeconds = total;
        _totalKnown = YES;
        [self updateMeta];
        return;
    }
    // Large playlist: sum off the main thread. A previous total for this playlist stays up meanwhile.
    [self updateMeta];
    metadb_handle_list items = _handles;
    __weak SVPlaylistPageViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        double total = 0;
        try {
            for (t_size i = 0; i < items.get_count(); i++) { const double l = items[i]->get_length(); if (l > 0) total += l; }
        } catch (...) {}
        dispatch_async(dispatch_get_main_queue(), ^{
            SVPlaylistPageViewController *s = weakSelf;
            if (!s || token != s->_durationToken) return;
            s->_totalSeconds = total;
            s->_totalKnown = YES;
            [s updateMeta];
        });
    });
}

- (void)updateMeta {
    if (!_playlistName) { _metaLabel.stringValue = @""; return; }
    std::string meta = playlistpage::songsLabel(_handles.get_count());
    if (_totalKnown && _handles.get_count() > 0) meta += " · " + playlistpage::formatTotalDuration(_totalSeconds);
    _metaLabel.stringValue = SVToNS(meta);
}

- (void)updateEmptyState {
    _emptyLabel.hidden = !(_playlistName && _index != pfc_infinite && _handles.get_count() == 0);
}

- (void)updateEnabledState {
    const BOOL has = _handles.get_count() > 0;
    _playButton.enabled = has;
    _shuffleButton.enabled = has;
    _moreButton.enabled = _playlistName != nil;
    _filterButton.enabled = has;
    _playButton.needsDisplay = YES;
}

- (void)loadMosaic {
    NSString *name = _playlistName;
    if (!name) return;
    const NSUInteger token = ++_mosaicToken;
    __weak SVPlaylistPageViewController *weakSelf = self;
    [[SVCoverMosaic shared] mosaicForPlaylistNamed:name size:kCoverSize completion:^(NSImage *image) {
        SVPlaylistPageViewController *s = weakSelf;
        if (!s || token != s->_mosaicToken || ![s->_playlistName isEqualToString:name]) return;
        s->_cover.image = image;   // nil: placeholder
    }];
}

// Lazily formats a row's strings (first display only; cleared on reload).
- (const SVRowText &)rowTextAt:(NSUInteger)i {
    SVRowText &r = _rows[i];
    if (r.title) return r;
    std::string parts[3];
    try {
        if (_rowScript.is_empty())
            titleformat_compiler::get()->compile_safe_ex(_rowScript, "%title%$char(1)[%artist%]$char(1)[%album%]");
        pfc::string8 out;
        _handles[i]->format_title(nullptr, out, _rowScript, nullptr);
        size_t field = 0;
        for (const char *p = out.c_str(); *p; p++) {
            if (*p == '\x01') { if (++field > 2) break; }
            else parts[field].push_back(*p);
        }
        if (parts[0].empty()) parts[0] = pfc::string_filename_ext(_handles[i]->get_path()).c_str();
        r.length = SVToNS(shellcore::formatTrackLength(_handles[i]->get_length()));
    } catch (...) {}
    r.title = SVToNS(parts[0]);
    r.artist = SVToNS(parts[1]);
    r.album = SVToNS(parts[2]);
    if (!r.length) r.length = @"";
    return r;
}

#pragma mark Live updates

- (void)sv_itemsChangedInPlaylist:(t_size)playlist structural:(BOOL)structural {
    if (_index == pfc_infinite || playlist != _index || !_playlistName) return;
    if (structural) {
        // The mosaic cache shortcut is keyed by item count: drop it on every structural change.
        [[SVCoverMosaic shared] invalidatePlaylistNamed:_playlistName];
        _pendingStructural = YES;
    } else {
        _pendingData = YES;
    }
    [self scheduleReload];
}

- (void)sv_playlistsChanged {
    if (!_playlistName) return;
    const t_size idx = SVFindPlaylistExact(SVToStd(_playlistName), _index);
    if (idx == _index) return;
    _index = idx;
    if (idx == pfc_infinite) {   // the shown playlist was deleted; the shell navigates away
        _pendingRemoved = YES;
        [self scheduleReload];
    }
}

- (void)sv_playlistRenamed:(t_size)index to:(NSString *)name {
    if (!_playlistName || index != _index || name.length == 0 || [name isEqualToString:_playlistName]) return;
    NSString *old = _playlistName;
    _playlistName = [name copy];
    _titleLabel.stringValue = name;
    [[SVCoverMosaic shared] invalidatePlaylistNamed:old];
    [[SVCoverMosaic shared] invalidatePlaylistNamed:name];
    [self loadMosaic];
    [self refreshPlayingRow];   // the indicator follows the source label, which keeps the old name
}

- (void)scheduleReload {
    if (_reloadScheduled) return;
    _reloadScheduled = YES;
    __weak SVPlaylistPageViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf performPendingReload]; });
}

- (void)performPendingReload {
    _reloadScheduled = NO;
    const BOOL removed = _pendingRemoved, structural = _pendingStructural, data = _pendingData;
    _pendingRemoved = _pendingStructural = _pendingData = NO;
    if (g_pageShutDown) return;
    if (removed) { [self clearPage]; return; }
    if (!structural && !data) return;
    [self reloadRowsKeepingSelection:YES];
    if (structural) [self loadMosaic];
}

- (void)sv_playingTrackChanged:(metadb_handle_ptr)track {
    _playingHandle = track;
    [self refreshPlayingRow];
}

- (NSInteger)computePlayingRow {
    if (_playingHandle.is_empty() || !_playlistName || _ptrs.empty()) return -1;
    bool matches = false;
    try { matches = std::string(upnext::fb::getSourceLabel().c_str()) == SVToStd(_playlistName); } catch (...) {}
    return (NSInteger)playlistpage::playingRow(_ptrs, (uintptr_t)_playingHandle.get_ptr(), matches);
}

- (void)refreshPlayingRow {
    const NSInteger row = [self computePlayingRow];
    if (row == _playingRow) return;
    const NSInteger old = _playingRow;
    _playingRow = row;
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    for (NSInteger r : {old, row})
        if (r >= 0 && r < _table.numberOfRows) [rows addIndex:(NSUInteger)r];
    if (rows.count == 0) return;
    NSMutableIndexSet *cols = [NSMutableIndexSet indexSet];
    for (NSString *ident in @[kColNum, kColTitle]) {
        const NSInteger c = [_table columnWithIdentifier:ident];
        if (c >= 0) [cols addIndex:(NSUInteger)c];
    }
    [_table reloadDataForRowIndexes:rows columnIndexes:cols];
}

#pragma mark Playback

- (const char *)sourceLabel {
    static thread_local std::string label;
    label = SVToStd(_playlistName);
    return label.c_str();
}

- (metadb_handle_list)handlesAtRows:(NSIndexSet *)rows {
    metadb_handle_list out;
    for (NSUInteger idx = rows.firstIndex; idx != NSNotFound; idx = [rows indexGreaterThanIndex:idx])
        if (idx < _handles.get_count()) out.add_item(_handles[idx]);
    return out;
}

- (void)playFromRow:(NSInteger)row {
    if (!_playlistName || _handles.get_count() == 0) return;
    const t_size idx = SVFindPlaylistExact(SVToStd(_playlistName), _index);
    if (idx == pfc_infinite) return;
    if (row < 0 || row >= (NSInteger)_handles.get_count()) row = 0;
    try {
        upnext::fb::playPlaylistIntoNowPlaying(idx, (t_size)row, SVPreserveQueueSetting());
    } catch (...) {
        console::info("[ShellVanced] play playlist failed");
    }
}

- (void)playClicked:(id)sender { [self playFromRow:0]; }

// Same as the album page: a shuffled copy into Now Playing; foobar's playback order is untouched.
- (void)shuffleClicked:(id)sender {
    const t_size n = _handles.get_count();
    if (n == 0) return;
    std::vector<t_size> order(n);
    for (t_size i = 0; i < n; i++) order[i] = i;
    for (t_size i = n; i > 1; i--) std::swap(order[i - 1], order[arc4random_uniform((uint32_t)i)]);
    metadb_handle_list shuffled;
    for (t_size idx : order) shuffled.add_item(_handles[idx]);
    try {
        upnext::fb::playNow(shuffled, 0, [self sourceLabel], SVPreserveQueueSetting());
    } catch (...) {
        console::info("[ShellVanced] shuffle playlist failed");
    }
}

- (void)indexPlayClicked:(NSButton *)sender {
    const NSInteger row = [_table rowForView:sender];
    if (row >= 0) [self playFromRow:row];
}

- (void)rowDoubleClicked:(id)sender {
    const NSInteger row = _table.clickedRow;
    if (row >= 0) [self playFromRow:row];
}

- (void)queue:(metadb_handle_list_cref)items next:(BOOL)next {
    if (items.get_count() == 0) return;
    try {
        if (next) upnext::fb::playNext(items);
        else upnext::fb::addToQueue(items);
    } catch (...) {
        console::info("[ShellVanced] queue playlist tracks failed");
    }
}

- (BOOL)handleTableKey:(NSEvent *)event {
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                      NSEventModifierFlagControl | NSEventModifierFlagShift);
    if (mods != 0 || event.charactersIgnoringModifiers.length != 1) return NO;
    const unichar c = [event.charactersIgnoringModifiers characterAtIndex:0];
    if (c == '\r' || c == 3) {
        const NSInteger row = _table.selectedRow;
        if (row < 0) return NO;
        [self playFromRow:row];
        return YES;
    }
    if (c == 'q' || c == 'Q') {
        metadb_handle_list items = [self handlesAtRows:_table.selectedRowIndexes];
        if (items.get_count() == 0) return NO;
        [self queue:items next:NO];
        return YES;
    }
    return NO;   // Space and everything else: NSTableView / the responder chain
}

#pragma mark Header menu

- (void)moreClicked:(NSButton *)sender {
    if (!_playlistName) return;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    const BOOL has = _handles.get_count() > 0;
    struct Item { NSString *title; SEL action; BOOL enabled; };
    const Item items[] = {
        {@"Rename…", @selector(menuRename:), YES},
        {@"Delete Playlist…", @selector(menuDelete:), YES},
        {nil, nullptr, NO},
        {@"Play Next", @selector(menuPlayNext:), has},
        {@"Add to Queue", @selector(menuAddToQueue:), has},
    };
    for (const Item &it : items) {
        if (!it.title) { [menu addItem:[NSMenuItem separatorItem]]; continue; }
        NSMenuItem *mi = [menu addItemWithTitle:it.title action:it.action keyEquivalent:@""];
        mi.target = self;
        mi.enabled = it.enabled;
    }
    const CGFloat y = sender.isFlipped ? NSHeight(sender.bounds) + 4 : -4;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, y) inView:sender];
}

- (void)menuRename:(id)sender { if (_playlistName && self.onRenameRequested) self.onRenameRequested(_playlistName); }
- (void)menuDelete:(id)sender { if (_playlistName && self.onDeleteRequested) self.onDeleteRequested(_playlistName); }
- (void)menuPlayNext:(id)sender { [self queue:_handles next:YES]; }
- (void)menuAddToQueue:(id)sender { [self queue:_handles next:NO]; }
- (void)filterClicked:(id)sender { [self focusFilter]; }

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)_handles.get_count();
}

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
    SVPlaylistRowView *rv = [tableView makeViewWithIdentifier:@"SVPlaylistRow" owner:self];
    if (!rv) {
        rv = [[SVPlaylistRowView alloc] initWithFrame:NSZeroRect];
        rv.identifier = @"SVPlaylistRow";
    }
    return rv;
}

- (void)tableView:(NSTableView *)tableView didAddRowView:(NSTableRowView *)rowView forRow:(NSInteger)row {
    if ([rowView isKindOfClass:[SVPlaylistRowView class]])
        ((SVPlaylistRowView *)rowView).hovered = row == _table.hoveredRow;
}

- (void)hoverMovedFrom:(NSInteger)oldRow to:(NSInteger)newRow {
    for (NSInteger r : {oldRow, newRow}) {
        if (r < 0 || r >= _table.numberOfRows) continue;
        id rv = [_table rowViewAtRow:r makeIfNecessary:NO];
        if ([rv isKindOfClass:[SVPlaylistRowView class]]) ((SVPlaylistRowView *)rv).hovered = r == newRow;
    }
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (row < 0 || (NSUInteger)row >= _rows.size()) return nil;
    NSString *ident = column.identifier;
    const SVRowText &text = [self rowTextAt:(NSUInteger)row];

    if ([ident isEqualToString:kColNum]) {
        SVPlaylistIndexCell *cell = [tableView makeViewWithIdentifier:ident owner:self];
        if (!cell) {
            cell = [[SVPlaylistIndexCell alloc] initWithFrame:NSZeroRect];
            cell.identifier = ident;
            cell.playButton.target = self;
            cell.playButton.action = @selector(indexPlayClicked:);
        }
        cell.textField.stringValue = [NSString stringWithFormat:@"%ld", (long)row + 1];
        cell.playing = row == _playingRow;
        cell.rowHovered = row == _table.hoveredRow;
        cell.playButton.accessibilityLabel = [NSString stringWithFormat:@"Play %@", text.title];
        return cell;
    }

    if ([ident isEqualToString:kColTitle]) {
        SVPlaylistTrackCell *cell = [tableView makeViewWithIdentifier:ident owner:self];
        if (!cell) {
            cell = [[SVPlaylistTrackCell alloc] initWithFrame:NSZeroRect];
            cell.identifier = ident;
        }
        cell.textField.stringValue = text.title;
        cell.artistField.stringValue = text.artist;
        cell.playing = row == _playingRow;
        const metadb_handle_ptr handle = _handles[(t_size)row];
        const uintptr_t key = (uintptr_t)handle.get_ptr();
        cell.handleKey = key;
        cell.thumb.image = nil;
        __weak SVPlaylistTrackCell *weakCell = cell;
        [[SVCoverMosaic shared] thumbnailForHandle:handle size:kThumbSize completion:^(NSImage *image) {
            SVPlaylistTrackCell *c = weakCell;
            if (c && c.handleKey == key) c.thumb.image = image;   // the cell may have been reused
        }];
        return cell;
    }

    NSTableCellView *cell = [tableView makeViewWithIdentifier:ident owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = ident;
        NSTextField *label = [NSTextField labelWithString:@""];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.textColor = [NSColor secondaryLabelColor];
        if ([ident isEqualToString:kColTime]) {
            label.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
            label.alignment = NSTextAlignmentRight;
        } else {
            label.font = [NSFont systemFontOfSize:13];
        }
        [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [cell addSubview:label];
        cell.textField = label;
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
            [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-8],
            [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    cell.textField.stringValue = [ident isEqualToString:kColTime] ? text.length : text.album;
    return cell;
}

@end
