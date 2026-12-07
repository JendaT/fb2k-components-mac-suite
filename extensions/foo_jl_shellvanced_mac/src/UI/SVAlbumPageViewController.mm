//
//  SVAlbumPageViewController.mm
//  foo_jl_shellvanced_mac
//

#import "SVAlbumPageViewController.h"
#import <ImageIO/ImageIO.h>
#include <algorithm>
#include <atomic>
#include <memory>
#include <set>
#include <unordered_set>
#include <vector>
#include "../fb2k_sdk.h"
#include "../../../../shared/UpNext.h"   // after the SDK include
#import "../../../../shared/UIStyles.h"
#include "../../../../shared/ArtistNames.h"
#include "../Core/ShellCore.h"
#include "../Core/PlaylistPageCore.h"
#include "../Core/BrandLinkCore.h"
#import "SVBrandLinkButton.h"
#include "../Integration/ShellPlaylists.h"
#include "../Integration/SVRatingCommand.h"
#include "../Integration/SVRemoteAlbums.h"
#include "../Core/WishlistCore.h"
#import "SVPlaylistPageViews.h"
#import "SVPlaylistPageMenu.h"   // SVPlaylistPageIsShutDown
#import "../Artists/SVArtistLibrary.h"

static const CGFloat kCoverSize = 200.0;
static const CGFloat kPad = 24.0;
static const CGFloat kHeaderHeight = kCoverSize + 2 * kPad;
static const CGFloat kRowHeight = 28.0;
static const CGFloat kRatingColumnMinWidth = 520.0;  // table narrower than this: Rating column hidden
static const CGFloat kRatingColumnWidth = 80.0;
static const CGFloat kNameMinWidth = 100.0;         // the label (and 1.5x for the artist) keeps at least this much of its text on a long line
static const t_size kRatingSampleSize = 5;           // handles passed to SVRatingAvailable

#pragma mark - Small views

// Table that forwards plain key presses (Return, Q) to the page.
@interface SVAlbumTrackTable : NSTableView
@property (nonatomic, copy, nullable) BOOL (^keyHandler)(NSEvent *event);
@end

@implementation SVAlbumTrackTable
- (void)keyDown:(NSEvent *)event {
    if (self.keyHandler && self.keyHandler(event)) return;
    [super keyDown:event];
}
// Let star clicks through to the rating cell instead of tracking them as row selection.
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event {
    if ([responder isKindOfClass:[SVPlaylistRatingCell class]] && [(SVPlaylistRatingCell *)responder isStarClick:event]) return YES;
    return [super validateProposedFirstResponder:responder forEvent:event];
}
@end

// Borderless artist link: underlined while hovered.
@interface SVAlbumLinkButton : NSButton
@property (nonatomic) BOOL linkEnabled;
- (void)setLinkTitle:(NSString *)title;
@end

@implementation SVAlbumLinkButton {
    NSTrackingArea *_tracking;
    BOOL _hovered;
    NSString *_linkTitle;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.bordered = NO;
        self.buttonType = NSButtonTypeMomentaryChange;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.alignment = NSTextAlignmentLeft;
        [self setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    return self;
}
- (void)setLinkTitle:(NSString *)title { _linkTitle = [title copy]; [self refresh]; }
- (void)setLinkEnabled:(BOOL)linkEnabled {
    _linkEnabled = linkEnabled;
    self.enabled = linkEnabled;
    [self refresh];
}
- (void)refresh {
    NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
    para.lineBreakMode = NSLineBreakByTruncatingTail;   // a long name gives way instead of pushing the line wider
    NSMutableDictionary *attrs = [@{
        NSParagraphStyleAttributeName: para,
        NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: _linkEnabled ? fb2k_ui::textColor() : fb2k_ui::secondaryTextColor(),
    } mutableCopy];
    if (_linkEnabled && _hovered) attrs[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    self.attributedTitle = [[NSAttributedString alloc] initWithString:_linkTitle ?: @"" attributes:attrs];
    [self invalidateIntrinsicContentSize];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                               owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)mouseEntered:(NSEvent *)event { _hovered = YES; [self refresh]; }
- (void)mouseExited:(NSEvent *)event  { _hovered = NO;  [self refresh]; }
- (void)resetCursorRects {
    if (_linkEnabled) [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
}
@end

static NSImage *SVDecodeThumbnail(NSData *data, CGFloat maxPixels) {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
    if (!src) return nil;
    NSDictionary *opts = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(maxPixels),
    };
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (!cg) return nil;
    NSImage *img = [[NSImage alloc] initWithCGImage:cg size:NSZeroSize];
    CGImageRelease(cg);
    return img;
}

#pragma mark - Controller

@interface SVAlbumPageViewController () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSMenuItemValidation>
- (void)sv_metadbChanged:(metadb_handle_list_cref)items;
- (void)sv_dropObservers;
@end

namespace {

NSHashTable<SVAlbumPageViewController *> *g_albumPages = nil;   // weak; for on_quit

// Ratings can change anywhere (this page, the bar, another view): refresh the affected rows.
// Self-registers in the constructor, unregisters in the destructor. Main thread only.
class SVAlbumMetadbObserver : public metadb_io_callback_dynamic_impl_base {
public:
    explicit SVAlbumMetadbObserver(SVAlbumPageViewController *owner) : m_owner(owner) {}
    void on_changed_sorted(metadb_handle_list_cref items, bool) override {
        if (SVPlaylistPageIsShutDown()) return;
        [m_owner sv_metadbChanged:items];
    }
private:
    __weak SVAlbumPageViewController *m_owner;
};

// Unregisters the pages' callbacks while foobar's services still exist.
class sv_album_page_initquit : public initquit {
public:
    void on_quit() override {
        for (SVAlbumPageViewController *page in g_albumPages.allObjects) [page sv_dropObservers];
    }
};
FB2K_SERVICE_FACTORY(sv_album_page_initquit);

} // namespace

@implementation SVAlbumPageViewController {
    // Header
    NSImageView *_cover;
    NSTextField *_captionLabel;
    NSTextField *_titleLabel;
    SVAlbumLinkButton *_artistLink;
    NSTextField *_labelSep;              // " on " between the artist and the label
    SVAlbumLinkButton *_labelLink;       // the seller of a Bandcamp album, when it is not the artist
    NSLayoutConstraint *_artistMinWidth; // a long line shortens a name, never to nothing
    NSLayoutConstraint *_labelMinWidth;
    NSTextField *_metaLabel;
    NSButton *_playButton;
    NSButton *_shuffleButton;
    SVBrandLinkGroup *_linkGroup;
    SVAlbumTrackTable *_table;
    NSTableColumn *_artistColumn;
    NSTableColumn *_ratingColumn;        // added before Time once SVRatingAvailable says YES
    BOOL _ratingColumnAdded;
    SVAlbumMetadbObserver *_metadbObserver;

    // Data
    NSString *_key;
    NSString *_albumTitle;
    NSString *_albumArtist;
    NSString *_year;
    NSString *_linkArtist;               // index spelling of the primary artist; nil = not linkable
    NSString *_linkLabel;                // name the label link opens; nil = shown as plain text
    metadb_handle_list _handles;
    NSMutableArray<NSString *> *_titles;
    NSMutableArray<NSString *> *_artists;
    NSMutableArray<NSString *> *_lengths;
    std::vector<NSInteger> _ratings;     // 0-5 per row
    BOOL _selectFirstWhenLoaded;         // selectFirstTrack was asked before the songs arrived
    NSString *_selectPathWhenLoaded;     // selectTrackWithPath: was asked before the songs arrived
    uint32_t _selectSubsongWhenLoaded;
    NSUInteger _token;                   // discards stale async results
    std::shared_ptr<std::atomic<NSUInteger>> _tokenBox;   // same value, readable from the scan thread
}

- (NSString *)albumKey { return _key; }

- (NSUInteger)bumpToken {
    if (!_tokenBox) _tokenBox = std::make_shared<std::atomic<NSUInteger>>(0);
    _tokenBox->store(++_token);
    return _token;
}

- (void)stopLoading { [self bumpToken]; }

- (void)selectFirstTrack {
    _selectPathWhenLoaded = nil;
    if (_handles.get_count() == 0) { _selectFirstWhenLoaded = YES; return; }   // the background lookup is still running
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
}

- (void)selectTrackWithPath:(NSString *)path subsong:(uint32_t)subsong {
    _selectFirstWhenLoaded = NO;
    if (_handles.get_count() == 0) {   // the background lookup is still running
        _selectPathWhenLoaded = [path copy];
        _selectSubsongWhenLoaded = subsong;
        return;
    }
    _selectPathWhenLoaded = nil;
    NSUInteger row = 0;
    const char *want = path.UTF8String ?: "";
    for (t_size i = 0; i < _handles.get_count(); i++) {
        if (_handles[i]->get_subsong_index() == subsong && strcmp(_handles[i]->get_path(), want) == 0) { row = i; break; }
    }
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [_table scrollRowToVisible:(NSInteger)row];
}
- (NSTableView *)tableView { return _table; }

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self sv_dropObservers];
}

