#import "ShellSidebarController.h"
#include "../fb2k_sdk.h"
#include "../../../../shared/UpNext.h"   // after the SDK include
#import "../../../../shared/UIStyles.h"
#import "../../../../shared/ShortcutHints.h"
#include "../../../../shared/ArtistNames.h"
#include "../Integration/ShellConfig.h"
#include "../Integration/ShellPlaylists.h"
#include "../Integration/SVRemoteAlbums.h"
#import "../Artists/SVArtistLibrary.h"
#import "../Artists/SVArtistImageProvider.h"
#import "SVCoverMosaic.h"
#include "../Core/PlaylistPageCore.h"
#include "../Artists/LabelCore.h"

using shellcore::DestKind;
using shellcore::Destination;
using shellcore::LibraryFilter;

static NSPasteboardType const SVSimPlaylistRowsType = @"com.foobar2000.simplaylist.rows";

// Row metrics (points). Regular rows follow the macOS "medium" sidebar size.
static const CGFloat kRowHeight          = 28.0;
static const CGFloat kArtistRowHeight    = 40.0;
static const CGFloat kSectionRowHeight   = 24.0;
static const CGFloat kHeaderRowHeight    = 72.0;
static const CGFloat kSearchExtraHeight  = 30.0;   // header grows by this while the search field is open
static const NSInteger kHeaderRowIndex   = 0;      // the list starts with the Your Library header (Albums is pinned above it)
static const CGFloat kArtistPhotoSize    = 32.0;
static const CGFloat kPlaylistThumbSize  = kArtistPhotoSize;   // playlist rows match artist rows
static const CGFloat kPlaylistThumbRadius = 4.0;
static const CGFloat kPlaylistRowHeight  = kArtistRowHeight;
static const CGFloat kPlaylistNameInset  = 4.0 + kPlaylistThumbSize + 8.0;   // cover inset + cover + gap
static const CGFloat kHomeTopMargin     = 8.0;    // space above the pinned rows
static const CGFloat kHomeGap           = 12.0;   // space between it and "Your Library"
static const CGFloat kHomeRowGap         = 2.0;    // the pinned table's intercell spacing
// The pinned table: Albums, then Bandcamp and Wishlist when they exist (1, 2 or 3 rows; see shellcore::homeRows).
static CGFloat SVHomeScrollHeight(NSInteger rows) { return kHomeTopMargin + (CGFloat)rows * (28.0 + kHomeRowGap); }

#pragma mark - Model

typedef NS_ENUM(NSInteger, SVRowKind) {
    SVRowKindLibraryHeader,  // "Your Library" + chips (group row, floats)
    SVRowKindSection,        // small "Playlists" / "Artists" / "Labels" label
    SVRowKindPlaylist,
    SVRowKindArtist,
    SVRowKindLabel,          // looks and opens like an artist row
    SVRowKindNote,           // non-selectable hint ("No artists found")
};

@interface SVSidebarItem : NSObject
@property (nonatomic) SVRowKind kind;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *detail;     // playlist song count ("28 songs")
@property (nonatomic) t_size playlistIndex;                // hint only; resolve by name
@property (nonatomic) t_size itemCount;
+ (instancetype)itemWithKind:(SVRowKind)kind title:(NSString *)title;
@end

@implementation SVSidebarItem
+ (instancetype)itemWithKind:(SVRowKind)kind title:(NSString *)title {
    SVSidebarItem *item = [[SVSidebarItem alloc] init];
    item.kind = kind;
    item.title = title ?: @"";
    item.playlistIndex = pfc_infinite;
    return item;
}
- (BOOL)isSelectable {
    return _kind == SVRowKindPlaylist || _kind == SVRowKindArtist || _kind == SVRowKindLabel;
}
- (BOOL)sameRowAs:(SVSidebarItem *)other {
    return other && other.kind == _kind && [other.title isEqualToString:_title];
}
@end

#pragma mark - Filter chip

// Capsule toggle in the "Your Library" header. Accent-filled when selected,
// a faint label-tinted capsule otherwise.
@interface SVChipButton : NSButton
@property (nonatomic) BOOL chipSelected;
@property (nonatomic) BOOL compact;   // narrow sidebar: smaller type and padding so every chip fits
- (CGFloat)widthCompact:(BOOL)compact;
@end

@implementation SVChipButton {
    NSTrackingArea *_tracking;
    BOOL _hovered;
}

- (instancetype)initWithTitle:(NSString *)title {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        self.title = title;
        self.bordered = NO;
        self.buttonType = NSButtonTypeMomentaryChange;
        self.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
        self.translatesAutoresizingMaskIntoConstraints = NO;
        [self setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    return self;
}

- (void)setChipSelected:(BOOL)chipSelected {
    if (_chipSelected == chipSelected) return;
    _chipSelected = chipSelected;
    [self setNeedsDisplay:YES];
    [self setAccessibilityValue:chipSelected ? @"selected" : @"not selected"];
}

- (CGFloat)widthCompact:(BOOL)compact {
    NSFont *font = compact ? [NSFont systemFontOfSize:11 weight:NSFontWeightMedium] : [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    return ceil([self.title sizeWithAttributes:@{NSFontAttributeName: font}].width) + (compact ? 14.0 : 22.0);
}

- (void)setCompact:(BOOL)compact {
    if (_compact == compact) return;
    _compact = compact;
    self.font = [NSFont systemFontOfSize:compact ? 11 : 11.5 weight:NSFontWeightMedium];
    [self invalidateIntrinsicContentSize];
    [self setNeedsDisplay:YES];
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize([self widthCompact:_compact], 22.0);
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                               owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)mouseEntered:(NSEvent *)event { _hovered = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)event  { _hovered = NO;  [self setNeedsDisplay:YES]; }

- (void)drawRect:(NSRect)dirtyRect {
    NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *capsule = [NSBezierPath bezierPathWithRoundedRect:r xRadius:NSHeight(r) / 2 yRadius:NSHeight(r) / 2];
    BOOL pressed = self.isHighlighted;
    NSColor *fill;
    NSColor *text;
    if (_chipSelected) {
        fill = [NSColor controlAccentColor];
        if (pressed) fill = [fill shadowWithLevel:0.15] ?: fill;
        text = [NSColor alternateSelectedControlTextColor];
    } else {
        CGFloat alpha = fb2k_ui::isDarkMode() ? 0.10 : 0.06;
        if (_hovered) alpha += 0.05;
        if (pressed)  alpha += 0.06;
        fill = [[NSColor labelColor] colorWithAlphaComponent:alpha];
        text = [NSColor labelColor];
    }
    [fill setFill];
    [capsule fill];

    NSDictionary *attrs = @{NSFontAttributeName: self.font, NSForegroundColorAttributeName: text};
    NSSize size = [self.title sizeWithAttributes:attrs];
    NSPoint p = NSMakePoint(NSMidX(self.bounds) - size.width / 2,
                            NSMidY(self.bounds) - size.height / 2);
    [self.title drawAtPoint:p withAttributes:attrs];
}

- (void)drawFocusRingMask {
    NSRect r = self.bounds;
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:NSHeight(r) / 2 yRadius:NSHeight(r) / 2] fill];
}

- (NSRect)focusRingMaskBounds { return self.bounds; }

@end

#pragma mark - Cell views

@interface SVLibraryHeaderView : NSTableCellView
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSButton *addButton;
@property (nonatomic, strong) NSButton *searchButton;
@property (nonatomic, strong) NSSearchField *searchField;
@property (nonatomic, assign) BOOL searchExpanded;
@property (nonatomic, strong) SVChipButton *playlistsChip;
@property (nonatomic, strong) SVChipButton *artistsChip;
@property (nonatomic, strong) SVChipButton *labelsChip;   // hidden while there are no labels
@property (nonatomic, assign) BOOL separatorVisible;
@end

