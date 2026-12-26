//
//  PlaybackControlsPanelView.mm
//  foo_jl_playback_controls_ext
//
//  A panel with the items of an arrangement
//

#import "PlaybackControlsPanelView.h"
#import "PlaybackControlsEditOverlay.h"
#import "PlaybackControlsItemViews.h"
#import "TrackInfoView.h"
#import "VolumeSliderView.h"
#include "../../../../shared/ThemeColor.h"
#include "Bridge.h"
#include <algorithm>

using namespace jl::playback_controls;

NSNotificationName const PlaybackControlsEditingEndedNotification = @"PlaybackControlsEditingEnded";
NSNotificationName const PlaybackControlsSliderFillNotification = @"PlaybackControlsSliderFill";

namespace {
struct Shown {
    Item item;                 // with the size that it has now, which a low panel makes smaller
    NSView *view;              // nil for spaces and the like
    std::optional<ItemLook> look;
};

// So that no key presses one while it is edited
void keepKeysFrom(NSView *view) {
    if ([view isKindOfClass:NSControl.class]) ((NSControl *)view).refusesFirstResponder = YES;
    if ([view isKindOfClass:TrackInfoView.class]) ((TrackInfoView *)view).refusesFirstResponder = YES;
    for (NSView *part in view.subviews) keepKeysFrom(part);
}

NSColor *fillColor(const SliderFill &fill) {
    switch (fill.colour) {
        case SliderColour::Accent: return nil;
        case SliderColour::Grey: return NSColor.secondaryLabelColor;
        case SliderColour::Own: break;
    }
    return JLColorFromARGB(fill.own);
}

const NSTimeInterval kHold = 0.5;
const double kEmptyTime = 30;  // its width while it is edited
__weak PlaybackControlsPanelView *g_edited = nil;
}  // namespace

@interface PlaybackControlsPanelView () <VolumeSliderViewDelegate, NSGestureRecognizerDelegate>
@end

@implementation PlaybackControlsPanelView {
    PanelModel *_model;
    VolumeMemory *_memory;
    std::vector<Shown> _shown;  // in the arrangement's order, a group before its items
    PlaybackControlsItemButton *_moreButton;
    Solved _places;
    PlaybackControlsEditOverlay *_overlay;  // on top of all, while the arrangement is edited
}