- (void)sv_dropObservers {
    // After on_quit the pointer is already gone; never touch the manager again.
    delete _metadbObserver;
    _metadbObserver = nullptr;
}

#pragma mark View

- (void)loadView {
    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 680, 560)];
    root.material = NSVisualEffectMaterialSidebar;           // same backdrop as AlbumViewVanced
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateActive;
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.view = root;

    _titles = [NSMutableArray array];
    _artists = [NSMutableArray array];
    _lengths = [NSMutableArray array];

    // --- Header
    NSView *header = [[NSView alloc] initWithFrame:NSZeroRect];
    header.translatesAutoresizingMaskIntoConstraints = NO;

    _cover = [[NSImageView alloc] initWithFrame:NSZeroRect];
    _cover.imageScaling = NSImageScaleProportionallyUpOrDown;
    _cover.translatesAutoresizingMaskIntoConstraints = NO;
    _cover.wantsLayer = YES;
    _cover.layer.cornerRadius = 8;
    _cover.layer.masksToBounds = YES;
    _cover.layer.backgroundColor = [[NSColor labelColor] colorWithAlphaComponent:0.08].CGColor;
    _cover.accessibilityLabel = @"Album cover";

    _captionLabel = [NSTextField labelWithString:@"Album"];
    _captionLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    _captionLabel.textColor = fb2k_ui::secondaryTextColor();
    _captionLabel.translatesAutoresizingMaskIntoConstraints = NO;

    _titleLabel = [NSTextField labelWithString:@""];
    _titleLabel.font = [NSFont systemFontOfSize:40 weight:NSFontWeightBold];
    _titleLabel.textColor = fb2k_ui::textColor();
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];

    _artistLink = [[SVAlbumLinkButton alloc] initWithFrame:NSZeroRect];
    _artistLink.target = self;
    _artistLink.action = @selector(artistClicked:);

    _metaLabel = [NSTextField labelWithString:@""];
    _metaLabel.font = [NSFont systemFontOfSize:13];
    _metaLabel.textColor = fb2k_ui::secondaryTextColor();
    _metaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_metaLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

    // Artist  on Label  • year • songs: the label link is the artist link's twin. Hidden parts leave no gap.
    // When the line is too long the stats give way first, then the label, then the artist.
    _labelSep = [NSTextField labelWithString:@" on "];
    _labelSep.font = [NSFont systemFontOfSize:13];
    _labelSep.textColor = fb2k_ui::secondaryTextColor();
    _labelSep.translatesAutoresizingMaskIntoConstraints = NO;
    _labelSep.hidden = YES;
    [_labelSep setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
    _labelLink = [[SVAlbumLinkButton alloc] initWithFrame:NSZeroRect];
    _labelLink.target = self;
    _labelLink.action = @selector(labelClicked:);
    _labelLink.hidden = YES;
    _labelLink.accessibilityLabel = @"Label";
    [_artistLink setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow + 20 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_labelLink setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow + 10 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_metaLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 20 forOrientation:NSLayoutConstraintOrientationHorizontal];

    _artistMinWidth = [_artistLink.widthAnchor constraintGreaterThanOrEqualToConstant:0];
    _labelMinWidth = [_labelLink.widthAnchor constraintGreaterThanOrEqualToConstant:0];
    _artistMinWidth.priority = _labelMinWidth.priority = NSLayoutPriorityDefaultHigh - 10;   // below the " on " so it is never squeezed out
    _artistMinWidth.active = _labelMinWidth.active = YES;

    NSStackView *meta = [NSStackView stackViewWithViews:@[_artistLink, _labelSep, _labelLink, _metaLabel]];
    meta.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    meta.spacing = 0;
    meta.alignment = NSLayoutAttributeFirstBaseline;
    meta.detachesHiddenViews = YES;
    meta.translatesAutoresizingMaskIntoConstraints = NO;

    _playButton = [NSButton buttonWithTitle:@"Play" target:self action:@selector(playClicked:)];
    _playButton.bezelStyle = NSBezelStyleRounded;
    _playButton.bezelColor = [NSColor controlAccentColor];
    _playButton.keyEquivalent = @"";
    _playButton.translatesAutoresizingMaskIntoConstraints = NO;

    _shuffleButton = [NSButton buttonWithTitle:@"Shuffle" target:self action:@selector(shuffleClicked:)];
    _shuffleButton.bezelStyle = NSBezelStyleRounded;
    _shuffleButton.translatesAutoresizingMaskIntoConstraints = NO;

    // The Bandcamp icon follows the title on its line. The title truncates first; with no link the
    // group is hidden, so the stack leaves no gap and the title keeps the full width.
    _linkGroup = [[SVBrandLinkGroup alloc] initWithSoundCloud:NO];
    NSStackView *titleLine = [NSStackView stackViewWithViews:@[_titleLabel, _linkGroup]];
    titleLine.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    titleLine.alignment = NSLayoutAttributeCenterY;
    titleLine.spacing = 8;
    titleLine.detachesHiddenViews = YES;
    titleLine.translatesAutoresizingMaskIntoConstraints = NO;

    for (NSView *v in @[_cover, _captionLabel, titleLine, meta, _playButton, _shuffleButton]) [header addSubview:v];
    [root addSubview:header];

    // --- Track table
    _table = [[SVAlbumTrackTable alloc] initWithFrame:NSZeroRect];
    _table.style = NSTableViewStyleFullWidth;
    _table.backgroundColor = [NSColor clearColor];
    _table.rowHeight = kRowHeight;
    _table.intercellSpacing = NSMakeSize(8, 0);
    _table.allowsMultipleSelection = YES;
    _table.allowsEmptySelection = YES;
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(rowDoubleClicked:);
    _table.accessibilityLabel = @"Tracks";

    struct Col { NSString *ident; NSString *title; CGFloat min, max, width; };
    const Col cols[] = {
        {@"num",    @"#",      40,  48,  44},
        {@"title",  @"Title", 140, 4000, 320},
        {@"artist", @"Artist", 100, 4000, 200},
        {@"time",   @"Time",   56,  72,  64},
    };
    for (const Col &c : cols) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:c.ident];
        col.title = c.title;
        col.minWidth = c.min;
        col.maxWidth = c.max;
        col.width = c.width;
        col.resizingMask = (c.max > 1000) ? NSTableColumnAutoresizingMask : NSTableColumnNoResizing;
        if ([c.ident isEqualToString:@"time"] || [c.ident isEqualToString:@"num"])
            col.headerCell.alignment = NSTextAlignmentRight;
        [_table addTableColumn:col];
        if ([c.ident isEqualToString:@"artist"]) _artistColumn = col;
    }
    _artistColumn.hidden = YES;

    // Rating: created now, inserted before Time by -updateRatingColumn when rating commands exist.
    _ratingColumn = [[NSTableColumn alloc] initWithIdentifier:@"rating"];
    _ratingColumn.minWidth = _ratingColumn.maxWidth = _ratingColumn.width = kRatingColumnWidth;
    _ratingColumn.resizingMask = NSTableColumnNoResizing;
    _ratingColumn.title = @"Rating";

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.delegate = self;
    _table.menu = menu;

    __weak SVAlbumPageViewController *weakSelf = self;
    _table.keyHandler = ^BOOL(NSEvent *event) { return [weakSelf handleTableKey:event]; };

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.documentView = _table;
    [root addSubview:scroll];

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
        [_captionLabel.bottomAnchor constraintEqualToAnchor:titleLine.topAnchor constant:-2],

        [titleLine.leadingAnchor constraintEqualToAnchor:_captionLabel.leadingAnchor],
        [titleLine.trailingAnchor constraintLessThanOrEqualToAnchor:header.trailingAnchor constant:-kPad],
        [titleLine.bottomAnchor constraintEqualToAnchor:meta.topAnchor constant:-6],

        [meta.leadingAnchor constraintEqualToAnchor:_captionLabel.leadingAnchor],
        [meta.trailingAnchor constraintLessThanOrEqualToAnchor:header.trailingAnchor constant:-kPad],
        [meta.bottomAnchor constraintEqualToAnchor:_playButton.topAnchor constant:-14],

        [_playButton.leadingAnchor constraintEqualToAnchor:_captionLabel.leadingAnchor],
        [_playButton.bottomAnchor constraintEqualToAnchor:_cover.bottomAnchor],
        [_playButton.widthAnchor constraintEqualToConstant:90],

        [_shuffleButton.leadingAnchor constraintEqualToAnchor:_playButton.trailingAnchor constant:10],
        [_shuffleButton.centerYAnchor constraintEqualToAnchor:_playButton.centerYAnchor],
        [_shuffleButton.widthAnchor constraintEqualToConstant:90],

        [scroll.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:kPad - 8],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-(kPad - 8)],
        [scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(remoteAlbumsChanged:)
                                                 name:SVRemoteAlbumsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(remoteAlbumsChanged:)
                                                 name:SVWishlistDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(artistLibraryChanged:)
                                                 name:SVArtistLibraryDidChangeNotification object:nil];
    if (!g_albumPages) g_albumPages = [NSHashTable weakObjectsHashTable];
    [g_albumPages addObject:self];
    if (!SVPlaylistPageIsShutDown()) {
        try { _metadbObserver = new SVAlbumMetadbObserver(self); }
        catch (...) { console::info("[ShellVanced] failed to register album page callback"); }
    }
    [self updateEnabledState];
}