@implementation SVLibraryHeaderView {
    NSBox *_separator;
    NSLayoutConstraint *_chipsTopCollapsed;
    NSLayoutConstraint *_chipsTopExpanded;
    NSLayoutConstraint *_chipLeading, *_chipGap1, *_chipGap2;
}
// Regular chips when all of them fit the width, smaller ones (and tighter gaps) when they do not. Centred as a group.
- (void)layout {
    const CGFloat avail = NSWidth(self.bounds) - 12.0;   // 6 pt of margin on each side
    NSArray<SVChipButton *> *chips = _labelsChip.hidden ? @[_playlistsChip, _artistsChip] : @[_playlistsChip, _artistsChip, _labelsChip];
    CGFloat regular = 6.0 * (chips.count - 1);
    for (SVChipButton *c in chips) regular += [c widthCompact:NO];
    const BOOL compact = avail > 0 && regular > avail;
    for (SVChipButton *c in @[_playlistsChip, _artistsChip, _labelsChip]) c.compact = compact;
    const CGFloat gap = compact ? 4.0 : 6.0;
    _chipGap1.constant = _chipGap2.constant = gap;
    CGFloat total = gap * (chips.count - 1);
    for (SVChipButton *c in chips) total += [c widthCompact:compact];
    _chipLeading.constant = MAX(6.0, floor((NSWidth(self.bounds) - total) / 2));
    [super layout];
}
- (void)setSearchExpanded:(BOOL)expanded {
    _searchExpanded = expanded;
    _searchField.hidden = !expanded;
    _chipsTopCollapsed.active = !expanded;
    _chipsTopExpanded.active = expanded;
    _searchButton.contentTintColor = expanded ? [NSColor controlAccentColor] : [NSColor secondaryLabelColor];
    [self setAccessibilityValue:expanded ? @"search open" : nil];
}
- (void)setSeparatorVisible:(BOOL)visible {
    _separatorVisible = visible;
    _separator.hidden = !visible;
}
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        // Opaque backdrop in the sidebar's own material so rows scroll beneath
        // the sticky header instead of showing through it.
        NSVisualEffectView *backdrop = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
        backdrop.material = NSVisualEffectMaterialSidebar;
        backdrop.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        backdrop.state = NSVisualEffectStateActive;
        backdrop.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:backdrop];
        _separator = [[NSBox alloc] initWithFrame:NSZeroRect];
        _separator.boxType = NSBoxSeparator;
        _separator.translatesAutoresizingMaskIntoConstraints = NO;
        _separator.hidden = YES;
        [self addSubview:_separator];
        [NSLayoutConstraint activateConstraints:@[
            [backdrop.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [backdrop.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [backdrop.topAnchor constraintEqualToAnchor:self.topAnchor],
            [backdrop.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [_separator.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_separator.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [_separator.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [_separator.heightAnchor constraintEqualToConstant:1],
        ]];

        _titleLabel = [NSTextField labelWithString:@"Your Library"];
        _titleLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
        _titleLabel.textColor = [NSColor secondaryLabelColor];
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;

        NSImage *plus = [NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:@"New Playlist"];
        _addButton = [NSButton buttonWithImage:plus target:nil action:nil];
        _addButton.bordered = NO;
        _addButton.imageScaling = NSImageScaleProportionallyDown;
        _addButton.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightSemibold];
        _addButton.contentTintColor = [NSColor secondaryLabelColor];
        _addButton.toolTip = @"New Playlist (⌘N)";
        _addButton.translatesAutoresizingMaskIntoConstraints = NO;

        NSImage *glass = [NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:@"Search in Your Library"];
        _searchButton = [NSButton buttonWithImage:glass target:nil action:nil];
        _searchButton.bordered = NO;
        _searchButton.imageScaling = NSImageScaleProportionallyDown;
        _searchButton.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightSemibold];
        _searchButton.contentTintColor = [NSColor secondaryLabelColor];
        _searchButton.toolTip = @"Search in Your Library";
        _searchButton.translatesAutoresizingMaskIntoConstraints = NO;

        _searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
        _searchField.placeholderString = @"Search in Your Library";
        _searchField.controlSize = NSControlSizeSmall;
        _searchField.font = [NSFont systemFontOfSize:12];
        _searchField.sendsSearchStringImmediately = YES;
        _searchField.hidden = YES;
        _searchField.translatesAutoresizingMaskIntoConstraints = NO;

        _playlistsChip = [[SVChipButton alloc] initWithTitle:@"Playlists"];
        _artistsChip = [[SVChipButton alloc] initWithTitle:@"Artists"];
        _labelsChip = [[SVChipButton alloc] initWithTitle:@"Labels"];
        _labelsChip.hidden = YES;

        for (NSView *v in @[_titleLabel, _searchButton, _addButton, _searchField, _playlistsChip, _artistsChip, _labelsChip]) [self addSubview:v];
        _chipLeading = [_playlistsChip.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6];
        _chipGap1 = [_artistsChip.leadingAnchor constraintEqualToAnchor:_playlistsChip.trailingAnchor constant:6];
        _chipGap2 = [_labelsChip.leadingAnchor constraintEqualToAnchor:_artistsChip.trailingAnchor constant:6];

        [NSLayoutConstraint activateConstraints:@[
            [_titleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8],
            [_titleLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:18],
            [_addButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
            [_addButton.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor],
            [_addButton.widthAnchor constraintEqualToConstant:20],
            [_addButton.heightAnchor constraintEqualToConstant:20],
            [_searchButton.trailingAnchor constraintEqualToAnchor:_addButton.leadingAnchor constant:-2],
            [_searchButton.centerYAnchor constraintEqualToAnchor:_titleLabel.centerYAnchor],
            [_searchButton.widthAnchor constraintEqualToConstant:20],
            [_searchButton.heightAnchor constraintEqualToConstant:20],
            [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_searchButton.leadingAnchor constant:-4],
            [_searchField.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6],
            [_searchField.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
            [_searchField.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:6],
            _chipLeading,
            _chipGap1,
            _chipGap2,
            [_artistsChip.centerYAnchor constraintEqualToAnchor:_playlistsChip.centerYAnchor],
            [_labelsChip.centerYAnchor constraintEqualToAnchor:_playlistsChip.centerYAnchor],
        ]];
        _chipsTopCollapsed = [_playlistsChip.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:8];
        _chipsTopExpanded = [_playlistsChip.topAnchor constraintEqualToAnchor:_searchField.bottomAnchor constant:8];
        _chipsTopCollapsed.active = YES;
    }
    return self;
}
@end

// Icon + name: the pinned Albums / Bandcamp / Wishlist rows. While ⌘ is held a dim shortcut ("⌘1")
// shows at the right end, like the key column of a menu. It floats over the row's free
// space: the name keeps its place and its width, and the shortcut is left out when it
// would not fit beside the name.
@interface SVIconRowCellView : NSTableCellView
- (void)setShortcutText:(NSString *)text;
- (void)setHintsOn:(BOOL)on animated:(BOOL)animated;
@end

@implementation SVIconRowCellView {
    NSTextField *_hint;
    BOOL _hintsOn;
}
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        NSImageView *icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular];
        self.imageView = icon;

        NSTextField *name = [NSTextField labelWithString:@""];
        name.font = [NSFont systemFontOfSize:fb2k_ui::rowFontSize(fb2k_ui::SizeVariant::Normal)];
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        name.translatesAutoresizingMaskIntoConstraints = NO;
        [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [name setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.textField = name;

        _hint = [NSTextField labelWithString:@""];
        _hint.font = [NSFont systemFontOfSize:11];
        _hint.alignment = NSTextAlignmentRight;
        _hint.lineBreakMode = NSLineBreakByClipping;
        _hint.translatesAutoresizingMaskIntoConstraints = NO;
        _hint.alphaValue = 0.0;
        [_hint setAccessibilityElement:NO];
        [self updateHintColor];

        [self addSubview:icon];
        [self addSubview:name];
        [self addSubview:_hint];   // above the name; no constraint ties the two together

        [NSLayoutConstraint activateConstraints:@[
            [icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6],
            [icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:18],
            [name.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:6],
            [name.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [name.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
            [_hint.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
            [_hint.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
    }
    return self;
}

- (void)setShortcutText:(NSString *)text {
    _hint.stringValue = text;
    [self needsLayoutForHint];
}

- (void)needsLayoutForHint { self.needsLayout = YES; }

// Readable on the accent fill of a selected row as well as on the plain sidebar.
- (void)updateHintColor {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self->_hint.textColor = (self.backgroundStyle == NSBackgroundStyleEmphasized)
            ? [[NSColor alternateSelectedControlTextColor] colorWithAlphaComponent:0.78]
            : [NSColor secondaryLabelColor];
    }];
}
- (void)setBackgroundStyle:(NSBackgroundStyle)style {
    [super setBackgroundStyle:style];
    [self updateHintColor];
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self updateHintColor];
}

- (BOOL)hintFits {
    NSTextField *name = self.textField;
    const CGFloat nameW = ceil([name.attributedStringValue size].width);
    const CGFloat hintW = ceil([_hint.attributedStringValue size].width);
    const CGFloat nameLeft = 6 + 18 + 6;   // icon inset + icon + gap, as constrained above
    return nameLeft + nameW + 10 + hintW + 8 <= NSWidth(self.bounds);
}

- (void)applyHintAnimated:(BOOL)animated {
    const CGFloat target = (_hintsOn && [self hintFits]) ? 1.0 : 0.0;
    if (_hint.alphaValue == target && !animated) return;
    if (!animated || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        [_hint.layer removeAllAnimations];
        _hint.alphaValue = target;
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.12;
        self->_hint.animator.alphaValue = target;
    } completionHandler:nil];
}

- (void)setHintsOn:(BOOL)on animated:(BOOL)animated {
    _hintsOn = on;
    [self applyHintAnimated:animated];
}

- (void)layout {
    [super layout];
    [self applyHintAnimated:NO];   // the width may have changed (splitter drag)
}
@end

// Rounded-square playlist cover. Draws the mosaic when there is one, otherwise a
// music.note.list symbol on a quaternary fill. Drawn in drawRect: so the system
// colours follow light/dark and the selection highlight.
@interface SVPlaylistThumbView : NSView
@property (nonatomic, strong, nullable) NSImage *image;
@property (nonatomic) BOOL emphasized;   // row is selected with the accent fill
@end

@implementation SVPlaylistThumbView
- (void)setImage:(NSImage *)image {
    if (_image == image) return;
    _image = image;
    [self setNeedsDisplay:YES];
}
- (void)setEmphasized:(BOOL)emphasized {
    if (_emphasized == emphasized) return;
    _emphasized = emphasized;
    if (!_image) [self setNeedsDisplay:YES];
}
- (BOOL)isOpaque { return NO; }

+ (NSImage *)placeholderSymbol {
    static NSImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular];
        image = [[NSImage imageWithSystemSymbolName:@"music.note.list" accessibilityDescription:nil]
                 imageWithSymbolConfiguration:cfg];
    });
    return image;
}

- (void)drawRect:(NSRect)dirtyRect {
    const NSRect b = self.bounds;
    NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:b xRadius:kPlaylistThumbRadius yRadius:kPlaylistThumbRadius];
    if (_image) {
        [NSGraphicsContext saveGraphicsState];
        [clip addClip];
        [NSGraphicsContext currentContext].imageInterpolation = NSImageInterpolationHigh;
        [_image drawInRect:b fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0
            respectFlipped:YES hints:nil];
        [NSGraphicsContext restoreGraphicsState];
        return;
    }
    [(_emphasized ? [[NSColor alternateSelectedControlTextColor] colorWithAlphaComponent:0.2]
                  : [NSColor quaternaryLabelColor]) setFill];
    [clip fill];

    NSImage *symbol = [SVPlaylistThumbView placeholderSymbol];
    if (!symbol) return;
    const NSSize s = symbol.size;
    const NSRect r = NSMakeRect(round(NSMidX(b) - s.width / 2), round(NSMidY(b) - s.height / 2), s.width, s.height);
    // Tint the template symbol: draw it, then fill over it with SourceAtop.
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    CGContextBeginTransparencyLayerWithRect(ctx, NSRectToCGRect(r), NULL);
    [symbol drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0
        respectFlipped:YES hints:nil];
    [(_emphasized ? [[NSColor alternateSelectedControlTextColor] colorWithAlphaComponent:0.85]
                  : [NSColor secondaryLabelColor]) setFill];
    NSRectFillUsingOperation(r, NSCompositingOperationSourceAtop);
    CGContextEndTransparencyLayer(ctx);
}
@end

// Library playlist row: 40 pt cover, name over "N songs". The name field is the
// one inline rename edits.
@interface SVPlaylistCellView : NSTableCellView
@property (nonatomic, strong) SVPlaylistThumbView *thumb;
@property (nonatomic, strong) NSTextField *songsField;
@property (nonatomic, copy, nullable) NSString *playlistName;   // which playlist the cover belongs to
@property (nonatomic) t_size coverCount;                         // song count the latest cover request was made for
@end