- (instancetype)initWithModel:(PanelModel &)model memory:(VolumeMemory &)memory {
    const auto wished = model.wishedSize();
    self = [super initWithFrame:wished ? NSMakeRect(0, 0, 320, 60) : NSMakeRect(0, 0, 400, 50)];
    if (self) {
        _model = &model;
        _memory = &memory;
        __weak PlaybackControlsPanelView *weakSelf = self;
        _moreButton = [[PlaybackControlsItemButton alloc] initWithIconSize:iconSize(Item(ItemType::Order)) face:Face::Icon
                                                                   onClick:^(NSView *view) { [weakSelf openMoreMenu]; }];
        [_moreButton showLook:{.symbol = kMoreSymbol, .label = kMoreLabel, .tooltip = kMoreLabel}];
        if (wished) {
            // For a host that asks. At 999 it never forces the host's slot.
            for (NSLayoutConstraint *wish in @[ [self.widthAnchor constraintGreaterThanOrEqualToConstant:wished->w],
                                                [self.heightAnchor constraintGreaterThanOrEqualToConstant:wished->h] ]) {
                wish.priority = 999;
                wish.active = YES;
            }
        }
        NSPressGestureRecognizer *hold = [[NSPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
        hold.minimumPressDuration = kHold;
        hold.delaysPrimaryMouseButtonEvents = NO;
        hold.delegate = self;
        [self addGestureRecognizer:hold];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(showSliderFill)
                                                   name:PlaybackControlsSliderFillNotification object:nil];
        [self showArrangement];
    }
    return self;
}

- (void)clearModel {
    [self endEditing];
    _model = nullptr;
}

#pragma mark - Items

- (NSView *)viewFor:(const Item &)item {
    __weak PlaybackControlsPanelView *weakSelf = self;
    const Item copy = item;
    NSView *view = PlaybackControlsMakeItemView(item, *_memory, self, ^(const SeekTo &to) { [weakSelf seek:to]; },
                                                ^(NSView *clicked) { [weakSelf click:copy from:clicked]; });
    view.translatesAutoresizingMaskIntoConstraints = YES;  // -layout sets the frames
    view.hidden = YES;
    [self showSliderFillIn:view of:item];
    if (_overlay) keepKeysFrom(view);
    return view;
}

- (void)showSliderFillIn:(NSView *)view of:(const Item &)item {
    if (item.type == ItemType::Volume) ((PlaybackControlsVolumeItem *)view).fillColor = fillColor(_model->sliderFill());
    if (item.type == ItemType::Seek) ((PlaybackControlsSeekItem *)view).trackFillColor = fillColor(_model->sliderFill());
}

- (void)showSliderFill {
    if (!_model) return;
    for (const Shown &shown : _shown) [self showSliderFillIn:shown.view of:shown.item];
}

- (void)addItem:(NSView *)view {
    [self addSubview:view positioned:_overlay ? NSWindowBelow : NSWindowAbove relativeTo:_overlay];
}

- (void)showArrangement {
    if (!_model) return;
    if (_overlay && _overlay.editor.id() != _model->arrangement().id) {
        [self endEditing];
        return;
    }
    for (const Shown &shown : _shown) [shown.view removeFromSuperview];
    [_moreButton removeFromSuperview];
    _shown.clear();
    eachItem(_model->arrangement(), [&](const Item &item) {
        NSView *view = [self viewFor:item];
        if (view) [self addItem:view];
        _shown.push_back({.item = item, .view = view});
    });
    _moreButton.hidden = YES;
    _moreButton.refusesFirstResponder = _overlay != nil;
    [self addItem:_moreButton];
    [self showItems];
    [self showVolume];
    [self showCover];
    self.needsLayout = YES;
}

- (void)showLookOf:(Shown &)shown {
    if (![shown.view conformsToProtocol:@protocol(PlaybackControlsItemView)]) return;
    ItemLook look = _model->look(shown.item);
    if (shown.look == look) return;
    [(id<PlaybackControlsItemView>)shown.view showLook:look];
    // Its text may need another width
    if (!shown.look || shown.look->value != look.value) self.needsLayout = YES;
    shown.look = std::move(look);
}

- (void)showItems {
    if (!_model) return;
    for (Shown &shown : _shown) {
        [self showLookOf:shown];
        [self showPositionIn:shown];
    }
    if (self.onShown) self.onShown();
}

- (void)showPositionIn:(const Shown &)shown {
    if (shown.item.type == ItemType::Seek) [(PlaybackControlsSeekItem *)shown.view showPosition:_model->position()];
}

- (void)showCoverIn:(const Shown &)shown {
    if (shown.item.type == ItemType::Art) [(PlaybackControlsArtButton *)shown.view showCover:_model->cover()];
}

- (void)showCover {
    if (!_model) return;
    for (const Shown &shown : _shown) [self showCoverIn:shown];
}

- (void)showVolume {
    if (!_model) return;
    [self showItems];
    for (const Shown &shown : _shown) {
        if (shown.item.type == ItemType::Volume) [(PlaybackControlsVolumeItem *)shown.view showVolume:_model->volume()];
    }
}

#pragma mark - Layout

- (void)layout {
    if (_model) [self placeItems];  // first, so that the items lay out their own contents in these frames
    [super layout];
}

- (void)placeItems {
    const auto measured = [&](const Item &item) -> Measure {
        const auto shown = std::ranges::find(_shown, item.id, [](const Shown &s) { return s.item.id; });
        if (shown == _shown.end()) return measureOf(item);
        if (item.type == ItemType::Time) {
            jl::Size size = jl::size(shown->view.intrinsicContentSize);
            if (_overlay && ((NSTextField *)shown->view).stringValue.length == 0) size.w = kEmptyTime;  // else nobody could pick it
            return measureOf(item, size);
        }
        if (![shown->view isKindOfClass:PlaybackControlsItemButton.class]) return measureOf(item);
        PlaybackControlsItemButton *button = (PlaybackControlsItemButton *)shown->view;
        Item now = item;
        now.face = button.face;
        return measureOf(now, jl::size(button.attributedTitle.size));
    };
    Solved solved = solve(_model->arrangement(), measured, jl::size(self.bounds.size), self.window.backingScaleFactor);
    for (Shown &shown : _shown) {
        const auto placed = std::ranges::find(solved.items, shown.item.id, &Placed::id);
        if (!shown.view) continue;
        if (placed == solved.items.end()) {
            shown.view.hidden = YES;
            continue;
        }
        if (shown.item.size != placed->size) {
            shown.item.size = placed->size;
            NSView *resized = [self viewFor:shown.item];
            [self replaceSubview:shown.view with:resized];
            shown.view = resized;
            shown.look.reset();
            [self showLookOf:shown];
            [self showPositionIn:shown];
            [self showCoverIn:shown];
            if (shown.item.type == ItemType::Volume) [(PlaybackControlsVolumeItem *)resized showVolume:_model->volume()];
        }
        if (shown.item.type == ItemType::Volume) ((PlaybackControlsVolumeItem *)shown.view).collapsed = placed->collapsed;
        shown.view.frame = [shown.view frameForAlignmentRect:jl::cg(placed->frame)];
        shown.view.hidden = NO;
    }
    _moreButton.hidden = !solved.overflowButton;
    if (solved.overflowButton) _moreButton.frame = [_moreButton frameForAlignmentRect:jl::cg(*solved.overflowButton)];
    _places = std::move(solved);
    [_overlay showPlaces:_places];
    if (self.onShown) self.onShown();
}

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    self.needsLayout = YES;
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    self.needsLayout = YES;
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    self.needsLayout = YES;
}