- (void)viewDidLayout {
    [super viewDidLayout];
    const BOOL hide = NSWidth(_table.enclosingScrollView.frame) < kRatingColumnMinWidth;
    if (_ratingColumnAdded && _ratingColumn.hidden != hide) {
        _ratingColumn.hidden = hide;
        [_table sizeToFit];
    }
}

#pragma mark Rating

/// Adds the Rating column (before Time) once a rating command exists for this album's tracks.
- (void)updateRatingColumn {
    if (_ratingColumnAdded || SVPlaylistPageIsShutDown()) return;
    const t_size n = std::min(_handles.get_count(), kRatingSampleSize);
    if (n == 0) return;
    metadb_handle_list sample;
    for (t_size i = 0; i < n; i++) sample.add_item(_handles[i]);
    BOOL available = NO;
    try { available = SVRatingAvailable(sample); } catch (...) {}
    if (!available) return;
    [_table addTableColumn:_ratingColumn];
    const NSInteger timeCol = [_table columnWithIdentifier:@"time"];
    if (timeCol >= 0) [_table moveColumn:_table.numberOfColumns - 1 toColumn:timeCol];
    _ratingColumnAdded = YES;
    _ratingColumn.hidden = NSWidth(_table.enclosingScrollView.frame) < kRatingColumnMinWidth;
    [_table sizeToFit];
}