@implementation SVPlaylistCellView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _thumb = [[SVPlaylistThumbView alloc] initWithFrame:NSZeroRect];
        _thumb.translatesAutoresizingMaskIntoConstraints = NO;

        NSTextField *name = [NSTextField labelWithString:@""];
        name.font = [NSFont systemFontOfSize:fb2k_ui::rowFontSize(fb2k_ui::SizeVariant::Normal)];
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        name.translatesAutoresizingMaskIntoConstraints = NO;
        [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [name setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.textField = name;

        _songsField = [NSTextField labelWithString:@""];
        _songsField.font = [NSFont systemFontOfSize:11];
        _songsField.textColor = [NSColor secondaryLabelColor];
        _songsField.lineBreakMode = NSLineBreakByTruncatingTail;
        _songsField.translatesAutoresizingMaskIntoConstraints = NO;
        [_songsField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

        [self addSubview:_thumb];
        [self addSubview:name];
        [self addSubview:_songsField];

        [NSLayoutConstraint activateConstraints:@[
            [_thumb.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kPlaylistNameInset - 8.0 - kPlaylistThumbSize],
            [_thumb.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_thumb.widthAnchor constraintEqualToConstant:kPlaylistThumbSize],
            [_thumb.heightAnchor constraintEqualToConstant:kPlaylistThumbSize],
            [name.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kPlaylistNameInset],
            [name.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
            [name.bottomAnchor constraintEqualToAnchor:self.centerYAnchor constant:0],
            [_songsField.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
            [_songsField.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
            [_songsField.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:1],
        ]];
    }
    return self;
}

// Keep the song count and placeholder readable on the accent-filled selection.
- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
    [super setBackgroundStyle:backgroundStyle];
    const BOOL emphasized = backgroundStyle == NSBackgroundStyleEmphasized;
    _songsField.textColor = emphasized
        ? [[NSColor alternateSelectedControlTextColor] colorWithAlphaComponent:0.75]
        : [NSColor secondaryLabelColor];
    _thumb.emphasized = emphasized;
}
@end

// 32 pt round photo + name. The silhouette shows until SVArtistImageProvider
// delivers the photo.
@interface SVArtistCellView : NSTableCellView
@property (nonatomic, copy, nullable) NSString *artistName;
@property (nonatomic) BOOL wishlistOnly;   // small heart at the end of the row
@end

@implementation SVArtistCellView {
    NSImageView *_heart;
    NSLayoutConstraint *_nameToEdge, *_nameToHeart;
}

- (void)setWishlistOnly:(BOOL)wishlistOnly {
    _wishlistOnly = wishlistOnly;
    _heart.hidden = !wishlistOnly;
    // The old rule goes off before the new one comes on.
    (wishlistOnly ? _nameToEdge : _nameToHeart).active = NO;
    (wishlistOnly ? _nameToHeart : _nameToEdge).active = YES;
    self.toolTip = wishlistOnly ? @"In your Bandcamp wishlist" : nil;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        NSImageView *photo = [[NSImageView alloc] initWithFrame:NSZeroRect];
        photo.translatesAutoresizingMaskIntoConstraints = NO;
        photo.imageScaling = NSImageScaleProportionallyUpOrDown;
        photo.wantsLayer = YES;
        photo.layer.cornerRadius = kArtistPhotoSize / 2;
        photo.layer.masksToBounds = YES;
        self.imageView = photo;

        NSTextField *name = [NSTextField labelWithString:@""];
        name.font = [NSFont systemFontOfSize:fb2k_ui::rowFontSize(fb2k_ui::SizeVariant::Normal)];
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        name.translatesAutoresizingMaskIntoConstraints = NO;
        [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [name setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.textField = name;

        // No tint: a template image follows the row's own text colour, also when the row is selected.
        _heart = [NSImageView imageViewWithImage:[[NSImage imageWithSystemSymbolName:@"heart.fill" accessibilityDescription:@"In your Bandcamp wishlist"]
            imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:9 weight:NSFontWeightRegular]]];
        _heart.translatesAutoresizingMaskIntoConstraints = NO;
        _heart.alphaValue = 0.45;
        _heart.hidden = YES;
        [_heart setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

        [self addSubview:photo];
        [self addSubview:name];
        [self addSubview:_heart];
        _nameToEdge = [name.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8];
        _nameToHeart = [name.trailingAnchor constraintEqualToAnchor:_heart.leadingAnchor constant:-6];
        [NSLayoutConstraint activateConstraints:@[
            [photo.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4],
            [photo.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [photo.widthAnchor constraintEqualToConstant:kArtistPhotoSize],
            [photo.heightAnchor constraintEqualToConstant:kArtistPhotoSize],
            [name.leadingAnchor constraintEqualToAnchor:photo.trailingAnchor constant:8],
            _nameToEdge,
            [_heart.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10],
            [_heart.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [name.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
    }
    return self;
}

+ (NSImage *)placeholderPhoto {
    static NSImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:kArtistPhotoSize weight:NSFontWeightLight];
        image = [[NSImage imageWithSystemSymbolName:@"person.crop.circle.fill" accessibilityDescription:nil]
                 imageWithSymbolConfiguration:cfg];
    });
    return image;
}
@end

#pragma mark - Table

@interface SVSidebarTableView : NSTableView
@property (nonatomic, copy, nullable) BOOL (^keyHandler)(NSEvent *event);
@end

@implementation SVSidebarTableView
- (void)keyDown:(NSEvent *)event {
    if (self.keyHandler && self.keyHandler(event)) return;
    [super keyDown:event];
}
@end

#pragma mark - Drop import

namespace {

// Async import for dropped locations. The target is resolved by name at
// completion: playlists can be created, removed or reordered meanwhile.
class SVDropImportNotify : public process_locations_notify {
public:
    std::string m_target;
    pfc::string_list_impl m_paths;
    bool m_noFilter = false;

    explicit SVDropImportNotify(const std::string& target) : m_target(target) {}

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() == 0) return;
        t_size target = SVFindPlaylistExact(m_target);
        if (target == pfc_infinite) {
            FB2K_console_formatter() << "[ShellVanced] drop target playlist no longer exists: " << m_target.c_str();
            return;
        }
        auto pm = playlist_manager::get();
        pm->playlist_insert_items(target, pm->playlist_get_item_count(target), items, pfc::bit_array_false());
    }

    void on_aborted() override {}

    void start() {
        if (m_paths.get_count() == 0) return;
        pfc::list_t<const char*> ptrs;
        for (t_size i = 0; i < m_paths.get_count(); ++i) ptrs.add_item(m_paths[i]);
        t_uint32 flags = playlist_incoming_item_filter_v2::op_flag_delay_ui;
        if (m_noFilter) flags |= playlist_incoming_item_filter_v2::op_flag_no_filter;
        playlist_incoming_item_filter_v2::get()->process_locations_async(ptrs, flags, nullptr, nullptr, nullptr, this);
    }
};

// {sourcePlaylist, indices, paths} from SimPlaylist / AlbumViewVanced drags,
// shape-checked. nil when absent or malformed.
NSDictionary* SVReadRowsPayload(NSPasteboard* pb) {
    if (![pb.types containsObject:SVSimPlaylistRowsType]) return nil;
    NSData* data = [pb dataForType:SVSimPlaylistRowsType];
    if (!data) return nil;
    NSSet* classes = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class], [NSString class], nil];
    id obj = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil];
    if (![obj isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary* d = obj;
    id src = d[@"sourcePlaylist"], idx = d[@"indices"], paths = d[@"paths"];
    if (src && ![src isKindOfClass:[NSNumber class]]) return nil;
    if (idx) {
        if (![idx isKindOfClass:[NSArray class]]) return nil;
        for (id v in (NSArray*)idx) if (![v isKindOfClass:[NSNumber class]] || [v integerValue] < 0) return nil;
    }
    if (paths) {
        if (![paths isKindOfClass:[NSArray class]]) return nil;
        for (id v in (NSArray*)paths) if (![v isKindOfClass:[NSString class]]) return nil;
    }
    return d;
}

NSArray<NSURL*>* SVReadFileURLs(NSPasteboard* pb) {
    return [pb readObjectsForClasses:@[[NSURL class]]
                             options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}] ?: @[];
}

} // namespace

#pragma mark - Controller

@interface ShellSidebarController () <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSSearchFieldDelegate, NSMenuDelegate, NSMenuItemValidation>
@end

// Folded names (and artist keys) of one sidebar list, rebuilt only when the list is replaced.
struct SVNameCache {
    NSArray<NSString *> *names = nil;
    NSArray<NSString *> *folded = nil;
    std::vector<std::string> keys;
};

@implementation ShellSidebarController {
    SVSidebarTableView *_table;
    NSScrollView *_scroll;
    NSVisualEffectView *_homeBackdrop;   // opaque sidebar-material strip behind the pinned row; also covers the list's top padding
    NSScrollView *_homeScroll;       // fixed "Albums" (and "Bandcamp") rows above the list; never scrolls
    SVSidebarTableView *_homeTable;  // one- or two-row source list, so it looks and selects exactly like the list rows
    NSInteger _homeRowCount;         // 1, 2 or 3: Albums, Bandcamp, Wishlist
    std::vector<DestKind> _homeKinds;   // what each pinned row opens (shellcore::homeRows)
    id _hintToken;                   // ⌘-held watcher (shared/ShortcutHints.h)
    BOOL _hintsOn;                   // shortcuts currently shown on the pinned rows
    NSArray<SVSidebarItem *> *_items;
    LibraryFilter _filter;
    Destination _reflected;
    BOOL _reflecting;

    // Inline rename state
    NSString *_editingName;      // original name while the field is being edited
    t_size _editingIndexHint;
    BOOL _renameCancelled;
    BOOL _reloadPending;

    // "Search in Your Library"
    BOOL _searchOpen;
    NSString *_query;                       // raw text; empty = no filtering
    __weak SVLibraryHeaderView *_shownHeader;   // the header the table made last
    SVNameCache _artistCache, _labelCache;  // folded names and keys for searching each list

    // The Artists and Labels lists (see ensureSections): the library's names and those only the wishlist has,
    // split by the labelcore rules. Worked out once per change, never per row.
    NSArray<NSString *> *_mergedFrom;       // the library's list the sections were made for
    NSArray<NSString *> *_sectionArtists;
    NSArray<NSString *> *_sectionLabels;
    NSSet<NSString *> *_wishlistOnly;
    BOOL _sourcesChanged;                   // the Bandcamp lists changed since the sections were made
    BOOL _labelsSettled;                    // "no labels" is a fact, not a list that has not loaded yet
    BOOL _loadingGraceOver;                 // gave the Bandcamp lists time to arrive at startup
    NSString *_pickedName;                  // the name row the user clicked last, and whether it was a label row,
    BOOL _pickedLabel;                      // so a name in both lists keeps the row that was clicked

    // Drag payload cache (keyed by pasteboard changeCount)
    NSInteger _dragChangeCount;
    NSDictionary *_dragRows;
    BOOL _dragHasFiles;
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _items = @[];
        _filter = shellcore::filterFromInt(shell_config::getInt(shell_config::kLibraryFilter, 0));
        _editingIndexHint = pfc_infinite;
        _dragChangeCount = -1;
    }
    return self;
}

- (NSTableView *)tableView { return _table; }

- (void)loadView {
    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 220, 500)];
    root.material = NSVisualEffectMaterialSidebar;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateActive;

    _scroll = [[NSScrollView alloc] initWithFrame:root.bounds];
    _scroll.hasVerticalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.borderType = NSNoBorder;
    _scroll.drawsBackground = NO;

    _table = [[SVSidebarTableView alloc] initWithFrame:_scroll.bounds];
    _table.style = NSTableViewStyleSourceList;
    _table.backgroundColor = [NSColor clearColor];
    _table.headerView = nil;
    _table.rowSizeStyle = NSTableViewRowSizeStyleCustom;
    _table.intercellSpacing = NSMakeSize(0, 2);
    _table.floatsGroupRows = YES;
    _table.allowsEmptySelection = YES;
    _table.allowsMultipleSelection = NO;
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _table.dataSource = self;
    _table.delegate = self;

    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"main"];
    col.resizingMask = NSTableColumnAutoresizingMask;
    col.width = NSWidth(_scroll.bounds);   // the default 100 pt never grew, so names truncated at ~60 pt
    [_table addTableColumn:col];

    [_table registerForDraggedTypes:@[SVSimPlaylistRowsType, NSPasteboardTypeFileURL]];
    _table.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleSourceList;

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.delegate = self;
    _table.menu = menu;

    __weak ShellSidebarController *weakSelf = self;
    _table.keyHandler = ^BOOL(NSEvent *event) { return [weakSelf handleTableKey:event]; };

    _scroll.documentView = _table;
    _scroll.contentView.postsBoundsChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sidebarScrolled:)
                                                 name:NSViewBoundsDidChangeNotification object:_scroll.contentView];
    [root addSubview:_scroll];

    _homeKinds = shellcore::homeRows(SVRemoteAlbumsAvailable(), SVWishlistPageAvailable());
    _homeRowCount = (NSInteger)_homeKinds.size();
    _homeScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 220, SVHomeScrollHeight(_homeRowCount))];
    _homeScroll.hasVerticalScroller = NO;
    _homeScroll.hasHorizontalScroller = NO;
    _homeScroll.verticalScrollElasticity = NSScrollElasticityNone;
    _homeScroll.horizontalScrollElasticity = NSScrollElasticityNone;
    _homeScroll.borderType = NSNoBorder;
    _homeScroll.drawsBackground = NO;
    _homeScroll.automaticallyAdjustsContentInsets = NO;
    _homeScroll.contentInsets = NSEdgeInsetsZero;
    _scroll.automaticallyAdjustsContentInsets = NO;
    _homeTable = [[SVSidebarTableView alloc] initWithFrame:_homeScroll.bounds];
    _homeTable.style = NSTableViewStyleSourceList;
    _homeTable.backgroundColor = [NSColor clearColor];
    _homeTable.headerView = nil;
    _homeTable.rowSizeStyle = NSTableViewRowSizeStyleCustom;
    _homeTable.intercellSpacing = NSMakeSize(0, 2);
    _homeTable.allowsEmptySelection = YES;
    _homeTable.allowsMultipleSelection = NO;
    _homeTable.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    NSTableColumn *homeCol = [[NSTableColumn alloc] initWithIdentifier:@"main"];
    homeCol.resizingMask = NSTableColumnAutoresizingMask;
    homeCol.width = 220;
    [_homeTable addTableColumn:homeCol];
    _homeTable.dataSource = self;
    _homeTable.delegate = self;
    _homeTable.keyHandler = ^BOOL(NSEvent *event) { return [weakSelf handleHomeKey:event]; };
    _homeScroll.documentView = _homeTable;
    _homeBackdrop = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 220, SVHomeScrollHeight(_homeRowCount))];
    _homeBackdrop.material = NSVisualEffectMaterialSidebar;
    _homeBackdrop.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    _homeBackdrop.state = NSVisualEffectStateActive;
    [_homeBackdrop addSubview:_homeScroll];
    [root addSubview:_homeBackdrop];   // above the list: nothing scrolls into view between it and the sticky header
    self.view = root;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(artistLibraryDidChange:)
                                                 name:SVArtistLibraryDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(artistImagesDidChange:)
                                                 name:SVArtistImagesDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(wishlistDidChange:)
                                                 name:SVWishlistDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(wishlistDidChange:)
                                                 name:SVRemoteAlbumsDidChangeNotification object:nil];   // a seller can become a label
    // The Bandcamp lists load after startup: until then a saved Labels filter stays as it is. If they never
    // come (nobody logged in), the grace ends and "no labels" becomes a fact.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        ShellSidebarController *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_loadingGraceOver) return;
        strongSelf->_loadingGraceOver = YES;
        strongSelf->_sourcesChanged = YES;
        [strongSelf reloadPlaylists];
    });
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playlistMosaicDidChange:)
                                                 name:SVPlaylistMosaicDidChangeNotification object:nil];

    [self rebuildItemsReloading:YES];

    // Hold ⌘ for half a second: the pinned rows show their shortcuts (⌘1, ⌘2, ⌘3).
    _hintToken = jl_install_shortcut_hints(root, ^(BOOL visible) {
        [weakSelf setShortcutHintsVisible:visible];
    });
}