#pragma mark - Editing

+ (PlaybackControlsPanelView *)edited {
    return g_edited;
}

- (void)beginEditing:(std::shared_ptr<ArrangementEditor>)editor {
    [self beginEditing:std::move(editor) inPage:NO];
}

- (void)beginEditing:(std::shared_ptr<ArrangementEditor>)editor inPage:(BOOL)inPage {
    [g_edited endEditing];
    if (!_model) return;
    g_edited = self;
    __weak PlaybackControlsPanelView *weakSelf = self;
    const std::weak_ptr<ArrangementEditor> edited = editor;
    void (^end)(void) = ^{ [weakSelf endEditing]; };
    void (^deselect)(void) = ^{ if (const auto now = edited.lock()) now->select(std::nullopt); };
    _overlay = [[PlaybackControlsEditOverlay alloc] initWithEditor:std::move(editor) onEnd:inPage ? deselect : end];
    _overlay.frame = self.bounds;
    _overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self addSubview:_overlay];
    [self showArrangement];  // with views that take no keys
    if (!inPage) [self.window makeFirstResponder:_overlay];
}

- (void)endEditing {
    if (!_overlay) return;
    [_overlay removeFromSuperview];
    _overlay = nil;
    if (g_edited == self) g_edited = nil;
    [self showArrangement];
    if (self.onEditingEnded) self.onEditingEnded();
    [NSNotificationCenter.defaultCenter postNotificationName:PlaybackControlsEditingEndedNotification object:nil];
}

- (const Solved &)places {
    return _places;
}

- (BOOL)gestureRecognizer:(NSGestureRecognizer *)recognizer shouldAttemptToRecognizeWithEvent:(NSEvent *)event {
    if (!_model || _overlay || !_model->customizesByHolding()) return NO;
    return [self hitTest:[self.superview convertPoint:event.locationInWindow fromView:nil]] == self;
}

- (void)held:(NSGestureRecognizer *)recognizer {
    if (recognizer.state == NSGestureRecognizerStateBegan && self.onMenuCommand) self.onMenuCommand(MenuCustomize);
}

- (NSArray *)accessibilityChildren {
    return _overlay ? @[ _overlay ] : [super accessibilityChildren];
}

- (id)accessibilityHitTest:(NSPoint)point {
    return _overlay ? [_overlay accessibilityHitTest:point] : [super accessibilityHitTest:point];
}

#pragma mark - Actions

- (void)click:(const Item &)item from:(NSView *)view {
    if (!_model) return;
    const ItemsMenu menu = _model->menuOf(item);
    if (menu.items.empty()) {
        _model->press(item);
    } else {
        [self open:[self menuFrom:menu] at:view];
    }
}

- (void)seek:(const SeekTo &)to {
    if (_model) _model->seek(to);
}

- (NSMenu *)menuFrom:(const ItemsMenu &)menu {
    __weak PlaybackControlsPanelView *weakSelf = self;
    return jl::menu(menu.items, [weakSelf, choices = menu.choices](int command) {
        PlaybackControlsPanelView *view = weakSelf;
        if (view && view->_model && command > 0 && command <= (int)choices.size()) view->_model->choose(choices[command - 1]);
    });
}

- (NSMenu *)moreMenu {
    return [self menuFrom:_model->overflowMenu(_places.overflow)];
}

- (void)openMoreMenu {
    if (_model) [self open:[self moreMenu] at:_moreButton];
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    if (!_model) return nil;
    const ArrangementMenu menu = _model->contextMenu();
    if (menu.items.empty()) return nil;
    __weak PlaybackControlsPanelView *weakSelf = self;
    return jl::menu(menu.items, [weakSelf, arrangements = menu.arrangements](int command) {
        PlaybackControlsPanelView *view = weakSelf;
        if (!view || !view->_model) return;
        if (command >= MenuFirstArrangement) {
            view->_model->useArrangement(arrangements.at(command - MenuFirstArrangement));
        } else if (view.onMenuCommand) {
            view.onMenuCommand(command);
        }
    });
}

- (void)open:(NSMenu *)menu at:(NSView *)view {
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, view.flipped ? NSMaxY(view.bounds) : 0) inView:view];
}

#pragma mark - VolumeSliderViewDelegate

- (void)volumeSliderView:(VolumeSliderView *)view didChangeVolume:(float)volumeDB {
    if (_model) _model->setVolume(volumeDB);
}

- (void)volumeSliderView:(VolumeSliderView *)view didStepVolume:(int)direction {
    if (_model) _model->stepVolume(direction);
}

- (void)volumeSliderView:(VolumeSliderView *)view didTurnWheel:(int)direction {
    if (_model) _model->turnVolume(direction);
}

- (BOOL)volumeSliderViewTakesWheel:(VolumeSliderView *)view {
    return _model && _model->turnsByWheel();
}

- (void)volumeSliderViewDidToggleDeviceMute:(VolumeSliderView *)view {
    if (_model) _model->toggleDeviceMute();
}

@end