- (void)ratingCell:(SVPlaylistRatingCell *)cell clickedStar:(NSInteger)star {
    if (SVPlaylistPageIsShutDown()) return;
    const NSInteger row = [_table rowForView:cell];
    if (row < 0 || (t_size)row >= _handles.get_count() || (size_t)row >= _ratings.size()) return;
    metadb_handle_list items;
    items.add_item(_handles[(t_size)row]);
    const NSInteger rating = star == _ratings[(size_t)row] ? 0 : star;
    BOOL ok = NO;
    try { ok = SVSetRating(items, rating); } catch (...) {}
    if (!ok) { NSBeep(); return; }
    _ratings[(size_t)row] = rating;   // optimistic; the re-reads below confirm it
    cell.rating = rating;
    __weak SVAlbumPageViewController *weakSelf = self;
    for (NSNumber *delay in @[@0.3, @1.0])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf sv_refreshAllRatings];
        });
}

- (void)viewDidAppear {
    [super viewDidAppear];
    [self sv_refreshAllRatings];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidBecomeKeyNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sv_refreshAllRatings)
                                                 name:NSWindowDidBecomeKeyNotification object:self.view.window];
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidBecomeKeyNotification object:nil];
}

// Re-reads the rating of this album's handles among `items` and reloads only the changed rows.
- (void)sv_metadbChanged:(metadb_handle_list_cref)items {
    std::unordered_set<const void *> changed;
    for (t_size i = 0; i < items.get_count(); i++) changed.insert(items[i].get_ptr());
    [self sv_refreshRatings:&changed];
}

// Ratings live in foobar's playback statistics, which do not always raise a metadb change
// (the bar sets them too): also re-read the whole album when the page shows, the window
// regains focus, and shortly after a rating is set here.
- (void)sv_refreshAllRatings { [self sv_refreshRatings:nullptr]; }

- (void)sv_refreshRatings:(const std::unordered_set<const void *> *)only {
    if (!_ratingColumnAdded || SVPlaylistPageIsShutDown() || _handles.get_count() == 0) return;
    if (_ratings.size() != _handles.get_count()) return;
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    try {
        auto script = titleformat_compiler::get()->compile_force("[%rating%]");
        pfc::string8 out;
        for (t_size i = 0; i < _handles.get_count(); i++) {
            if (only && !only->count(_handles[i].get_ptr())) continue;
            out.reset();
            _handles[i]->format_title(nullptr, out, script, nullptr);
            const NSInteger r = playlistpage::parseRating(out.c_str());
            if (r != _ratings[i]) { _ratings[i] = r; [rows addIndex:i]; }
        }
    } catch (...) {}
    if (rows.count == 0) return;
    const NSInteger col = [_table columnWithIdentifier:@"rating"];
    if (col < 0) return;
    [_table reloadDataForRowIndexes:rows columnIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)col]];
}

#pragma mark Loading

- (void)showAlbumKey:(NSString *)key info:(NSDictionary<NSString *, id> *)info {
    [self view];   // make sure the UI exists
    if (key.length == 0) return;
    NSString *title = [info[@"title"] isKindOfClass:[NSString class]] ? info[@"title"] : nil;
    NSString *artist = [info[@"artist"] isKindOfClass:[NSString class]] ? info[@"artist"] : nil;
    NSString *year = [info[@"year"] isKindOfClass:[NSString class]] ? info[@"year"] : nil;
    NSArray *paths = [info[@"paths"] isKindOfClass:[NSArray class]] ? info[@"paths"] : nil;
    if (!title) title = SVToNS(shellcore::albumKeyTitle(SVToStd(key)));
    if (!artist) artist = SVToNS(shellcore::albumKeyArtist(SVToStd(key)));
    // A year (even an empty one) from the card or a three-part key is exact; only old two-part keys mean "any date".
    const BOOL exactYear = year != nil || shellcore::albumKeyHasYear(SVToStd(key));
    if (!year) year = SVToNS(shellcore::albumKeyYear(SVToStd(key)));

    // Same album (same edition) already shown: nothing to reload, but a cover dropped by a
    // token bump (page left mid-load) is fetched again.
    if ([_key isEqualToString:key] && _handles.get_count() > 0) {
        [self sv_refreshAllRatings];
        [self addMissingStreamedSongs];
        if (!_cover.image) [self loadCoverForHandle:[self coverHandle] token:[self bumpToken]];
        return;
    }
    const NSUInteger token = [self bumpToken];
    _selectFirstWhenLoaded = NO;
    _selectPathWhenLoaded = nil;

    _key = [key copy];
    [self clearTracks];
    [self applyHeaderTitle:title artist:artist year:year ?: @"" handles:NULL];

    if (paths.count > 0) {
        metadb_handle_list handles;
        try {
            auto db = metadb::get();
            for (id p in paths) {
                if (![p isKindOfClass:[NSString class]] || [(NSString *)p length] == 0) continue;
                metadb_handle_ptr h = db->handle_create([(NSString *)p UTF8String], 0);
                if (h.is_valid()) handles.add_item(h);
            }
        } catch (...) { handles.remove_all(); }
        if (handles.get_count() > 0) {
            [self applyHandles:handles title:title artist:artist year:year ?: @""];
            return;
        }
    }
    [self scanLibraryForKey:key title:title artist:artist year:year exactYear:exactYear token:token];
}

// No usable paths (relaunch, back/forward after a library change): find the album in the library.
- (void)scanLibraryForKey:(NSString *)key title:(NSString *)title artist:(NSString *)artist year:(NSString *)year exactYear:(BOOL)exactYear token:(NSUInteger)token {
    metadb_handle_list all;
    try { library_manager::get()->get_all_items(all); } catch (...) {}
    if (all.get_count() == 0) {
        if (![self showRemoteAlbumForKey:key]) [self reportUnresolved:key token:token];
        return;
    }

    const std::string wantTitle = SVToStd(title), wantArtist = SVToStd(artist), wantYear = SVToStd(year);
    auto tokenBox = _tokenBox;
    __weak SVAlbumPageViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        metadb_handle_list found;
        std::string foundYear = wantYear;
        try {
            auto script = titleformat_compiler::get()->compile_force(
                "%album artist%$char(1)%album%$char(1)%discnumber%$char(1)%tracknumber%$char(1)%date%");
            struct Hit { t_size idx; std::string albumArtist, date; };
            std::vector<Hit> hits;
            std::set<std::string> albumArtists;
            pfc::string8 out;
            for (t_size i = 0; i < all.get_count(); i++) {
                if ((i & 511) == 0 && tokenBox->load() != token) return;   // navigated away
                out.reset();
                all[i]->format_title(nullptr, out, script, nullptr);
                std::string parts[5];
                size_t field = 0;
                for (const char *p = out.c_str(); *p; p++) {
                    if (*p == '\x01') { if (++field > 4) break; }
                    else parts[field].push_back(*p);
                }
                if (parts[1] != wantTitle) continue;
                if ((exactYear || !wantYear.empty()) && parts[4] != wantYear) continue;   // the card's %date% text
                hits.push_back({i, parts[0], parts[4]});
                albumArtists.insert(parts[0]);
            }
            // AlbumViewVanced's rule: one distinct album artist -> that artist; several -> "Various Artists".
            const bool ok = albumArtists.size() > 1 ? wantArtist == "Various Artists"
                                                    : (albumArtists.size() == 1 && *albumArtists.begin() == wantArtist);
            if (ok) {
                for (const Hit &h : hits) found.add_item(all[h.idx]);   // disc/track order is applied in applyHandles
                if (foundYear.empty()) foundYear = hits[0].date;
            }
        } catch (...) { found.remove_all(); }

        dispatch_async(dispatch_get_main_queue(), ^{
            SVAlbumPageViewController *s = weakSelf;
            if (!s || token != s->_token) return;
            if (found.get_count() == 0) {
                if (![s showRemoteAlbumForKey:key]) [s reportUnresolved:key token:token];
                return;
            }
            [s applyHandles:found title:title artist:artist year:SVToNS(foundYear)];
        });
    });
}