BOOL SVWindowIsTyping(NSWindow *window) {
    NSResponder *fr = window.firstResponder;
    return [fr isKindOfClass:[NSTextView class]] &&
           (((NSTextView *)fr).isFieldEditor || ((NSTextView *)fr).isEditable);
}

- (void)setShortcutHintsVisible:(BOOL)visible {
    visible = visible && !SVWindowIsTyping(self.view.window);   // ⌘1 / ⌘2 / ⌘3 do nothing while typing
    if (_hintsOn == visible) return;
    _hintsOn = visible;
    for (NSInteger row = 0; row < _homeRowCount; row++) {
        NSView *v = [_homeTable viewAtColumn:0 row:row makeIfNecessary:NO];
        if ([v isKindOfClass:[SVIconRowCellView class]]) [(SVIconRowCellView *)v setHintsOn:visible animated:YES];
    }
}

// Keep the single column as wide as the sidebar, whatever width the splitter gives it.
- (void)viewDidLayout {
    [super viewDidLayout];
    // Pinned rows (Albums, Bandcamp, Wishlist) on top (below any title-bar safe area), the list fills the rest.
    const NSRect b = self.view.bounds;
    const CGFloat top = self.view.safeAreaInsets.top;
    // The list pads its first row (the Your Library header) from the top; the backdrop reaches over that
    // padding so the header sits flush under it, and the pinned area is shortened to keep a kHomeGap look.
    const CGFloat listPad = NSMinY([_table rectOfRow:0]);
    const CGFloat homeScrollH = SVHomeScrollHeight(_homeRowCount);
    const CGFloat rowsH = (CGFloat)_homeRowCount * 28.0 + (CGFloat)(_homeRowCount - 1) * kHomeRowGap;
    const CGFloat homeH = MAX(homeScrollH, kHomeTopMargin + rowsH + kHomeGap - listPad);
    const CGFloat coverH = homeH + listPad;
    _scroll.contentInsets = NSEdgeInsetsZero;
    _homeBackdrop.frame = NSMakeRect(0, NSMaxY(b) - top - coverH, NSWidth(b), coverH);
    _homeScroll.frame = NSMakeRect(0, coverH - homeScrollH, NSWidth(b), homeScrollH);
    _scroll.frame = NSMakeRect(0, 0, NSWidth(b), MAX(0, NSHeight(b) - top - homeH));
    [_homeTable sizeLastColumnToFit];
    // The source-list table pads its first row by an amount of its own: place row 0 exactly kHomeTopMargin
    // below the top of the pinned area, whatever that padding is, and never leave the view scrolled.
    const CGFloat pad = NSMinY([_homeTable rectOfRow:0]);
    const CGFloat inset = MAX(0, kHomeTopMargin - pad);
    _homeScroll.contentInsets = NSEdgeInsetsMake(inset, 0, 0, 0);
    [_homeScroll.contentView scrollToPoint:NSMakePoint(0, MAX(pad - kHomeTopMargin, 0) - inset)];
    [_homeScroll reflectScrolledClipView:_homeScroll.contentView];
    [_table sizeLastColumnToFit];
}

