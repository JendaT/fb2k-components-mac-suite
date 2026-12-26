//
//  AlbumArtView.mm
//  foo_jl_album_art_mac
//
//  Draws what album_art/ArtViewModel.h says, and tells it what the pointer does
//

#import "AlbumArtView.h"
#import "AlbumArtResultsBar.h"
#include "Bridge.h"
#include "Services.h"
#include "album_art/ArtViewModel.h"
#include "album_art/HeroLook.h"

using namespace jl::album_art;

namespace {

NSParagraphStyle *CenteredParagraphStyle() {
    static NSParagraphStyle *const style = [] {
        NSMutableParagraphStyle *centered = [[NSMutableParagraphStyle alloc] init];
        centered.alignment = NSTextAlignmentCenter;
        return [centered copy];
    }();
    return style;
}

// A role's own alpha gives way to the opacity, unless that is 1.
NSColor *RoleColor(jl::Role role, double opacity) {
    NSColor *color = jl::colour(jl::Paint{role}, nil);
    return opacity == 1 ? color : [color colorWithAlphaComponent:opacity];
}

void DrawPicture(NSImage *image, const jl::Rect &rect, NSDictionary *hints) {
    if (rect.empty()) return;
    [image drawInRect:jl::cg(rect)
             fromRect:NSZeroRect
            operation:NSCompositingOperationSourceOver
             fraction:1.0
       respectFlipped:YES
                hints:hints];
}

void DrawArrow(const ArtViewModel::Arrow &arrow) {
    NSColor *shade = [NSColor.blackColor colorWithAlphaComponent:arrow.shade], *none = [shade colorWithAlphaComponent:0];
    NSGradient *gradient = arrow.direction < 0 ? [[NSGradient alloc] initWithStartingColor:shade endingColor:none]
                                               : [[NSGradient alloc] initWithStartingColor:none endingColor:shade];
    [gradient drawInRect:jl::cg(arrow.zone) angle:0];

    NSBezierPath *chevron = [NSBezierPath bezierPath];
    chevron.lineWidth = ArtViewModel::kChevronWidth;
    chevron.lineCapStyle = NSLineCapStyleRound;
    chevron.lineJoinStyle = NSLineJoinStyleRound;
    [chevron moveToPoint:jl::cg(arrow.chevron[0])];
    [chevron lineToPoint:jl::cg(arrow.chevron[1])];
    [chevron lineToPoint:jl::cg(arrow.chevron[2])];
    [[NSColor.whiteColor colorWithAlphaComponent:arrow.chevronOpacity] setStroke];
    [chevron stroke];
}

// Measured here: core has no name for the light weight.
void DrawPlaceholder(NSString *text, const jl::Rect &place) {
    NSDictionary *attributes = @{
        NSFontAttributeName : [NSFont systemFontOfSize:ArtViewModel::kPlaceholderSize weight:NSFontWeightLight],
        NSForegroundColorAttributeName : RoleColor(jl::Role::Text, ArtViewModel::kPlaceholderOpacity),
        NSParagraphStyleAttributeName : CenteredParagraphStyle()
    };
    const NSSize size = [text sizeWithAttributes:attributes];
    [text drawInRect:NSMakeRect((place.w - size.width) / 2, (place.h - size.height) / 2, size.width, size.height)
        withAttributes:attributes];
}

struct ArtViewClient final : ArtViewModel::Client {
    __weak AlbumArtView *view = nil;

    jl::Size size() const override {
        AlbumArtView *v = view;
        return v ? jl::size(v.bounds.size) : jl::Size{};
    }
    void redrawAll() override { [view setNeedsDisplay:YES]; }
    void redraw(const jl::Rect &part) override { [view setNeedsDisplayInRect:jl::cg(part)]; }
    void footerChanged() override;
    void footerStateChanged() override {
        AlbumArtView *v = view;
        if ([v.delegate respondsToSelector:@selector(albumArtViewFooterStateDidChange:)]) [v.delegate albumArtViewFooterStateDidChange:v];
    }
    void step(int by) override {
        AlbumArtView *v = view;
        if (by < 0) {
            if ([v.delegate respondsToSelector:@selector(albumArtViewNavigatePrevious:)]) [v.delegate albumArtViewNavigatePrevious:v];
        } else {
            if ([v.delegate respondsToSelector:@selector(albumArtViewNavigateNext:)]) [v.delegate albumArtViewNavigateNext:v];
        }
    }
    void closeFooter() override {
        AlbumArtView *v = view;
        if ([v.delegate respondsToSelector:@selector(albumArtViewDidRequestCancelSearch:)]) [v.delegate albumArtViewDidRequestCancelSearch:v];
    }
};

}  // namespace

// An arrow for VoiceOver, there also when the pointer isn't
@interface AlbumArtSpokenArrow : NSAccessibilityElement
@property (nonatomic) int direction;
@property (nonatomic, copy) void (^press)(int direction);
@end
@implementation AlbumArtSpokenArrow
- (BOOL)accessibilityPerformPress {
    self.press(self.direction);
    return YES;
}
@end