// The library has no such album: it may be one only the Bandcamp service lists (artist, title, year).
// Main thread, from the token-checked paths of the scan.
- (BOOL)showRemoteAlbumForKey:(NSString *)key {
    NSDictionary *album = SVRemoteAlbumForKey(key);
    if (!album) return NO;
    NSDictionary<NSString *, id> *info = SVRemoteAlbumInfo(album);
    metadb_handle_list handles;
    try {
        auto db = metadb::get();
        for (NSDictionary *track in album[@"tracks"]) {   // every song the service lists, local or streamed
            NSString *p = [track isKindOfClass:[NSDictionary class]] && [track[@"path"] isKindOfClass:[NSString class]] ? track[@"path"] : @"";
            if (p.length == 0) continue;
            metadb_handle_ptr h = db->handle_create(p.UTF8String, 0);
            if (h.is_valid()) handles.add_item(h);
        }
    } catch (...) { handles.remove_all(); }
    if (handles.get_count() == 0) return NO;
    [self applyHandles:handles title:info[@"title"] artist:info[@"artist"] year:info[@"year"]];
    return YES;
}

- (void)reportUnresolved:(NSString *)key token:(NSUInteger)token {
    if (token != _token) return;
    _selectFirstWhenLoaded = NO;
    _selectPathWhenLoaded = nil;
    // Next turn: the caller may be in the middle of navigating.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (token == self->_token && self.onUnresolved) self.onUnresolved(key);
    });
}

- (void)clearTracks {
    _cover.image = nil;
    _handles.remove_all();
    [_titles removeAllObjects];
    [_artists removeAllObjects];
    [_lengths removeAllObjects];
    _ratings.clear();
    _artistColumn.hidden = YES;
    [_table reloadData];
    [self updateEnabledState];
}

- (void)applyHandles:(metadb_handle_list_cref)handles title:(NSString *)title artist:(NSString *)artist year:(NSString *)year {
    [self applyHandles:handles title:title artist:artist year:year keepView:NO];
}

// The remote album (Bandcamp) this page's songs belong to: through the local paths of its songs, else through the key
// (an album none of whose songs are local). nil without the service or a match. The wishlist counts only for a page
// without local songs (its songs are the album's own then), so a wishlist album never adds songs to a local album;
// `forLink` also lets the wishlist answer through local paths, for the link to buy it.
- (NSDictionary *)remoteAlbumForHandles:(metadb_handle_list_cref)handles forLink:(BOOL)forLink {
    if ((!SVRemoteAlbumsAvailable() && !SVWishlistAvailable()) || handles.get_count() == 0) return nil;
    NSMutableSet<NSString *> *paths = [NSMutableSet setWithCapacity:handles.get_count()];
    size_t localSongs = 0;
    for (t_size i = 0; i < handles.get_count(); i++) {
        [paths addObject:SVToNS(handles[i]->get_path())];
        if (!shellcore::isRemotePath(handles[i]->get_path())) localSongs++;
    }
    NSArray<NSArray<NSDictionary *> *> *lists = (forLink || localSongs == 0) ? @[SVRemoteAlbumList(), SVWishlistList()]
                                                                             : @[SVRemoteAlbumList()];
    for (NSArray<NSDictionary *> *list in lists) {   // purchases first
        for (NSDictionary *album in list) {
            if (![album isKindOfClass:[NSDictionary class]] || ![album[@"tracks"] isKindOfClass:[NSArray class]]) continue;
            for (NSDictionary *track in album[@"tracks"]) {
                if ([track isKindOfClass:[NSDictionary class]] && [track[@"path"] isKindOfClass:[NSString class]] &&
                    [paths containsObject:track[@"path"]]) return album;
            }
        }
    }
    // The key only when no song of the page is local (see shellcore::pickRemoteAlbum).
    NSDictionary *byKey = _key.length ? SVRemoteAlbumForKey(_key) : nil;
    return shellcore::pickRemoteAlbum(-1, byKey ? 0 : -1, localSongs) >= 0 ? byKey : nil;
}

// `handles` plus the streamed songs of the matching remote album that are not among them (service order).
// Without a match the list is returned unchanged.
- (metadb_handle_list)handlesByAddingStreamed:(metadb_handle_list_cref)handles {
    NSDictionary *album = [self remoteAlbumForHandles:handles forLink:NO];
    if (!album) return handles;
    NSMutableSet<NSString *> *have = [NSMutableSet setWithCapacity:handles.get_count()];
    for (t_size i = 0; i < handles.get_count(); i++) [have addObject:SVToNS(handles[i]->get_path())];
    metadb_handle_list out = handles;
    try {
        auto db = metadb::get();
        for (NSDictionary *track in album[@"tracks"]) {
            if (![track isKindOfClass:[NSDictionary class]] || ![track[@"path"] isKindOfClass:[NSString class]]) continue;
            NSString *path = track[@"path"];
            if ([track[@"local"] respondsToSelector:@selector(boolValue)] && [track[@"local"] boolValue]) continue;
            if (!shellcore::isRemotePath(path.UTF8String) || [have containsObject:path]) continue;
            metadb_handle_ptr h = db->handle_create(path.UTF8String, 0);
            if (h.is_empty()) continue;
            out.add_item(h);
            [have addObject:path];
        }
    } catch (...) { return handles; }
    return out;
}

// The service's albums arrived or changed while the page is open: add the streamed songs now known.
- (void)remoteAlbumsChanged:(NSNotification *)note {
    [self addMissingStreamedSongs];
    [self updateBandcampLink];
    [self updateArtistLink];   // the wishlist may now know the artist
}