- (void)dealloc {
    if (_hintToken) jl_remove_shortcut_hints(_hintToken);
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// Hairline under the sticky header only while rows are scrolled beneath it.
- (void)sidebarScrolled:(NSNotification *)note {
    if (_items.count <= (NSUInteger)kHeaderRowIndex || _items[kHeaderRowIndex].kind != SVRowKindLibraryHeader) return;
    NSView *v = [_table viewAtColumn:0 row:kHeaderRowIndex makeIfNecessary:NO];
    if ([v isKindOfClass:[SVLibraryHeaderView class]])
        ((SVLibraryHeaderView *)v).separatorVisible = _scroll.contentView.bounds.origin.y > 0.5;
}

// Cached artist photos changed: reload only the visible artist rows (no rebuild of the sidebar).
- (void)artistImagesDidChange:(NSNotification *)note {
    NSRange vis = [_table rowsInRect:_table.visibleRect];
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    for (NSUInteger i = vis.location; i < NSMaxRange(vis) && i < _items.count; i++)
        if (_items[i].kind == SVRowKindArtist || _items[i].kind == SVRowKindLabel) [rows addIndex:i];
    if (rows.count) [_table reloadDataForRowIndexes:rows columnIndexes:[NSIndexSet indexSetWithIndex:0]];
}

- (void)artistLibraryDidChange:(NSNotification *)note {
    [self reloadPlaylists];   // rebuilds every section; deferred while a rename is typed
}

// Posted often while the Bandcamp lists load: the list is rebuilt only when a name came or went in either section.
- (void)wishlistDidChange:(NSNotification *)note {
    NSArray<NSString *> *artists = _sectionArtists, *labels = _sectionLabels;
    _sourcesChanged = YES;
    [self ensureSections];
    if (![_sectionArtists isEqualToArray:artists ?: @[]] || ![_sectionLabels isEqualToArray:labels ?: @[]]) [self reloadPlaylists];
    else if (self.isViewLoaded) [self syncHeaderChips];
}

// The Artists and Labels lists: the library's names with those only the wishlist has, sorted together, then split by
// labelcore::sidebarSections. The same arrays until the library or a Bandcamp list changes.
- (void)ensureSections {
    NSArray<NSString *> *library = [SVArtistLibrary shared].artistNames ?: @[];
    if (_sectionArtists && _mergedFrom == library && !_sourcesChanged) return;
    _sourcesChanged = NO;
    _mergedFrom = library;
    // Nothing from the wishlist until the library's own list is there: at startup it would name everyone.
    NSArray<NSString *> *extra = library.count ? SVWishlistOnlyArtists(library) : @[];
    _wishlistOnly = [NSSet setWithArray:extra];
    NSArray<NSString *> *merged = library;
    if (extra.count) {
        std::vector<std::pair<std::string, NSString *>> rows;
        for (NSString *n in library) rows.emplace_back(artistnames::artistKey(SVToStd(n)), n);
        const size_t own = rows.size();
        for (NSString *n in extra) rows.emplace_back(artistnames::artistKey(SVToStd(n)), n);
        auto byKey = [](const auto &a, const auto &b) { return a.first < b.first; };
        std::sort(rows.begin() + own, rows.end(), byKey);
        std::inplace_merge(rows.begin(), rows.begin() + own, rows.end(), byKey);
        NSMutableArray<NSString *> *all = [NSMutableArray arrayWithCapacity:rows.size()];
        for (const auto &r : rows) [all addObject:r.second];
        merged = all;
    }

    NSArray<NSString *> *labelNames = SVBandcampLabelNames();
    _labelsSettled = _loadingGraceOver || (!SVRemoteAlbumsAvailable() && !SVWishlistAvailable()) || SVBandcampHasAlbums();
    if (labelNames.count == 0) {
        _sectionArtists = merged;
        _sectionLabels = @[];
        return;
    }
    labelcore::Labels labels;
    for (NSString *n in labelNames) {
        labels.names.push_back(SVToStd(n));
        labels.keys.insert(artistnames::artistKey(labels.names.back()));
    }
    std::set<std::string> credited;
    for (NSString *k in [SVArtistLibrary shared].songArtistKeys) credited.insert(SVToStd(k));
    for (NSString *k in SVWishlistSongArtistKeys()) credited.insert(SVToStd(k));
    std::vector<std::string> names;
    names.reserve(merged.count);
    for (NSString *n in merged) names.push_back(SVToStd(n));
    const labelcore::Sections sections = labelcore::sidebarSections(names, labels, credited);
    NSMutableArray<NSString *> *artists = [NSMutableArray arrayWithCapacity:sections.artists.size()];
    for (const std::string &n : sections.artists) [artists addObject:SVToNS(n)];
    NSMutableArray<NSString *> *labelRows = [NSMutableArray arrayWithCapacity:sections.labels.size()];
    for (const std::string &n : sections.labels) [labelRows addObject:SVToNS(n)];
    _sectionArtists = artists;
    _sectionLabels = labelRows;
}

// The filter in effect. A saved Labels filter shows everything again only once it is certain there are no labels
// (no Bandcamp, or its lists have loaded and name none); the saved choice itself is kept.
- (LibraryFilter)effectiveFilter {
    [self ensureSections];
    return _filter == LibraryFilter::Labels && _sectionLabels.count == 0 && _labelsSettled ? LibraryFilter::All : _filter;
}

- (BOOL)labelsChipVisible {
    [self ensureSections];
    return _sectionLabels.count > 0 || (_filter == LibraryFilter::Labels && !_labelsSettled);
}

// Chip states of the header that is on screen (a header made later is set up when it is made).
// Never asks the table: it throws for a row it has not loaded yet (a Bandcamp list can arrive before the first layout).
- (void)syncHeaderChips {
    SVLibraryHeaderView *header = _shownHeader;
    if (header) [self configureChips:header];
}

- (void)configureChips:(SVLibraryHeaderView *)header {
    const LibraryFilter f = [self effectiveFilter];
    const BOOL showLabels = [self labelsChipVisible];
    if (header.labelsChip.hidden == showLabels) { header.labelsChip.hidden = !showLabels; header.needsLayout = YES; }
    header.playlistsChip.chipSelected = f == LibraryFilter::Playlists;
    header.artistsChip.chipSelected = f == LibraryFilter::Artists;
    header.labelsChip.chipSelected = f == LibraryFilter::Labels;
}

#pragma mark Items

- (NSArray<SVSidebarItem *> *)buildItems {
    NSMutableArray<SVSidebarItem *> *items = [NSMutableArray array];
    [items addObject:[SVSidebarItem itemWithKind:SVRowKindLibraryHeader title:@"Your Library"]];

    const LibraryFilter filter = [self effectiveFilter];
    const BOOL both = filter == LibraryFilter::All;
    NSString *foldedQuery = [self foldedQuery];
    const BOOL searching = foldedQuery.length > 0;
    const std::string needle = SVToStd(foldedQuery);
    const NSUInteger headerCount = items.count;

    if (shellcore::showsPlaylists(filter)) {
        const auto names = SVPlaylistNames();
        auto visible = shellcore::sidebarPlaylists(names);
        if (searching) {
            std::vector<size_t> hits;
            for (size_t idx : visible) {
                if (shellcore::searchMatches(SVToStd([self fold:SVToNS(names[idx])]), needle)) hits.push_back(idx);
            }
            visible = hits;
        }
        if (both && (!searching || !visible.empty()))
            [items addObject:[SVSidebarItem itemWithKind:SVRowKindSection title:@"Playlists"]];
        for (size_t idx : visible) {
            SVSidebarItem *item = [SVSidebarItem itemWithKind:SVRowKindPlaylist title:SVToNS(names[idx])];
            item.playlistIndex = idx;
            item.itemCount = SVPlaylistItemCount(idx);
            item.detail = SVToNS(playlistpage::songsLabel(item.itemCount));
            [items addObject:item];
        }
        if (visible.empty() && !searching) {
            [items addObject:[SVSidebarItem itemWithKind:SVRowKindNote title:@"No playlists yet"]];
        }
    }

    if (shellcore::showsArtists(filter)) {
        // First touch of the singleton happens here, from UI creation (not static init).
        [self appendNameItems:items names:_sectionArtists cache:_artistCache kind:SVRowKindArtist section:@"Artists"
                         note:@"No artists found" query:foldedQuery showSection:both];
    }
    if (shellcore::showsLabels(filter)) {
        // With no label, the full list leaves the section out; the Labels chip itself says so.
        if (!both || _sectionLabels.count)
            [self appendNameItems:items names:_sectionLabels cache:_labelCache kind:SVRowKindLabel section:@"Labels"
                             note:@"No labels found" query:foldedQuery showSection:both];
    }

    if (searching && items.count == headerCount) {
        [items addObject:[SVSidebarItem itemWithKind:SVRowKindNote title:@"No matches"]];
    }
    return items;
}

#pragma mark Search

// Case-, accent- and width-insensitive form used for substring matching.
- (NSString *)fold:(NSString *)s {
    return [(s ?: @"") stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch
                                           locale:nil];
}

- (NSString *)foldedQuery {
    NSString *trimmed = [(_query ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [self fold:trimmed];
}

// Folded names and artist keys are rebuilt only when a list is replaced.
- (void)ensureNameCache:(SVNameCache &)cache names:(NSArray<NSString *> *)names {
    if (cache.names == names) return;
    NSMutableArray<NSString *> *folded = [NSMutableArray arrayWithCapacity:names.count];
    cache.keys.clear();
    cache.keys.reserve(names.count);
    for (NSString *name in names) {
        [folded addObject:[self fold:name]];
        cache.keys.push_back(artistnames::artistKey(SVToStd(name)));
    }
    cache.folded = folded;
    cache.names = names;
}

// The rows of one list (artists or labels), all of them or the ones the search matches.
- (void)appendNameItems:(NSMutableArray<SVSidebarItem *> *)items names:(NSArray<NSString *> *)names cache:(SVNameCache &)cache
                   kind:(SVRowKind)kind section:(NSString *)section note:(NSString *)note
                  query:(NSString *)foldedQuery showSection:(BOOL)showSection {
    const BOOL searching = foldedQuery.length > 0;
    NSUInteger firstRow = items.count;
    if (showSection && !searching) [items addObject:[SVSidebarItem itemWithKind:SVRowKindSection title:section]];

    if (!searching) {
        for (NSString *name in names) [items addObject:[SVSidebarItem itemWithKind:kind title:name]];
        if (names.count == 0) {
            // The index builds in the background; this row is replaced when it arrives.
            [items addObject:[SVSidebarItem itemWithKind:SVRowKindNote title:note]];
        }
        return;
    }

    // Names match on the folded name or on artistKey (also ignores spaces and punctuation).
    [self ensureNameCache:cache names:names];
    const std::string needle = SVToStd(foldedQuery);
    const std::string needleKey = artistnames::artistKey(needle);
    NSMutableArray<SVSidebarItem *> *hits = [NSMutableArray array];
    for (NSUInteger i = 0; i < names.count; i++) {
        bool hit = shellcore::searchMatches(SVToStd(cache.folded[i]), needle) ||
                   (!needleKey.empty() && shellcore::searchMatches(cache.keys[i], needleKey));
        if (hit) [hits addObject:[SVSidebarItem itemWithKind:kind title:names[i]]];
    }
    if (hits.count == 0) return;   // no matches: the section hides
    if (showSection) [items insertObject:[SVSidebarItem itemWithKind:SVRowKindSection title:section] atIndex:firstRow];
    [items addObjectsFromArray:hits];
}

- (SVLibraryHeaderView *)libraryHeaderView {
    if (_items.count <= (NSUInteger)kHeaderRowIndex) return nil;
    NSView *v = [_table viewAtColumn:0 row:kHeaderRowIndex makeIfNecessary:YES];
    return [v isKindOfClass:[SVLibraryHeaderView class]] ? (SVLibraryHeaderView *)v : nil;
}

- (void)searchClicked:(id)sender {
    if (_searchOpen) [self closeSearchReturningFocus:YES];
    else [self openSearch];
}

- (void)focusLibrarySearch {
    if (!_searchOpen) { [self openSearch]; return; }
    [self scrollSidebarToTop];   // the field lives in the header row
    SVLibraryHeaderView *header = [self libraryHeaderView];
    if (!header) return;
    [self.view.window makeFirstResponder:header.searchField];
    [header.searchField selectText:nil];
}

- (void)openSearch {
    SVLibraryHeaderView *header = [self libraryHeaderView];
    if (!header) return;
    _searchOpen = YES;
    [self scrollSidebarToTop];   // the header must sit in its own row, not float over a scrolled list
    header = [self libraryHeaderView] ?: header;
    header.searchExpanded = YES;
    [_table noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndex:(NSUInteger)kHeaderRowIndex]];
    [self.view.window makeFirstResponder:header.searchField];
}

// Collapses the field and restores the unfiltered lists.
- (void)closeSearchReturningFocus:(BOOL)focus {
    if (!_searchOpen) return;
    SVLibraryHeaderView *header = [self libraryHeaderView];
    NSWindow *window = self.view.window;
    BOOL fieldHasFocus = NO;
    if (header && window) {
        id fr = window.firstResponder;
        fieldHasFocus = [fr isKindOfClass:[NSTextView class]] && [(NSTextView *)fr delegate] == (id)header.searchField;
    }
    _searchOpen = NO;
    BOOL hadQuery = [self foldedQuery].length > 0;
    _query = nil;
    header.searchField.stringValue = @"";
    header.searchExpanded = NO;
    [_table noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndex:(NSUInteger)kHeaderRowIndex]];
    if (fieldHasFocus) [window makeFirstResponder:_table];   // never leave focus in the collapsed field
    if (hadQuery) [self rebuildItemsReloading:NO];
}

- (void)searchCancelClicked:(id)sender {
    [self closeSearchReturningFocus:YES];
}

- (void)scrollSidebarToTop {
    [_scroll.contentView scrollToPoint:NSZeroPoint];
    [_scroll reflectScrolledClipView:_scroll.contentView];
}

- (void)searchTextChanged {
    SVLibraryHeaderView *header = [self libraryHeaderView];
    NSString *text = header.searchField.stringValue ?: @"";
    if ([text isEqualToString:_query ?: @""]) return;
    _query = [text copy];
    // Scroll first: while the list is scrolled the header is a floating group row, and replacing the
    // rows below it re-creates that view, which took the field editor (and focus) with it.
    [self scrollSidebarToTop];
    [self rebuildItemsReloading:NO];
    [self scrollSidebarToTop];
    [self keepSearchFocus];
}

// If the header view was re-created anyway, put the caret back at the end of the query.
- (void)keepSearchFocus {
    NSWindow *window = self.view.window;
    SVLibraryHeaderView *header = [self libraryHeaderView];
    if (!window || !header || !_searchOpen) return;
    NSSearchField *field = header.searchField;
    id fr = window.firstResponder;
    if ([fr isKindOfClass:[NSTextView class]] && ((NSTextView *)fr).delegate == (id)field) return;
    field.stringValue = _query ?: @"";
    [window makeFirstResponder:field];
    NSText *editor = field.currentEditor;
    editor.selectedRange = NSMakeRange(editor.string.length, 0);
}

// Down arrow in the field: into the results.
- (void)searchMoveIntoList {
    NSWindow *window = self.view.window;
    [window makeFirstResponder:_table];
    if (_table.selectedRow >= 0) return;
    for (NSUInteger i = 0; i < _items.count; i++) {
        SVRowKind k = _items[i].kind;
        if (k == SVRowKindPlaylist || k == SVRowKindArtist || k == SVRowKindLabel) {
            [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
            [_table scrollRowToVisible:(NSInteger)i];
            return;
        }
    }
}

- (void)rebuildItemsReloading:(BOOL)forceReload {
    NSArray<SVSidebarItem *> *fresh = [self buildItems];
    BOOL sameRows = !forceReload && fresh.count == _items.count;
    if (sameRows) {
        for (NSUInteger i = 0; i < fresh.count; i++) {
            if (![fresh[i] sameRowAs:_items[i]]) { sameRows = NO; break; }
        }
    }
    NSArray<SVSidebarItem *> *old = _items;
    _items = fresh;
    [self syncHeaderChips];
    // A playlist whose song count changed gets a fresh cover (the mosaic cache is keyed by count).
    NSMutableSet<NSString *> *recount = [NSMutableSet set];
    {
        NSMutableDictionary<NSString *, NSNumber *> *oldCounts = [NSMutableDictionary dictionary];
        for (SVSidebarItem *item in old)
            if (item.kind == SVRowKindPlaylist) oldCounts[item.title] = @(item.itemCount);
        for (SVSidebarItem *item in fresh) {
            if (item.kind != SVRowKindPlaylist) continue;
            NSNumber *was = oldCounts[item.title];
            if (was && was.unsignedLongLongValue != (unsigned long long)item.itemCount) {
                [[SVCoverMosaic shared] invalidatePlaylistNamed:item.title];
                [recount addObject:item.title];
            }
        }
    }
    if (sameRows) {
        // Only counts changed: patch the visible cells in place (no reload, so focus,
        // selection and scrolling are untouched).
        for (NSUInteger i = 0; i < fresh.count; i++) {
            if (fresh[i].kind != SVRowKindPlaylist || ![recount containsObject:fresh[i].title]) continue;
            SVPlaylistCellView *cell = [_table viewAtColumn:0 row:(NSInteger)i makeIfNecessary:NO];
            if (![cell isKindOfClass:[SVPlaylistCellView class]]) continue;
            cell.songsField.stringValue = fresh[i].detail ?: @"";
            [self loadCoverForCell:cell playlist:fresh[i].title count:fresh[i].itemCount];
        }
        return;
    }
    // reloadData may clear the selection and reset scrolling: keep the user's position.
    NSClipView *clip = _scroll.contentView;
    const NSPoint origin = clip.bounds.origin;
    _reflecting = YES;
    const NSUInteger keep = (NSUInteger)kHeaderRowIndex + 1;   // the Your Library header stays put
    const BOOL patch = !forceReload && old.count >= keep && fresh.count >= keep &&
        fresh[kHeaderRowIndex].kind == SVRowKindLibraryHeader && old[kHeaderRowIndex].kind == SVRowKindLibraryHeader;
    if (patch) {
        // Replace only the rows below the header: the header's search field keeps keyboard focus while typing.
        [_table beginUpdates];
        if (old.count > keep)
            [_table removeRowsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(keep, old.count - keep)]
                          withAnimation:NSTableViewAnimationEffectNone];
        if (fresh.count > keep)
            [_table insertRowsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(keep, fresh.count - keep)]
                          withAnimation:NSTableViewAnimationEffectNone];
        [_table endUpdates];
    } else {
        [_table reloadData];
    }
    _reflecting = NO;
    [self reflectDestination:_reflected scroll:NO];
    NSPoint restored = origin;
    restored.y = MAX(0, MIN(restored.y, NSHeight(_table.frame) - NSHeight(clip.bounds)));
    [clip scrollToPoint:restored];
    [_scroll reflectScrolledClipView:clip];
}