@interface AlbumArtView () {
    ArtViewClient _client;
    std::unique_ptr<ArtViewModel> _model;
    NSTrackingArea *_trackingArea;
    AlbumArtResultsBar *_bar;
    NSAccessibilityElement *_spokenPicture;
    NSArray<AlbumArtSpokenArrow *> *_spokenArrows;
}
- (void)layoutParts;
@end

void ArtViewClient::footerChanged() { [view layoutParts]; }

@implementation AlbumArtView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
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
    self.wantsLayer = YES;
    self.clipsToBounds = YES;                                      // the bar can be higher than the panel
    self.layer.backgroundColor = [[NSColor clearColor] CGColor];
    _client.view = self;
    _model = std::make_unique<ArtViewModel>(jl::makeExecutor(), jl::makeTextMeasurer(), _client);

    __weak AlbumArtView *weakSelf = self;
    _bar = [[AlbumArtResultsBar alloc] initWithFrame:NSZeroRect];
    _bar.hidden = YES;
    _bar.onClose = ^{
        if (AlbumArtView *view = weakSelf) view->_client.closeFooter();
    };
    _bar.onPick = ^(NSInteger thumbnail) {
        AlbumArtView *view = weakSelf;
        if ([view.delegate respondsToSelector:@selector(albumArtView:didSelectThumbnailAtIndex:)]) [view.delegate albumArtView:view didSelectThumbnailAtIndex:thumbnail];
    };
    [self addSubview:_bar];

    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = jl::ns(kHeroViewName);
    _spokenPicture = [[NSAccessibilityElement alloc] init];
    _spokenPicture.accessibilityRole = NSAccessibilityImageRole;
    _spokenPicture.accessibilityParent = self;
    NSMutableArray *arrows = [NSMutableArray array];
    for (const int direction : {-1, 1}) {
        AlbumArtSpokenArrow *arrow = [[AlbumArtSpokenArrow alloc] init];
        arrow.direction = direction;
        arrow.accessibilityRole = NSAccessibilityButtonRole;
        arrow.accessibilityLabel = jl::ns(direction < 0 ? kHeroPreviousName : kHeroNextName);
        arrow.accessibilityParent = self;
        arrow.press = ^(int by) {
            if (AlbumArtView *view = weakSelf) view->_client.step(by);
        };
        [arrows addObject:arrow];
    }
    _spokenArrows = arrows;

    // Ensure the view doesn't resist being resized by the layout system
    [self setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [self setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
}

- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [super viewWillMoveToWindow:newWindow];
    if (newWindow == nil) _model->footer().stopDots();
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self visibilityChanged];
}

- (void)viewDidHide {
    [super viewDidHide];
    [self visibilityChanged];
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    [self visibilityChanged];
}

- (void)visibilityChanged {
    if ([self.delegate respondsToSelector:@selector(albumArtViewVisibilityDidChange:)]) [self.delegate albumArtViewVisibilityDidChange:self];
}

- (BOOL)showable {
    return self.window != nil && !self.hiddenOrHasHiddenAncestor;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_trackingArea) [self removeTrackingArea:_trackingArea];
    _trackingArea = [[NSTrackingArea alloc]
        initWithRect:self.bounds
             options:(NSTrackingMouseEnteredAndExited |
                      NSTrackingMouseMoved |
                      NSTrackingActiveInKeyWindow)
               owner:self
            userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (BOOL)isFlipped {
    return YES;  // Use top-left origin like UIKit
}

- (NSSize)intrinsicContentSize {
    // Return no intrinsic size - this view should fill its container,
    // not influence the container's size based on image dimensions
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    if (!_model->isHero()) [self drawArt:dirtyRect];  // else the Hero view does
}

- (void)drawArt:(NSRect)dirtyRect {
    if (!_inShellSlot) {
        [NSColor.controlBackgroundColor setFill];
        NSRectFill(NSIntersectionRect(dirtyRect, self.bounds));
    }

    const jl::Rect place = _model->artPlace();
    if (!jl::intersects(jl::rect(dirtyRect), place)) return;
    if (_image) {
        DrawPicture(_image, _model->pictureRect(jl::size(_image.size)), @{NSImageHintInterpolation : @(NSImageInterpolationHigh)});
    } else {
        DrawPlaceholder(jl::ns(_model->placeholder()), place);
    }
    for (const auto &arrow : _model->arrows()) DrawArrow(arrow);
}

#pragma mark - Mouse Events

- (jl::Point)placeOf:(NSEvent *)event {
    return jl::point([self convertPoint:event.locationInWindow fromView:nil]);
}

- (void)mouseEntered:(NSEvent *)event {
    _model->pointerEntered();
}

- (void)mouseExited:(NSEvent *)event {
    _model->pointerLeft();
}

- (void)mouseMoved:(NSEvent *)event {
    _model->pointerMoved([self placeOf:event]);
}

- (void)mouseDown:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagControl) {
        NSMenu *menu = [self menuForEvent:event];
        if (menu) [NSMenu popUpContextMenu:menu withEvent:event forView:self];
        return;
    }
    _model->press([self placeOf:event]);
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return [self contextMenu];
}