// The Bandcamp page of this album, when the service lists it (also for albums whose songs are all local).
- (void)updateBandcampLink {
    NSString *url = nil;
    NSString *seller = nil;
    if (_handles.get_count() > 0) {
        NSDictionary *album = [self remoteAlbumForHandles:_handles forLink:YES];
        id u = [album isKindOfClass:[NSDictionary class]] ? album[@"url"] : nil;   // absent with an older Bandcamp component
        if ([u isKindOfClass:[NSString class]]) url = u;
        id sl = [album isKindOfClass:[NSDictionary class]] ? album[@"seller"] : nil;
        if ([sl isKindOfClass:[NSString class]]) seller = sl;
    }
    _linkGroup.bandcampURL = url;
    [self updateLabelLinkForSeller:seller];
}

// The label next to the artist: the seller of the Bandcamp album, unless it is the artist. It is a link
// when the label has a page (music in the library, or albums on the wishlist), else plain text.
- (void)updateLabelLinkForSeller:(NSString *)seller {
    const std::string label = wishlistcore::labelToShow(SVToStd(_albumArtist ?: @""), SVToStd(seller ?: @""));
    NSString *name = label.empty() ? nil : SVToNS(label);
    _linkLabel = nil;
    if (name) _linkLabel = [[SVArtistLibrary shared] listedNameForArtist:name] ?: SVWishlistNameForArtist(name);
    _labelLink.hidden = name == nil;
    _labelSep.hidden = name == nil || _albumArtist.length == 0;
    [_labelLink setLinkTitle:name ?: @""];
    _labelMinWidth.constant = MIN(_labelLink.intrinsicContentSize.width, kNameMinWidth);
    _labelLink.linkEnabled = _linkLabel != nil;
    [_labelLink.window invalidateCursorRectsForView:_labelLink];
    _labelLink.toolTip = _linkLabel ? [NSString stringWithFormat:@"Go to %@", _linkLabel] : (name ? @"Label" : nil);
}

- (void)addMissingStreamedSongs {
    if (_handles.get_count() == 0 || !_key) return;
    metadb_handle_list full = [self handlesByAddingStreamed:_handles];
    if (full.get_count() == _handles.get_count()) return;   // nothing new: leave the list alone
    [self applyHandles:full title:_albumTitle artist:_albumArtist year:_year ?: @"" keepView:YES];
}

- (void)applyHandles:(metadb_handle_list_cref)handles title:(NSString *)title artist:(NSString *)artist year:(NSString *)year keepView:(BOOL)keepView {
    // Selection (by path) and scroll position survive an update of the open page.
    NSMutableSet<NSString *> *selectedPaths = [NSMutableSet set];
    NSPoint scrollOrigin = NSZeroPoint;
    NSString *firstPath = [self coverHandle].is_valid() ? SVToNS([self coverHandle]->get_path()) : nil;
    if (keepView) {
        [_table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
            if (row < self->_handles.get_count()) [selectedPaths addObject:SVToNS(self->_handles[row]->get_path())];
        }];
        scrollOrigin = _table.enclosingScrollView.contentView.bounds.origin;
    }
    _handles = [self sortedByDiscAndTrack:[self handlesByAddingStreamed:handles]];
    [_titles removeAllObjects];
    [_artists removeAllObjects];
    [_lengths removeAllObjects];
    _ratings.clear();

    // Streamed songs have no tags to read: the service's dictionaries give title, artist and length.
    NSMutableArray<NSString *> *allPaths = [NSMutableArray arrayWithCapacity:_handles.get_count()];
    for (t_size i = 0; i < _handles.get_count(); i++) [allPaths addObject:SVToNS(_handles[i]->get_path())];
    NSDictionary<NSString *, NSDictionary *> *remoteTracks = SVRemoteTracksForPaths(allPaths);

    double total = 0;
    BOOL anyDiffers = NO;
    NSString *albumArtistFold = [self fold:artist];
    const BOOL va = artist.length == 0 || artistnames::isVariousArtists(SVToStd(artist));
    try {
        auto script = titleformat_compiler::get()->compile_force("%title%$char(1)%artist%$char(1)[%rating%]");
        pfc::string8 out;
        for (t_size i = 0; i < _handles.get_count(); i++) {
            out.reset();
            _handles[i]->format_title(nullptr, out, script, nullptr);
            std::string t, a, r;
            int field = 0;
            for (const char *p = out.c_str(); *p; p++) {
                if (*p == '\x01') field++;
                else (field == 0 ? t : (field == 1 ? a : r)).push_back(*p);
            }
            _ratings.push_back(playlistpage::parseRating(r));
            NSDictionary *remote = remoteTracks[allPaths[i]];
            double remoteLength = 0;
            if (remote) {
                if ([remote[@"title"] isKindOfClass:[NSString class]]) t = [(NSString *)remote[@"title"] UTF8String] ?: "";
                if ([remote[@"artist"] isKindOfClass:[NSString class]]) a = [(NSString *)remote[@"artist"] UTF8String] ?: "";
                if ([remote[@"duration"] isKindOfClass:[NSNumber class]]) remoteLength = [remote[@"duration"] doubleValue];
            }
            if (t.empty()) {   // untagged: fall back to the file name
                pfc::string8 fn = pfc::string_filename_ext(_handles[i]->get_path());
                t = fn.c_str();
            }
            NSString *trackArtist = SVToNS(a);
            if (![[self fold:trackArtist] isEqualToString:albumArtistFold]) anyDiffers = YES;
            [_titles addObject:SVToNS(t)];
            [_artists addObject:trackArtist];
            double len = remote ? remoteLength : _handles[i]->get_length();
            if (len > 0) total += len;
            [_lengths addObject:SVToNS(shellcore::formatTrackLength(len))];
        }
    } catch (...) {}
    _ratings.resize(_handles.get_count(), 0);
    _artistColumn.hidden = !(anyDiffers || va);
    [self updateRatingColumn];
    [self applyHeaderTitle:title artist:artist year:year handles:&total];
    [_table reloadData];
    if (keepView) {
        NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
        for (t_size i = 0; i < _handles.get_count(); i++)
            if ([selectedPaths containsObject:SVToNS(_handles[i]->get_path())]) [rows addIndex:i];
        if (rows.count) [_table selectRowIndexes:rows byExtendingSelection:NO];
        [_table.enclosingScrollView.contentView scrollToPoint:scrollOrigin];
        [_table.enclosingScrollView reflectScrolledClipView:_table.enclosingScrollView.contentView];
    } else {
        [_table scrollRowToVisible:0];
    }
    [self updateEnabledState];
    if (_selectFirstWhenLoaded && _handles.get_count() > 0) {
        _selectFirstWhenLoaded = NO;
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    }
    if (_selectPathWhenLoaded && _handles.get_count() > 0)
        [self selectTrackWithPath:_selectPathWhenLoaded subsong:_selectSubsongWhenLoaded];
    NSString *newFirst = [self coverHandle].is_valid() ? SVToNS([self coverHandle]->get_path()) : nil;
    if (!keepView || _cover.image == nil || ![newFirst isEqualToString:firstPath])
        [self loadCoverForHandle:[self coverHandle] token:_token];
    SVRemotePreload(allPaths);   // streamed songs among them get fetched ahead of the first Play
}