- (void)reloadPlaylists {
    if (!self.isViewLoaded) return;
    if (_editingName) { _reloadPending = YES; return; }
    [self rebuildItemsReloading:NO];
}

- (NSInteger)rowForDestination:(const Destination &)d {
    for (NSUInteger i = 0; i < _items.count; i++) {
        SVSidebarItem *item = _items[i];
        switch (d.kind) {
            case DestKind::Albums:
            case DestKind::Bandcamp:
            case DestKind::Wishlist:
                return -1;   // the pinned Albums, Bandcamp and Wishlist rows live outside the list
            case DestKind::Playlist:
                if (item.kind == SVRowKindPlaylist && SVToStd(item.title) == d.name) return (NSInteger)i;
                break;
            case DestKind::Artist:
                break;   // below: a name can be in both the Artists and the Labels list
            case DestKind::Album:
            case DestKind::NowPlaying:
            case DestKind::Visualizer:
                break;   // album, Now Playing and Visualizer pages have no sidebar row
        }
    }
    if (d.kind == DestKind::Artist) {
        // A name in both lists keeps the row that was clicked; otherwise the Artists row comes first.
        const SVRowKind preferred = _pickedLabel && SVToStd(_pickedName ?: @"") == d.name ? SVRowKindLabel : SVRowKindArtist;
        const SVRowKind other = preferred == SVRowKindLabel ? SVRowKindArtist : SVRowKindLabel;
        for (SVRowKind kind : {preferred, other})
            for (NSUInteger i = 0; i < _items.count; i++)
                if (_items[i].kind == kind && SVToStd(_items[i].title) == d.name) return (NSInteger)i;
        // A wishlist artist's page can carry another spelling of the name.
        const std::string want = artistnames::artistKey(d.name);
        for (SVRowKind kind : {preferred, other})
            for (NSUInteger i = 0; i < _items.count && !want.empty(); i++)
                if (_items[i].kind == kind && [_wishlistOnly containsObject:_items[i].title] &&
                    artistnames::artistKey(SVToStd(_items[i].title)) == want) return (NSInteger)i;
    }
    return -1;
}

- (void)reflectDestination:(const Destination &)destination {
    [self reflectDestination:destination scroll:YES];
}

- (void)reflectDestination:(const Destination &)destination scroll:(BOOL)scroll {
    _reflected = destination;
    if (!self.isViewLoaded) return;
    NSInteger row = [self rowForDestination:destination];
    _reflecting = YES;
    const NSInteger homeRow = shellcore::homeRowIndex(_homeKinds, destination.kind);   // the pinned row for this destination, if any
    if (homeRow >= 0) {
        if (_homeTable.selectedRow != homeRow) [_homeTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)homeRow] byExtendingSelection:NO];
    } else if (_homeTable.selectedRow >= 0) {
        [_homeTable deselectAll:nil];
    }
    if (row >= 0) {
        if (_table.selectedRow != row) {
            [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
        }
        if (scroll) [_table scrollRowToVisible:row];
    } else {
        [_table deselectAll:nil];
    }
    _reflecting = NO;
}

- (void)setFilter:(LibraryFilter)filter {
    if (_filter == filter && [self effectiveFilter] == filter) return;
    _filter = filter;
    shell_config::setInt(shell_config::kLibraryFilter, (int64_t)filter);
    [self rebuildItemsReloading:NO];
    SVLibraryHeaderView *header = [self libraryHeaderView];
    if (header) [self configureChips:header];
}

#pragma mark Actions

- (void)chipClicked:(SVChipButton *)sender {
    LibraryFilter tapped = LibraryFilter::Playlists;
    if ([sender.title isEqualToString:@"Artists"]) tapped = LibraryFilter::Artists;
    else if ([sender.title isEqualToString:@"Labels"]) tapped = LibraryFilter::Labels;
    [self setFilter:shellcore::toggleFilter([self effectiveFilter], tapped)];
}

- (void)addClicked:(id)sender {
    [self createPlaylistAndBeginRename];
}

- (void)createPlaylistAndBeginRename {
    if (!self.isViewLoaded) return;
    if (_editingName) [self.view.window makeFirstResponder:_table];   // commit a pending rename first
    [self closeSearchReturningFocus:NO];   // the new playlist must not be filtered out
    if (!shellcore::showsPlaylists([self effectiveFilter])) [self setFilter:LibraryFilter::All];

    std::string name;
    try {
        auto pm = playlist_manager::get();
        t_size idx = pm->create_playlist_autoname(pfc_infinite);
        name = SVPlaylistName(idx);
    } catch (...) {
        console::info("[ShellVanced] could not create playlist");
        return;
    }
    if (name.empty()) return;

    [self rebuildItemsReloading:NO];
    Destination d{DestKind::Playlist, name};
    [self reflectDestination:d];
    [self.delegate sidebar:self didChooseDestination:d];

    // Start editing on the next turn: the first visit instantiates the hosted
    // SimPlaylist, which may claim focus while it attaches to the window.
    dispatch_async(dispatch_get_main_queue(), ^{
        NSInteger row = [self rowForDestination:d];
        if (row >= 0) [self beginRenameAtRow:row];
    });
}

- (SVSidebarItem *)playlistItemAtRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_items.count) return nil;
    SVSidebarItem *item = _items[(NSUInteger)row];
    return item.kind == SVRowKindPlaylist ? item : nil;
}

- (t_size)resolveItem:(SVSidebarItem *)item {
    return item ? SVFindPlaylistExact(SVToStd(item.title), item.playlistIndex) : pfc_infinite;
}

// Context-menu actions carry the playlist name; the row is looked up at action
// time because the list can change while the menu is open.
- (NSInteger)rowForPlaylistNamed:(NSString *)name {
    if (![name isKindOfClass:[NSString class]]) return -1;
    for (NSUInteger i = 0; i < _items.count; i++) {
        if (_items[i].kind == SVRowKindPlaylist && [_items[i].title isEqualToString:name]) return (NSInteger)i;
    }
    return -1;
}

// Makes sure the playlist's row exists (search / chips can hide it); -1 if it can't.
- (NSInteger)revealRowForPlaylistNamed:(NSString *)name {
    if (_editingName) [self.view.window makeFirstResponder:_table];   // commit a pending rename first
    NSInteger row = [self rowForPlaylistNamed:name];
    if (row >= 0) return row;
    if (_searchOpen) [self closeSearchReturningFocus:NO];
    if (!shellcore::showsPlaylists([self effectiveFilter])) [self setFilter:LibraryFilter::All];
    return [self rowForPlaylistNamed:name];
}

- (void)beginRenamePlaylistNamed:(NSString *)name {
    NSInteger row = [self revealRowForPlaylistNamed:name];
    if (row >= 0) [self beginRenameAtRow:row];
}

- (void)confirmDeletePlaylistNamed:(NSString *)name {
    NSInteger row = [self revealRowForPlaylistNamed:name];
    if (row >= 0) [self deleteRow:row];
}

- (void)playRow:(NSInteger)row {
    SVSidebarItem *item = [self playlistItemAtRow:row];
    t_size idx = [self resolveItem:item];
    if (idx == pfc_infinite || SVPlaylistItemCount(idx) == 0) return;
    try {
        upnext::fb::playPlaylistIntoNowPlaying(idx, 0);
    } catch (...) {
        console::info("[ShellVanced] play playlist failed");
    }
}

- (void)deleteRow:(NSInteger)row {
    SVSidebarItem *item = [self playlistItemAtRow:row];
    if (!item) return;
    NSString *name = item.title;
    t_size hint = item.playlistIndex;

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"Delete “%@”?", name];
    alert.informativeText = @"The playlist is removed from foobar2000. Your music files are not affected.";
    // Cancel is the first (default) button, so Return cancels; Delete must be clicked.
    [alert addButtonWithTitle:@"Cancel"];
    NSButton *del = [alert addButtonWithTitle:@"Delete"];
    if (@available(macOS 11.0, *)) del.hasDestructiveAction = YES;

    void (^confirm)(NSModalResponse) = ^(NSModalResponse response) {
        if (response != NSAlertSecondButtonReturn) return;
        t_size idx = SVFindPlaylistExact(SVToStd(name), hint);
        if (idx == pfc_infinite) return;
        try {
            playlist_manager::get()->remove_playlist(idx);
        } catch (...) {
            console::info("[ShellVanced] delete playlist failed");
        }
    };
    if (self.view.window) {
        [alert beginSheetModalForWindow:self.view.window completionHandler:confirm];
    } else {
        confirm([alert runModal]);
    }
}