- (NSMenu *)contextMenu {
    return [self.delegate respondsToSelector:@selector(albumArtViewMenu:)] ? [self.delegate albumArtViewMenu:self] : nil;
}

// From the footer's buttons and the Hero view, which pass on what they don't know
- (void)keyDown:(NSEvent *)event {
    const auto key = jl::key(event);
    if (!key || !_model->key(*key)) [super keyDown:event];
}

#pragma mark - Accessibility

// Classic draws its picture and arrows itself; the Hero view and the footer
// are views and speak for themselves.
- (NSArray *)accessibilityChildren {
    NSArray *views = [super accessibilityChildren] ?: @[];
    if (_model->isHero()) return views;
    NSMutableArray *all = [NSMutableArray arrayWithObject:_spokenPicture];
    _spokenPicture.accessibilityLabel = jl::ns(_model->spokenPicture(_image != nil));
    _spokenPicture.accessibilityFrameInParentSpace = [self spokenFrame:_model->artPlace()];
    for (AlbumArtSpokenArrow *arrow in _spokenArrows) {
        if (!_model->canStep(arrow.direction)) continue;
        arrow.accessibilityFrameInParentSpace = [self spokenFrame:_model->arrowPlace(arrow.direction)];
        [all addObject:arrow];
    }
    [all addObjectsFromArray:views];
    return all;
}

// Its y runs up from the view's lower edge, also in a flipped view.
- (NSRect)spokenFrame:(const jl::Rect &)place {
    return NSMakeRect(place.x, NSHeight(self.bounds) - place.bottom(), place.w, place.h);
}

- (BOOL)accessibilityPerformShowMenu {
    NSMenu *menu = [self contextMenu];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds)) inView:self];
    return menu != nil;
}

#pragma mark - Classic

- (void)refreshDisplay {
    [self setNeedsDisplay:YES];
}

- (void)setImage:(NSImage *)image {
    _image = image;
    [self setNeedsDisplay:YES];
}

- (BOOL)isSquare {
    return _model->square();
}

- (void)setIsSquare:(BOOL)isSquare {
    _model->setSquare(isSquare);
}

- (NSString *)artworkTypeName {
    const auto &name = _model->typeName();
    return name ? jl::ns(*name) : nil;
}

- (void)setArtworkTypeName:(NSString *)artworkTypeName {
    _model->setTypeName(jl::optStr(artworkTypeName));
}

- (void)setDriveMissing:(BOOL)driveMissing {
    _driveMissing = driveMissing;
    _model->setDriveMissing(driveMissing);
}

- (BOOL)canNavigatePrevious {
    return _model->canStep(-1);
}

- (void)setCanNavigatePrevious:(BOOL)canNavigatePrevious {
    _model->setCanStep(-1, canNavigatePrevious);
}

- (BOOL)canNavigateNext {
    return _model->canStep(1);
}

- (void)setCanNavigateNext:(BOOL)canNavigateNext {
    _model->setCanStep(1, canNavigateNext);
}

#pragma mark - Hero

- (BOOL)heroMode {
    return _model->isHero();
}

- (void)setHeroMode:(BOOL)heroMode {
    _model->setHero(heroMode);
}

- (void)setHeroView:(NSView *)heroView {
    if (_heroView == heroView) return;
    [_heroView removeFromSuperview];
    _heroView = heroView;
    if (heroView) {
        heroView.translatesAutoresizingMaskIntoConstraints = YES;
        heroView.autoresizingMask = NSViewNotSizable;
        [self addSubview:heroView positioned:NSWindowBelow relativeTo:_bar];
        [self placeHeroView];
    }
}

- (void)layoutParts {
    [self placeHeroView];
    const jl::Rect footer = _model->footerRect();
    if (footer.empty()) {
        if (_bar.hidden) return;
        const BOOL focused = _bar.hasFocus;
        _bar.hidden = YES;
        if (focused) [self.window makeFirstResponder:_heroView];  // none in Classic, which takes no focus
        [self setNeedsDisplay:YES];
        return;
    }
    const NSRect frame = jl::cg(footer);
    const BOOL moved = _bar.hidden || !NSEqualRects(_bar.frame, frame);
    _bar.frame = frame;
    _bar.hidden = NO;
    [_bar show:_model->footerPlan()];
    if (moved) [self setNeedsDisplay:YES];
}

- (void)placeHeroView {
    if (!_heroView) return;
    const NSRect frame = jl::cg(_model->artPlace());
    if (!NSEqualRects(_heroView.frame, frame)) {
        _heroView.frame = frame;
    }
}

- (void)layout {
    [super layout];
    [self layoutParts];
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [super resizeSubviewsWithOldSize:oldSize];
    [self layoutParts];
}

#pragma mark - Footer

- (AlbumArtFooterState)footerState {
    return (AlbumArtFooterState)_model->footer().state();
}

- (NSString *)footerMessage {
    const auto &message = _model->footer().message();
    return message ? jl::ns(*message) : nil;
}

- (NSUInteger)footerThumbnailCount {
    return _model->footer().thumbnails().size();
}

- (CGFloat)footerHeight {
    return _model->footerRect().h;
}

- (PanelFooter &)footer {
    return _model->footer();
}

@end