// Display order: see shellcore::albumPageOrder (one disc: by track; several: local by disc and track, then streamed).
- (metadb_handle_list)sortedByDiscAndTrack:(metadb_handle_list_cref)handles {
    const t_size n = handles.get_count();
    std::vector<shellcore::AlbumPageRow> keys(n, {0, 0, false});
    NSMutableArray<NSString *> *remotePaths = [NSMutableArray array];
    for (t_size i = 0; i < n; i++)
        if (shellcore::isRemotePath(handles[i]->get_path())) [remotePaths addObject:SVToNS(handles[i]->get_path())];
    NSDictionary<NSString *, NSDictionary *> *remote = SVRemoteTracksForPaths(remotePaths);
    try {
        auto script = titleformat_compiler::get()->compile_force("%discnumber%$char(1)%tracknumber%");
        pfc::string8 out;
        for (t_size i = 0; i < n; i++) {
            if (shellcore::isRemotePath(handles[i]->get_path())) {   // no tags to read: the service's track number
                NSDictionary *t = remote[SVToNS(handles[i]->get_path())];
                keys[i] = {0, [t[@"number"] respondsToSelector:@selector(intValue)] ? [t[@"number"] intValue] : 0, true};
                continue;
            }
            out.reset();
            handles[i]->format_title(nullptr, out, script, nullptr);
            const char *sep = strchr(out.c_str(), '\x01');
            keys[i] = {atoi(out.c_str()), sep ? atoi(sep + 1) : 0, false};
        }
    } catch (...) { return handles; }
    metadb_handle_list sorted;
    for (size_t i : shellcore::albumPageOrder(keys)) sorted.add_item(handles[i]);
    return sorted;
}

- (NSString *)fold:(NSString *)s {
    return [(s ?: @"") stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
}

- (void)applyHeaderTitle:(NSString *)title artist:(NSString *)artist year:(NSString *)year handles:(double *)totalSeconds {
    _albumTitle = [title copy];
    _albumArtist = [artist copy];
    _year = [year copy];
    _titleLabel.stringValue = title ?: @"";

    NSMutableArray<NSString *> *rest = [NSMutableArray array];
    NSString *y = SVToNS(shellcore::albumYear(SVToStd(year)));
    if (y.length) [rest addObject:y];
    if (totalSeconds) [rest addObject:SVToNS(shellcore::albumStats(_handles.get_count(), *totalSeconds))];
    NSString *tail = [rest componentsJoinedByString:@" • "];

    _artistLink.hidden = artist.length == 0;
    [_artistLink setLinkTitle:artist ?: @""];
    _artistMinWidth.constant = MIN(_artistLink.intrinsicContentSize.width, kNameMinWidth * 1.5);
    _metaLabel.stringValue = artist.length && tail.length ? [@" • " stringByAppendingString:tail] : tail;
    [self updateArtistLink];
}

// The artist name becomes a link only when the primary artist is in the index or on the wishlist.
- (void)updateArtistLink {
    _linkArtist = nil;
    if (_albumArtist.length) {
        auto parts = artistnames::splitArtists(SVToStd(_albumArtist));
        if (!parts.empty() && !artistnames::isVariousArtists(SVToStd(_albumArtist))) {
            const std::string wantKey = artistnames::artistKey(parts[0]);
            if (!wantKey.empty()) {
                for (NSString *name in [SVArtistLibrary shared].artistNames) {
                    if (artistnames::artistKey(SVToStd(name)) == wantKey) { _linkArtist = name; break; }
                }
                // Not in the library: an artist the wishlist names has a page of its own.
                if (!_linkArtist) _linkArtist = SVWishlistNameForArtist(SVToNS(parts[0]));
            }
        }
    }
    _artistLink.linkEnabled = _linkArtist != nil;
    [_artistLink.window invalidateCursorRectsForView:_artistLink];
    _artistLink.toolTip = _linkArtist ? [NSString stringWithFormat:@"Go to %@", _linkArtist] : nil;
}

- (void)artistLibraryChanged:(NSNotification *)note {
    [self updateArtistLink];
    [self updateBandcampLink];   // the label's page may exist now
}

- (void)updateEnabledState {
    const BOOL has = _handles.get_count() > 0;
    _playButton.enabled = has;
    _shuffleButton.enabled = has;
    [self updateBandcampLink];
}

// The cover comes from the first local song (a streamed one needs the network), else from the first song.
- (metadb_handle_ptr)coverHandle {
    for (t_size i = 0; i < _handles.get_count(); i++)
        if (!shellcore::isRemotePath(_handles[i]->get_path())) return _handles[i];
    return _handles.get_count() ? _handles[0] : metadb_handle_ptr();
}

- (void)loadCoverForHandle:(metadb_handle_ptr)handle token:(NSUInteger)token {
    _cover.image = nil;
    if (handle.is_empty()) return;
    __weak SVAlbumPageViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSImage *image = nil;
        try {
            abort_callback_dummy abort;
            auto manager = album_art_manager_v2::get();
            metadb_handle_list items;
            items.add_item(handle);
            pfc::list_t<GUID> ids;
            ids.add_item(album_art_ids::cover_front);
            auto extractor = manager->open(items, ids, abort);
            album_art_data_ptr art;
            if (extractor->query(album_art_ids::cover_front, art, abort) && art.is_valid() && art->size() > 0) {
                NSData *data = [NSData dataWithBytes:art->data() length:art->size()];
                image = SVDecodeThumbnail(data, kCoverSize * 2);   // 2x for retina
            }
        } catch (...) {}
        dispatch_async(dispatch_get_main_queue(), ^{
            SVAlbumPageViewController *s = weakSelf;
            if (s && token == s->_token) s->_cover.image = image;
        });
    });
}

#pragma mark Playback

- (const char *)sourceLabel {
    static thread_local std::string label;
    label = SVToStd(_albumTitle);
    return label.c_str();   // bare album title; the popover adds "Next from: "
}

- (metadb_handle_list)handlesAtRows:(NSIndexSet *)rows {
    metadb_handle_list out;
    for (NSUInteger idx = rows.firstIndex; idx != NSNotFound; idx = [rows indexGreaterThanIndex:idx]) {
        if (idx < _handles.get_count()) out.add_item(_handles[idx]);
    }
    return out;
}

- (void)playFromRow:(NSInteger)row {
    if (_handles.get_count() == 0) return;
    if (row < 0 || row >= (NSInteger)_handles.get_count()) row = 0;
    try {
        upnext::fb::playNow(_handles, (t_size)row, [self sourceLabel]);   // only Now Playing changes
    } catch (...) {
        console::info("[ShellVanced] play album failed");
    }
}

