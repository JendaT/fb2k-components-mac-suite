//
//  AlbumArtView.mm
//  foo_jl_album_art_mac
//
//  Draws what album_art/ArtViewModel.h says, and tells it what the pointer does
//

#import "AlbumArtView.h"
#import "../Core/ArtworkResult.h"
#include "Bridge.h"
#include "Services.h"
#include "album_art/ArtViewModel.h"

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

void DrawText(const FooterText &text) {
    NSMutableDictionary *attributes = [@{
        NSFontAttributeName : [NSFont systemFontOfSize:text.size],
        NSForegroundColorAttributeName : RoleColor(text.role, text.opacity),
        NSParagraphStyleAttributeName : CenteredParagraphStyle()
    } mutableCopy];
    if (text.underlined) attributes[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    [jl::ns(text.text) drawInRect:jl::cg(text.box) withAttributes:attributes];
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

void DrawThumbnail(const FooterPlan::Thumbnail &thumbnail) {
    const NSRect box = jl::cg(thumbnail.box);
    [[NSColor colorWithWhite:0 alpha:FooterModel::kThumbnailShade] setFill];
    NSRectFill(box);
    DrawPicture((__bridge NSImage *)thumbnail.picture.get(), thumbnail.fitted, nil);
    if (thumbnail.lit) {
        [[NSColor.systemBlueColor colorWithAlphaComponent:FooterModel::kLitOpacity] setFill];
        NSRectFillUsingOperation(box, NSCompositingOperationSourceOver);
        [NSColor.systemBlueColor setStroke];
        NSBezierPath *border = [NSBezierPath bezierPathWithRect:NSInsetRect(box, FooterModel::kLitInset, FooterModel::kLitInset)];
        border.lineWidth = FooterModel::kLitBorder;
        [border stroke];
    }
    if (thumbnail.label) DrawText(*thumbnail.label);
}

void DrawFooter(const FooterPlan &plan) {
    [[NSColor.controlBackgroundColor blendedColorWithFraction:FooterModel::kShade ofColor:NSColor.blackColor] setFill];
    NSRectFill(jl::cg(plan.rect));
    [RoleColor(jl::Role::Text, FooterModel::kLineOpacity) setFill];
    NSRectFill(jl::cg(plan.line));
    for (const FooterText &text : plan.texts) DrawText(text);
    for (const auto &thumbnail : plan.thumbnails) DrawThumbnail(thumbnail);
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
    void artPlaceChanged() override;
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
    void pickThumbnail(std::size_t which) override {
        AlbumArtView *v = view;
        if ([v.delegate respondsToSelector:@selector(albumArtView:didSelectThumbnailAtIndex:)]) {
            [v.delegate albumArtView:v didSelectThumbnailAtIndex:(NSInteger)which];
        }
    }
    void cancelSearch() override {
        AlbumArtView *v = view;
        if ([v.delegate respondsToSelector:@selector(albumArtViewDidRequestCancelSearch:)]) [v.delegate albumArtViewDidRequestCancelSearch:v];
    }
};

}  // namespace

@interface AlbumArtView () {
    ArtViewClient _client;
    std::unique_ptr<ArtViewModel> _model;
    NSTrackingArea *_trackingArea;
}
- (void)layoutHeroView;
@end

void ArtViewClient::artPlaceChanged() { [view layoutHeroView]; }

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
    self.layer.backgroundColor = [[NSColor clearColor] CGColor];
    _client.view = self;
    _model = std::make_unique<ArtViewModel>(jl::makeExecutor(), jl::makeTextMeasurer(), _client);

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

    // The Hero view draws the art area; only the footer is drawn here.
    if (!_model->isHero()) [self drawArt:dirtyRect];
    const FooterPlan footer = _model->footerPlan();
    if (jl::intersects(jl::rect(dirtyRect), footer.rect)) DrawFooter(footer);
}

- (void)drawArt:(NSRect)dirtyRect {
    // Only what was asked for: the footer is drawn again on its own, and that
    // must not erase the picture.
    [NSColor.controlBackgroundColor setFill];
    NSRectFill(dirtyRect);

    // Scaling a full-size picture well is slow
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
    _model->press([self placeOf:event]);
}

- (void)rightMouseDown:(NSEvent *)event {
    if ([self.delegate respondsToSelector:@selector(albumArtViewRequestsContextMenu:atPoint:)]) {
        [self.delegate albumArtViewRequestsContextMenu:self atPoint:jl::cg([self placeOf:event])];
    }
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
        [self addSubview:heroView];
        [self layoutHeroView];
    }
}

- (void)layoutHeroView {
    if (!_heroView) return;
    const NSRect frame = jl::cg(_model->artPlace());
    if (!NSEqualRects(_heroView.frame, frame)) {
        _heroView.frame = frame;
    }
}

- (void)layout {
    [super layout];
    [self layoutHeroView];
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [super resizeSubviewsWithOldSize:oldSize];
    [self layoutHeroView];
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
    return _model->footer().height();
}

- (void)showSearchStarted {
    _model->footer().searchStarted();
}

- (void)showSearchProgress:(NSString *)message {
    _model->footer().searching(jl::optStr(message));
}

- (void)showSearchCompletedWithResults:(NSUInteger)count {
    _model->footer().searchCompleted(count);
}

- (void)showThumbnails:(NSArray<NSImage *> *)thumbnails results:(NSArray<ArtworkResult *> *)results {
    std::vector<FooterThumbnail> shown;
    for (NSUInteger i = 0; i < thumbnails.count; i++) {
        NSImage *image = thumbnails[i];
        FooterThumbnail thumbnail{.picture = AnyPicture((__bridge_retained void *)image, CFRelease), .size = jl::size(image.size), .label = {}};
        if (i < results.count) thumbnail.label = remoteTypeName(results[i].artwork.type);
        shown.push_back(std::move(thumbnail));
    }
    _model->footer().showThumbnails(std::move(shown));
}

- (void)showError:(NSString *)message {
    _model->footer().showError(jl::optStr(message));
}

- (void)showPassingError:(NSString *)message {
    _model->footer().showPassingError(jl::optStr(message));
}

- (void)hideFooter {
    _model->footer().hide();
}

@end