#pragma mark Inline rename

- (void)beginRenameAtRow:(NSInteger)row {
    SVSidebarItem *item = [self playlistItemAtRow:row];
    if (!item || !self.view.window) return;
    [_table scrollRowToVisible:row];
    SVPlaylistCellView *cell = [_table viewAtColumn:0 row:row makeIfNecessary:YES];
    if (![cell isKindOfClass:[SVPlaylistCellView class]]) return;

    _editingName = [item.title copy];
    _editingIndexHint = item.playlistIndex;
    _renameCancelled = NO;
    cell.textField.editable = YES;
    cell.textField.selectable = YES;
    cell.textField.delegate = self;
    [self.view.window makeFirstResponder:cell.textField];   // selects the whole name
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    if (control == [self libraryHeaderView].searchField) {
        if (selector == @selector(cancelOperation:)) {   // Esc
            [self closeSearchReturningFocus:YES];
            return YES;
        }
        if (selector == @selector(moveDown:)) {
            [self searchMoveIntoList];
            return YES;
        }
        return NO;
    }
    if (selector == @selector(cancelOperation:) && _editingName) {
        _renameCancelled = YES;
        ((NSTextField *)control).stringValue = _editingName;
        [self.view.window makeFirstResponder:_table];
        return YES;
    }
    return NO;
}

- (void)controlTextDidChange:(NSNotification *)note {
    if (note.object == [self libraryHeaderView].searchField) [self searchTextChanged];
}

- (void)controlTextDidEndEditing:(NSNotification *)note {
    NSTextField *field = note.object;
    if (field == (id)[self libraryHeaderView].searchField) return;   // leaving the search field keeps it open
    if (!_editingName || ![field isKindOfClass:[NSTextField class]]) return;

    NSString *original = _editingName;
    t_size hint = _editingIndexHint;
    BOOL cancelled = _renameCancelled;
    _editingName = nil;
    _editingIndexHint = pfc_infinite;
    _renameCancelled = NO;
    field.editable = NO;
    field.selectable = NO;
    field.delegate = nil;

    if (cancelled) {
        field.stringValue = original;
    } else {
        NSString *typed = [field.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![self commitRenameFrom:original hint:hint to:typed]) field.stringValue = original;
    }

    // After Return/Escape focus would otherwise be left on the (now read-only)
    // field or the window; hand it back to the list. A click elsewhere keeps
    // its new target.
    NSWindow *window = self.view.window;
    NSTableView *table = _table;
    dispatch_async(dispatch_get_main_queue(), ^{
        id fr = window.firstResponder;
        BOOL stranded = fr == nil || fr == window || fr == field ||
            ([fr isKindOfClass:[NSTextView class]] && ((NSTextView *)fr).delegate == (id)field);
        if (stranded) [window makeFirstResponder:table];
    });
    if (_reloadPending) {
        _reloadPending = NO;
        [self rebuildItemsReloading:NO];
    }
}

// Returns NO (and beeps when the name is unusable) if nothing was renamed.
- (BOOL)commitRenameFrom:(NSString *)original hint:(t_size)hint to:(NSString *)typed {
    if (typed.length == 0 || [typed isEqualToString:original]) return NO;
    std::string oldName = SVToStd(original), newName = SVToStd(typed);
    try {
        auto pm = playlist_manager::get();
        t_size idx = SVFindPlaylistExact(oldName, hint);
        if (idx == pfc_infinite) return NO;
        // foobar matches names case-insensitively (find_playlist); refuse a
        // name that would alias another playlist or the Now Playing queue.
        t_size clash = pm->find_playlist(newName.c_str(), SIZE_MAX);
        bool isQueueName = pfc::stricmp_ascii(newName.c_str(), shellcore::kNowPlayingPlaylistName) == 0;
        if ((clash != pfc_infinite && clash != idx) || isQueueName) {
            NSBeep();
            return NO;
        }
        pm->playlist_rename(idx, newName.c_str(), SIZE_MAX);
        return YES;
    } catch (...) {
        console::info("[ShellVanced] rename failed");
    }
    return NO;
}

#pragma mark Keyboard

- (NSInteger)firstSelectableListRow {
    for (NSUInteger i = 0; i < _items.count; i++)
        if ([_items[i] isSelectable]) return (NSInteger)i;
    return -1;
}

// Down from the last pinned row: into the first list row. Between the pinned rows the table moves itself.
- (BOOL)handleHomeKey:(NSEvent *)event {
    if (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                               NSEventModifierFlagControl | NSEventModifierFlagShift)) return NO;
    if (event.charactersIgnoringModifiers.length != 1 ||
        [event.charactersIgnoringModifiers characterAtIndex:0] != NSDownArrowFunctionKey) return NO;
    const NSInteger homeSel = _homeTable.selectedRow;
    if (_homeRowCount > 1 && homeSel >= 0 && homeSel < _homeRowCount - 1) return NO;   // the table moves to the next pinned row
    NSInteger first = [self firstSelectableListRow];
    if (first < 0) return YES;
    [self.view.window makeFirstResponder:_table];
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)first] byExtendingSelection:NO];
    [_table scrollRowToVisible:first];
    return YES;
}

- (BOOL)handleTableKey:(NSEvent *)event {
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                      NSEventModifierFlagControl | NSEventModifierFlagShift);
    if (mods != 0 || event.charactersIgnoringModifiers.length != 1) return NO;
    unichar c = [event.charactersIgnoringModifiers characterAtIndex:0];
    NSInteger row = _table.selectedRow;
    if (c == NSUpArrowFunctionKey && row >= 0 && row == [self firstSelectableListRow]) {
        [self.view.window makeFirstResponder:_homeTable];   // Up from the first row reaches the last pinned row
        [_homeTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)(_homeRowCount - 1)] byExtendingSelection:NO];
        return YES;
    }
    if (![self playlistItemAtRow:row]) return NO;
    if (c == '\r' || c == 3) {            // Return / Enter: rename (Finder convention)
        [self beginRenameAtRow:row];
        return YES;
    }
    if (c == 0x7F || c == NSDeleteFunctionKey) {
        [self deleteRow:row];
        return YES;
    }
    return NO;
}

#pragma mark Context menu

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    NSInteger row = _table.clickedRow;
    SVSidebarItem *item = [self playlistItemAtRow:row];
    if (item) {
        NSMenuItem *play = [menu addItemWithTitle:@"Play" action:@selector(menuPlay:) keyEquivalent:@""];
        play.target = self;
        play.representedObject = item.title;
        [menu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *rename = [menu addItemWithTitle:@"Rename" action:@selector(menuRename:) keyEquivalent:@""];
        rename.target = self;
        rename.representedObject = item.title;
        NSMenuItem *del = [menu addItemWithTitle:@"Delete…" action:@selector(menuDelete:) keyEquivalent:@""];
        del.target = self;
        del.representedObject = item.title;
        [menu addItem:[NSMenuItem separatorItem]];
    }
    NSMenuItem *add = [menu addItemWithTitle:@"New Playlist" action:@selector(addClicked:) keyEquivalent:@""];
    add.target = self;
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(menuPlay:)) {
        return [self playlistItemAtRow:[self rowForPlaylistNamed:menuItem.representedObject]].itemCount > 0;
    }
    return YES;
}

- (void)menuPlay:(NSMenuItem *)sender   { [self playRow:[self rowForPlaylistNamed:sender.representedObject]]; }
- (void)menuRename:(NSMenuItem *)sender { [self beginRenameAtRow:[self rowForPlaylistNamed:sender.representedObject]]; }
- (void)menuDelete:(NSMenuItem *)sender { [self deleteRow:[self rowForPlaylistNamed:sender.representedObject]]; }

#pragma mark Playlist covers

// A playlist's items changed (even at the same count, e.g. a reorder): refresh just that row's
// cover on its visible cell. Never reloads rows (search focus, rename and selection stay put).
- (void)playlistMosaicDidChange:(NSNotification *)note {
    NSString *name = note.userInfo[@"name"];
    const NSInteger row = [self rowForPlaylistNamed:name];
    SVSidebarItem *item = [self playlistItemAtRow:row];
    if (!item) return;
    SVPlaylistCellView *cell = [_table viewAtColumn:0 row:row makeIfNecessary:NO];
    if ([cell isKindOfClass:[SVPlaylistCellView class]] && [cell.playlistName isEqualToString:name])
        [self loadCoverForCell:cell playlist:item.title count:item.itemCount];
}

// Asks for the playlist's mosaic and sets it straight on the cell (never reloads rows).
- (void)loadCoverForCell:(SVPlaylistCellView *)cell playlist:(NSString *)name count:(t_size)count {
    NSString *wanted = [name copy];
    cell.coverCount = count;
    __weak SVPlaylistCellView *weakCell = cell;
    [[SVCoverMosaic shared] mosaicForPlaylistNamed:wanted size:kPlaylistThumbSize completion:^(NSImage *image) {
        SVPlaylistCellView *c = weakCell;
        // The cell may have been reused for another playlist meanwhile.
        // A newer request (other playlist, or the same one after a count change) supersedes this one.
        if (!c || ![c.playlistName isEqualToString:wanted] || c.coverCount != count) return;
        c.thumb.image = image;   // nil: no art, keep the placeholder
    }];
}

#pragma mark NSTableViewDataSource / Delegate

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    if (tableView == _homeTable) return _homeRowCount;
    return (NSInteger)_items.count;
}

- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row {
    if (tableView == _homeTable) return NO;
    return _items[(NSUInteger)row].kind == SVRowKindLibraryHeader;
}

- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row {
    if (tableView == _homeTable) return kRowHeight;
    switch (_items[(NSUInteger)row].kind) {
        case SVRowKindLibraryHeader: return kHeaderRowHeight + (_searchOpen ? kSearchExtraHeight : 0);
        case SVRowKindSection:       return kSectionRowHeight;
        case SVRowKindArtist:
        case SVRowKindLabel:         return kArtistRowHeight;
        case SVRowKindPlaylist:      return kPlaylistRowHeight;
        default:                     return kRowHeight;
    }
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
    if (tableView == _homeTable) return YES;
    return [_items[(NSUInteger)row] isSelectable];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (tableView == _homeTable) {
        SVIconRowCellView *v = [tableView makeViewWithIdentifier:@"home" owner:self];
        if (!v) {
            v = [[SVIconRowCellView alloc] initWithFrame:NSZeroRect];
            v.identifier = @"home";
        }
        const DestKind kind = (NSUInteger)row < _homeKinds.size() ? _homeKinds[(NSUInteger)row] : DestKind::Albums;
        NSString *symbol = @"square.grid.2x2", *name = @"Albums";
        if (kind == DestKind::Bandcamp) { symbol = @"cloud"; name = @"Bandcamp"; }
        else if (kind == DestKind::Wishlist) { symbol = @"heart"; name = @"Wishlist"; }
        v.imageView.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
        v.textField.stringValue = name;
        [v setShortcutText:[@"\u2318" stringByAppendingString:SVToNS(shellcore::homeRowKey(kind))]];
        [v setHintsOn:_hintsOn animated:NO];
        v.textField.editable = NO;
        v.textField.selectable = NO;
        return v;
    }
    SVSidebarItem *item = _items[(NSUInteger)row];
    switch (item.kind) {
        case SVRowKindLibraryHeader: {
            SVLibraryHeaderView *v = [tableView makeViewWithIdentifier:@"header" owner:self];
            if (!v) {
                v = [[SVLibraryHeaderView alloc] initWithFrame:NSZeroRect];
                v.identifier = @"header";
                v.addButton.target = self;
                v.addButton.action = @selector(addClicked:);
                v.searchButton.target = self;
                v.searchButton.action = @selector(searchClicked:);
                v.searchField.delegate = self;
                NSButtonCell *cancel = [(NSSearchFieldCell *)v.searchField.cell cancelButtonCell];
                cancel.target = self;
                cancel.action = @selector(searchCancelClicked:);
                v.playlistsChip.target = self;
                v.playlistsChip.action = @selector(chipClicked:);
                v.artistsChip.target = self;
                v.artistsChip.action = @selector(chipClicked:);
                v.labelsChip.target = self;
                v.labelsChip.action = @selector(chipClicked:);
            }
            _shownHeader = v;
            [self configureChips:v];
            v.searchExpanded = _searchOpen;
            if (!v.searchField.currentEditor) v.searchField.stringValue = _searchOpen ? (_query ?: @"") : @"";
            return v;
        }
        case SVRowKindSection: {
            NSTableCellView *v = [tableView makeViewWithIdentifier:@"section" owner:self];
            if (!v) {
                v = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
                v.identifier = @"section";
                NSTextField *label = [NSTextField labelWithString:@""];
                label.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium];
                label.textColor = [NSColor tertiaryLabelColor];
                label.translatesAutoresizingMaskIntoConstraints = NO;
                [v addSubview:label];
                v.textField = label;
                [NSLayoutConstraint activateConstraints:@[
                    [label.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:8],
                    [label.bottomAnchor constraintEqualToAnchor:v.bottomAnchor constant:-3],
                ]];
            }
            v.textField.stringValue = item.title;
            return v;
        }
        case SVRowKindNote: {
            NSTableCellView *v = [tableView makeViewWithIdentifier:@"note" owner:self];
            if (!v) {
                v = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
                v.identifier = @"note";
                NSTextField *label = [NSTextField labelWithString:@""];
                label.font = [NSFont systemFontOfSize:12];
                label.textColor = [NSColor tertiaryLabelColor];
                label.lineBreakMode = NSLineBreakByTruncatingTail;
                label.translatesAutoresizingMaskIntoConstraints = NO;
                [v addSubview:label];
                v.textField = label;
                [NSLayoutConstraint activateConstraints:@[
                    [label.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:kPlaylistNameInset],   // lines up with playlist names
                    [label.trailingAnchor constraintLessThanOrEqualToAnchor:v.trailingAnchor constant:-8],
                    [label.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
                ]];
            }
            v.textField.stringValue = item.title;
            return v;
        }
        case SVRowKindArtist:
        case SVRowKindLabel: {
            SVArtistCellView *v = [tableView makeViewWithIdentifier:@"artist" owner:self];
            if (!v) {
                v = [[SVArtistCellView alloc] initWithFrame:NSZeroRect];
                v.identifier = @"artist";
            }
            v.artistName = item.title;
            v.wishlistOnly = [_wishlistOnly containsObject:item.title];
            v.textField.stringValue = item.title;
            v.imageView.image = [SVArtistCellView placeholderPhoto];
            v.imageView.contentTintColor = [NSColor tertiaryLabelColor];
            NSString *name = item.title;
            __weak SVArtistCellView *weakCell = v;
            [[SVArtistImageProvider shared] imageForArtist:name size:kArtistPhotoSize completion:^(NSImage *image) {
                SVArtistCellView *cell = weakCell;
                // The cell may have been reused for another artist meanwhile.
                if (!image || !cell || ![cell.artistName isEqualToString:name]) return;
                cell.imageView.image = image;
                cell.imageView.contentTintColor = nil;
            }];
            return v;
        }
        case SVRowKindPlaylist: {
            SVPlaylistCellView *v = [tableView makeViewWithIdentifier:@"row" owner:self];
            if (!v) {
                v = [[SVPlaylistCellView alloc] initWithFrame:NSZeroRect];
                v.identifier = @"row";
            }
            // A reused cell that showed another playlist drops its cover; the same playlist keeps it
            // until the new one arrives (no placeholder flash on row reloads).
            if (![v.playlistName isEqualToString:item.title]) v.thumb.image = nil;
            v.playlistName = item.title;
            v.textField.stringValue = item.title;
            v.textField.editable = NO;
            v.textField.selectable = NO;
            v.songsField.stringValue = item.detail ?: @"";
            [self loadCoverForCell:v playlist:item.title count:item.itemCount];
            return v;
        }
    }
    return nil;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (_reflecting) return;
    if (notification.object == _homeTable) {
        if (_homeTable.selectedRow < 0) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self reflectDestination:self->_reflected scroll:NO]; });
            return;
        }
        _reflecting = YES;
        [_table deselectAll:nil];
        _reflecting = NO;
        const NSInteger pickedRow = _homeTable.selectedRow;
        Destination pinned{(NSUInteger)pickedRow < _homeKinds.size() ? _homeKinds[(NSUInteger)pickedRow] : DestKind::Albums, ""};
        if (pinned == _reflected) return;
        _reflected = pinned;
        [self.delegate sidebar:self didChooseDestination:pinned];
        return;
    }
    NSInteger row = _table.selectedRow;
    if (row < 0) {
        // Clicking empty space: keep showing what the content shows.
        dispatch_async(dispatch_get_main_queue(), ^{ [self reflectDestination:self->_reflected scroll:NO]; });
        return;
    }
    SVSidebarItem *item = _items[(NSUInteger)row];
    if (_homeTable.selectedRow >= 0) {
        _reflecting = YES;
        [_homeTable deselectAll:nil];
        _reflecting = NO;
    }
    Destination d;
    switch (item.kind) {
        case SVRowKindPlaylist: d = {DestKind::Playlist, SVToStd(item.title)}; break;
        case SVRowKindArtist:
        case SVRowKindLabel:
            // Labels open the same page; remember which row was clicked (the name can be in both lists).
            _pickedName = [item.title copy];
            _pickedLabel = item.kind == SVRowKindLabel;
            d = {DestKind::Artist, SVToStd(item.title)};
            break;
        default: return;
    }
    if (d == _reflected) return;
    _reflected = d;
    [self.delegate sidebar:self didChooseDestination:d];
}

#pragma mark Drag and drop

- (NSDragOperation)tableView:(NSTableView *)tableView
                validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)op {
    // Tracks always append to the playlist under the cursor.
    SVSidebarItem *target = [self playlistItemAtRow:row];
    if (!target) return NSDragOperationNone;
    if (op != NSTableViewDropOn) [tableView setDropRow:row dropOperation:NSTableViewDropOn];

    NSPasteboard *pb = info.draggingPasteboard;
    // validateDrop runs on every mouse move: decode the payload once per drag.
    if (pb.changeCount != _dragChangeCount) {
        _dragChangeCount = pb.changeCount;
        _dragRows = SVReadRowsPayload(pb);
        _dragHasFiles = !_dragRows && SVReadFileURLs(pb).count > 0;
    }
    if (NSDictionary *rows = _dragRows) {
        NSNumber *src = rows[@"sourcePlaylist"];
        if (src && src.integerValue >= 0 &&
            SVPlaylistName((t_size)src.integerValue) == SVToStd(target.title)) {
            return NSDragOperationNone;   // dropping a playlist's rows on itself
        }
        return NSDragOperationCopy;
    }
    return _dragHasFiles ? NSDragOperationCopy : NSDragOperationNone;
}

- (BOOL)tableView:(NSTableView *)tableView
       acceptDrop:(id<NSDraggingInfo>)info
              row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)op {
    SVSidebarItem *target = [self playlistItemAtRow:row];
    if (!target) return NO;
    std::string targetName = SVToStd(target.title);
    NSPasteboard *pb = info.draggingPasteboard;
    try {
        if (NSDictionary *rows = SVReadRowsPayload(pb)) {
            return [self acceptRows:rows into:targetName hint:target.playlistIndex];
        }
        NSArray<NSURL *> *urls = SVReadFileURLs(pb);
        if (urls.count == 0) return NO;
        auto notify = fb2k::service_new<SVDropImportNotify>(targetName);
        for (NSURL *url in urls) {
            if (url.isFileURL && url.path.length) notify->m_paths.add_item(url.path.UTF8String);
        }
        if (notify->m_paths.get_count() == 0) return NO;
        notify->start();
        return YES;
    } catch (...) {
        console::info("[ShellVanced] drop failed");
    }
    return NO;
}

// Rows from a playlist are copied as handles (keeps subsongs) when the source
// still matches the dragged paths; otherwise the paths are imported.
- (BOOL)acceptRows:(NSDictionary *)rows into:(const std::string &)targetName hint:(t_size)hint {
    auto pm = playlist_manager::get();
    t_size target = SVFindPlaylistExact(targetName, hint);
    if (target == pfc_infinite) return NO;

    NSNumber *src = rows[@"sourcePlaylist"];
    NSArray<NSNumber *> *indices = rows[@"indices"];
    NSArray<NSString *> *paths = rows[@"paths"];

    if (src && src.integerValue >= 0 && indices.count > 0 &&
        (t_size)src.integerValue < pm->get_playlist_count()) {
        t_size source = (t_size)src.integerValue;
        t_size count = pm->playlist_get_item_count(source);
        pfc::bit_array_bittable mask(count);
        bool valid = count > 0;
        for (NSNumber *n in indices) {
            t_size i = (t_size)n.integerValue;
            if (i >= count) { valid = false; break; }
            mask.set(i, true);
        }
        if (valid) {
            metadb_handle_list handles;
            pm->playlist_get_items(source, handles, mask);
            bool matches = handles.get_count() == indices.count;
            if (matches && paths.count == handles.get_count()) {
                // indices are ascending in SimPlaylist's payload, as is the mask order
                for (t_size i = 0; i < handles.get_count(); ++i) {
                    if (strcmp(handles[i]->get_path(), paths[i].UTF8String ?: "") != 0) { matches = false; break; }
                }
            }
            if (matches && handles.get_count() > 0) {
                pm->playlist_insert_items(target, pm->playlist_get_item_count(target), handles, pfc::bit_array_false());
                return YES;
            }
        }
    }

    if (paths.count == 0) return NO;
    auto notify = fb2k::service_new<SVDropImportNotify>(targetName);
    notify->m_noFilter = true;   // keep the dragged selection exactly as is
    for (NSString *p in paths) {
        if (p.length) notify->m_paths.add_item(p.UTF8String);
    }
    notify->start();
    return YES;
}

@end