- (void)playClicked:(id)sender { [self playFromRow:0]; }

- (void)shuffleClicked:(id)sender {
    const t_size n = _handles.get_count();
    if (n == 0) return;
    std::vector<t_size> order(n);
    for (t_size i = 0; i < n; i++) order[i] = i;
    for (t_size i = n; i > 1; i--) std::swap(order[i - 1], order[arc4random_uniform((uint32_t)i)]);
    metadb_handle_list shuffled;
    for (t_size idx : order) shuffled.add_item(_handles[idx]);
    try {
        upnext::fb::playNow(shuffled, 0, [self sourceLabel]);
    } catch (...) {
        console::info("[ShellVanced] shuffle album failed");
    }
}

- (void)artistClicked:(id)sender {
    if (_linkArtist && self.onOpenArtist) self.onOpenArtist(_linkArtist);
}

- (void)labelClicked:(id)sender {
    if (_linkLabel && self.onOpenArtist) self.onOpenArtist(_linkLabel);   // a label page is an artist page
}

- (void)rowDoubleClicked:(id)sender {
    NSInteger row = _table.clickedRow;
    if (row >= 0) [self playFromRow:row];
}

// Rows an action applies to: the selection, or the clicked row when it isn't part of it.
- (NSIndexSet *)targetRows {
    NSInteger clicked = _table.clickedRow;
    if (clicked >= 0 && ![_table.selectedRowIndexes containsIndex:(NSUInteger)clicked])
        return [NSIndexSet indexSetWithIndex:(NSUInteger)clicked];
    return _table.selectedRowIndexes;
}

- (BOOL)handleTableKey:(NSEvent *)event {
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                      NSEventModifierFlagControl | NSEventModifierFlagShift);
    if (mods != 0 || event.charactersIgnoringModifiers.length != 1) return NO;
    unichar c = [event.charactersIgnoringModifiers characterAtIndex:0];
    if (c == '\r' || c == 3) {
        NSInteger row = _table.selectedRow;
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
    return NO;
}

- (void)queue:(metadb_handle_list_cref)items next:(BOOL)next {
    try {
        if (next) upnext::fb::playNext(items);
        else upnext::fb::addToQueue(items);
    } catch (...) {
        console::info("[ShellVanced] queue album tracks failed");
    }
}

#pragma mark Context menu

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    NSIndexSet *rows = [self targetRows];
    if (rows.count == 0) return;
    // Right-click on an unselected row selects it, like Finder.
    NSInteger clicked = _table.clickedRow;
    if (clicked >= 0 && ![_table.selectedRowIndexes containsIndex:(NSUInteger)clicked])
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)clicked] byExtendingSelection:NO];

    NSMenuItem *play = [menu addItemWithTitle:@"Play" action:@selector(menuPlay:) keyEquivalent:@""];
    NSMenuItem *next = [menu addItemWithTitle:@"Play Next" action:@selector(menuPlayNext:) keyEquivalent:@""];
    NSMenuItem *add = [menu addItemWithTitle:@"Add to Queue" action:@selector(menuAddToQueue:) keyEquivalent:@""];
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *finder = [menu addItemWithTitle:@"Show in Finder" action:@selector(menuShowInFinder:) keyEquivalent:@""];
    for (NSMenuItem *item in @[play, next, add, finder]) {
        item.target = self;
        item.representedObject = rows;
    }
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(menuShowInFinder:) && [menuItem.representedObject isKindOfClass:[NSIndexSet class]])
        return _handles.get_count() > 0 && !SVAllHandlesRemote([self handlesAtRows:menuItem.representedObject]);   // streamed: no file
    return _handles.get_count() > 0;
}

- (void)menuPlay:(NSMenuItem *)sender {
    NSIndexSet *rows = sender.representedObject;
    if (rows.count == 0) return;
    if (rows.count == 1) { [self playFromRow:(NSInteger)rows.firstIndex]; return; }
    metadb_handle_list items = [self handlesAtRows:rows];   // several rows: play just those
    if (items.get_count() == 0) return;
    try {
        upnext::fb::playNow(items, 0, [self sourceLabel]);
    } catch (...) {
        console::info("[ShellVanced] play tracks failed");
    }
}

- (void)menuPlayNext:(NSMenuItem *)sender {
    metadb_handle_list items = [self handlesAtRows:sender.representedObject];
    if (items.get_count()) [self queue:items next:YES];
}

- (void)menuAddToQueue:(NSMenuItem *)sender {
    metadb_handle_list items = [self handlesAtRows:sender.representedObject];
    if (items.get_count()) [self queue:items next:NO];
}

- (void)menuShowInFinder:(NSMenuItem *)sender {
    SVShowInFinder([self handlesAtRows:sender.representedObject]);
}

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)_handles.get_count();
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSString *ident = column.identifier;
    if ([ident isEqualToString:@"rating"]) {
        SVPlaylistRatingCell *rc = [tableView makeViewWithIdentifier:ident owner:self];
        if (!rc) {
            rc = [[SVPlaylistRatingCell alloc] initWithFrame:NSZeroRect];
            rc.identifier = ident;
            __weak SVAlbumPageViewController *weakSelf = self;
            rc.onClick = ^(SVPlaylistRatingCell *c, NSInteger star) { [weakSelf ratingCell:c clickedStar:star]; };
        }
        rc.rating = (row >= 0 && (size_t)row < _ratings.size()) ? _ratings[(size_t)row] : 0;
        return rc;
    }
    NSTableCellView *cell = [tableView makeViewWithIdentifier:ident owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = ident;
        NSTextField *label = [NSTextField labelWithString:@""];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        const BOOL numeric = [ident isEqualToString:@"num"] || [ident isEqualToString:@"time"];
        if (numeric) {
            label.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
            label.alignment = NSTextAlignmentRight;
            label.textColor = [NSColor secondaryLabelColor];
        } else if ([ident isEqualToString:@"artist"]) {
            label.font = [NSFont systemFontOfSize:13];
            label.textColor = [NSColor secondaryLabelColor];
        } else {
            label.font = [NSFont systemFontOfSize:13];
        }
        [cell addSubview:label];
        cell.textField = label;
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
            [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4],
            [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    NSUInteger i = (NSUInteger)row;
    NSString *text = @"";
    if (i < _titles.count) {
        if ([ident isEqualToString:@"num"]) text = [NSString stringWithFormat:@"%lu", (unsigned long)(i + 1)];
        else if ([ident isEqualToString:@"title"]) text = _titles[i];
        else if ([ident isEqualToString:@"artist"]) text = _artists[i];
        else if ([ident isEqualToString:@"time"]) text = _lengths[i];
    }
    cell.textField.stringValue = text;
    return cell;
}

@end
