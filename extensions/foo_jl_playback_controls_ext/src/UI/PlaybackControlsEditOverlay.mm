//
//  PlaybackControlsEditOverlay.mm
//  foo_jl_playback_controls_ext
//
//  Lies on top of a panel while its arrangement is edited
//

#import "PlaybackControlsEditOverlay.h"
#include "Bridge.h"
#include "playback_controls/Customize.h"
#include "playback_controls/ItemLook.h"
#include <algorithm>
#include <cmath>
#include <map>

using namespace jl::playback_controls;

NSPasteboardType const PlaybackControlsItemPasteboardType = @"com.foobar2000.playbackcontrols.item";
NSPasteboardType const PlaybackControlsNewItemPasteboardType = @"com.foobar2000.playbackcontrols.newitem";

static const double kDragDistance = 3;   // of the mouse, before an item comes along
static const double kOutside = 20;       // so far from the panel an item that is let go of is removed
static const double kScrollEdge = 24;    // so near the end of what is visible a drag scrolls,
static const double kScrollStep = 12;    // by this each time
static const double kRadius = 4;
static const double kLeastHandle = 9;    // the width at which a divider or a small space is picked and outlined

@interface PlaybackControlsEditOverlay () <NSDraggingSource>
- (void)select:(ItemId)item;
- (BOOL)isSelected:(ItemId)item;
- (BOOL)step:(ItemId)item by:(int)direction;
- (BOOL)remove:(ItemId)item;
@end

BOOL PlaybackControlsUndoByKey(NSEvent *event, ArrangementEditor &editor) {
    const auto key = jl::key(event);
    const bool isZ = key && [event.charactersIgnoringModifiers caseInsensitiveCompare:@"z"] == NSOrderedSame;
    if (!isZ || (key->modifiers & ~jl::ModShift) != jl::ModPrimary) return NO;
    if (key->modifiers & jl::ModShift) editor.redo();
    else editor.undo();
    return YES;
}

#pragma mark - An item for VoiceOver

// It stands for a place in the order, as the ids do: after a move the same element is another item.
@interface PlaybackControlsEditElement : NSAccessibilityElement
@property (nonatomic, weak) PlaybackControlsEditOverlay *overlay;
@property (nonatomic) ItemId item;
@end

@implementation PlaybackControlsEditElement

- (BOOL)isAccessibilityElement {
    return YES;
}

- (BOOL)isAccessibilitySelected {
    return [self.overlay isSelected:self.item];
}

- (BOOL)isAccessibilityFocused {
    return [self.overlay isSelected:self.item];
}

- (void)setAccessibilityFocused:(BOOL)focused {
    if (focused) [self.overlay select:self.item];
}

- (BOOL)accessibilityPerformPress {
    [self.overlay select:self.item];
    return YES;
}

- (NSArray<NSAccessibilityCustomAction *> *)accessibilityCustomActions {
    __weak PlaybackControlsEditElement *weakSelf = self;
    const auto action = [](NSString *name, BOOL (^run)(void)) {
        return [[NSAccessibilityCustomAction alloc] initWithName:name handler:run];
    };
    return @[
        action(@"Move Left", ^{ return [weakSelf.overlay step:weakSelf.item by:-1]; }),
        action(@"Move Right", ^{ return [weakSelf.overlay step:weakSelf.item by:1]; }),
        action(@"Remove", ^{ return [weakSelf.overlay remove:weakSelf.item]; }),
    ];
}

@end

#pragma mark -

namespace {
// Where a drop goes: into a group with an item, or to a place
struct Target {
    std::optional<ItemId> onto;
    std::optional<DropPlace> place;
};
}  // namespace

@implementation PlaybackControlsEditOverlay {
    std::shared_ptr<ArrangementEditor> _editor;
    void (^_onEnd)(void);
    jl::ObserverList<>::Token _changes;
    Solved _places;
    std::map<ItemId, PlaybackControlsEditElement *> _elements;  // of the items in _places
    NSPoint _pressed;
    std::optional<ItemId> _picked;   // by a press that may become a drag
    std::optional<ItemId> _dragged;
    BOOL _newOne;                    // from the palette, over the panel
    Target _target;
}

- (instancetype)initWithEditor:(std::shared_ptr<ArrangementEditor>)editor onEnd:(void (^)(void))onEnd {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _editor = std::move(editor);
        _onEnd = [onEnd copy];
        __weak PlaybackControlsEditOverlay *weakSelf = self;
        _changes = _editor->changed().add([weakSelf] { [weakSelf editorChanged]; });
        [self registerForDraggedTypes:@[ PlaybackControlsItemPasteboardType ]];
    }
    return self;
}

- (const ArrangementEditor &)editor {
    return *_editor;
}

- (void)showPlaces:(const Solved &)places {
    _places = places;
    std::map<ItemId, PlaybackControlsEditElement *> elements;
    eachItem(_editor->now(), [&](const Item &item) {
        const jl::Rect *frame = [self frameOf:item.id];
        if (!frame) return;
        const auto known = _elements.find(item.id);
        PlaybackControlsEditElement *element = known == _elements.end() ? [[PlaybackControlsEditElement alloc] init] : known->second;
        element.overlay = self;
        element.item = item.id;
        element.accessibilityParent = self;
        element.accessibilityRole = NSAccessibilityButtonRole;
        element.accessibilityLabel = jl::ns(titleOf(item));
        element.accessibilityFrameInParentSpace = jl::cg([self handleOf:*frame]);
        elements[item.id] = element;
    });
    for (const auto &[item, element] : _elements) {
        if (!elements.contains(item)) element.item = 0;  // VoiceOver may still have it
    }
    _elements = std::move(elements);
    self.needsDisplay = YES;
}

- (void)editorChanged {
    _picked.reset();
    _dragged.reset();  // the ids may be of other items now
    _target = {};
    self.needsDisplay = YES;
    [self.superview layoutSubtreeIfNeeded];  // the next key or press needs the new places
    if (id element = self.accessibilityFocusedUIElement; element != self) {
        NSAccessibilityPostNotification(element, NSAccessibilityFocusedUIElementChangedNotification);
    }
}

- (const jl::Rect *)frameOf:(ItemId)item {
    const auto placed = std::ranges::find(_places.items, item, &Placed::id);
    return placed == _places.items.end() ? nullptr : &placed->frame;
}

// Where an item is picked and outlined. A narrow one takes a little of what is beside it.
- (jl::Rect)handleOf:(const jl::Rect &)frame {
    if (frame.w >= kLeastHandle) return frame;
    return jl::intersection(frame.inset((frame.w - kLeastHandle) / 2, 0), jl::rect(self.bounds));
}

- (std::optional<ItemId>)itemAt:(NSPoint)point {
    std::optional<ItemId> found, narrow;
    double nearest = kLeastHandle;
    for (const Placed &placed : _places.items) {  // an item in a group comes after it
        if (![self handleOf:placed.frame].contains(jl::point(point))) continue;
        found = placed.id;
        const double away = std::abs(point.x - placed.frame.centre().x);
        if (placed.frame.w >= kLeastHandle || away > nearest) continue;
        narrow = placed.id;
        nearest = away;
    }
    return narrow ? narrow : found;
}

#pragma mark - Editing

- (void)select:(ItemId)item {
    _editor->select(item);
}

- (BOOL)isSelected:(ItemId)item {
    return _editor->selected() == item;
}

- (BOOL)step:(ItemId)item by:(int)direction {
    return static_cast<bool>(_editor->step(item, direction));
}

- (BOOL)remove:(ItemId)item {
    return static_cast<bool>(_editor->remove(item));
}

// The items that show, in their order
- (void)selectNext:(int)direction {
    const auto &items = _places.items;
    if (items.empty()) return;
    const auto now = std::ranges::find(items, _editor->selected(), [](const Placed &p) { return std::optional(p.id); });
    if (now == items.end()) {
        _editor->select(direction > 0 ? items.front().id : items.back().id);
    } else if (now != (direction > 0 ? items.end() - 1 : items.begin())) {
        _editor->select((now + direction)->id);
    }
}

#pragma mark - Mouse

- (NSView *)hitTest:(NSPoint)point {
    return !self.hidden && NSPointInRect([self convertPoint:point fromView:self.superview], self.bounds) ? self : nil;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}

- (BOOL)mouseDownCanMoveWindow {
    return NO;
}

- (void)mouseDown:(NSEvent *)event {
    [self.window makeFirstResponder:self];
    _pressed = [self convertPoint:event.locationInWindow fromView:nil];
    const auto item = [self itemAt:_pressed];
    _editor->select(item);
    _picked = item;
}

- (void)mouseDragged:(NSEvent *)event {
    const NSPoint now = [self convertPoint:event.locationInWindow fromView:nil];
    if (!_picked || std::hypot(now.x - _pressed.x, now.y - _pressed.y) < kDragDistance) return;
    const jl::Rect *frame = [self frameOf:*_picked];
    if (!frame) return;
    _dragged = std::exchange(_picked, std::nullopt);
    NSPasteboardItem *held = [[NSPasteboardItem alloc] init];
    [held setString:jl::ns(_editor->session().text(false)) forType:PlaybackControlsItemPasteboardType];
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:held];
    const NSRect place = jl::cg([self handleOf:*frame]);
    [item setDraggingFrame:place contents:[self pictureOf:place]];
    self.needsDisplay = YES;  // the places at the ends
    [self beginDraggingSessionWithItems:@[ item ] event:event source:self];
}

- (void)mouseUp:(NSEvent *)event {
    _picked.reset();
}

// Not up to the panel, whose menu they would open, or to the host
- (void)rightMouseDown:(NSEvent *)event {
}
- (void)rightMouseUp:(NSEvent *)event {
}
- (void)otherMouseDown:(NSEvent *)event {
}
- (void)otherMouseUp:(NSEvent *)event {
}

- (NSImage *)pictureOf:(NSRect)place {
    NSView *panel = self.superview;
    NSBitmapImageRep *rep = [panel bitmapImageRepForCachingDisplayInRect:place];
    if (!rep) return nil;
    [panel cacheDisplayInRect:place toBitmapImageRep:rep];
    NSImage *picture = [[NSImage alloc] initWithSize:place.size];
    [picture addRepresentation:rep];
    return picture;
}

#pragma mark - Drag, as its source

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return context == NSDraggingContextWithinApplication ? NSDragOperationMove : NSDragOperationNone;
}

// The panel can be wider than what shows it, as the preview can be. visibleRect alone goes beyond a view that doesn't clip.
- (NSRect)visiblePart {
    return NSIntersectionRect(self.visibleRect, self.bounds);
}

- (BOOL)isOutside:(NSPoint)screenPoint {
    const NSPoint inWindow = [self.window convertPointFromScreen:screenPoint];
    return !NSPointInRect([self convertPoint:inWindow fromView:nil], NSInsetRect(self.visiblePart, -kOutside, -kOutside));
}

- (void)draggingSession:(NSDraggingSession *)session movedToPoint:(NSPoint)screenPoint {
    const BOOL outside = [self isOutside:screenPoint];
    session.animatesToStartingPositionsOnCancelOrFail = !outside;
    if (outside) [NSCursor.disappearingItemCursor set];
}

- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation {
    const auto dragged = std::exchange(_dragged, std::nullopt);
    _target = {};
    self.needsDisplay = YES;
    [NSCursor.arrowCursor set];
    // With the button still down Escape ended it.
    if (!dragged || operation != NSDragOperationNone || [self buttonIsDown] || ![self isOutside:screenPoint]) return;
    [self remove:*dragged];
}

- (BOOL)buttonIsDown {
    return (NSEvent.pressedMouseButtons & 1) != 0;
}

#pragma mark - Drag, as its destination

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
    return [self draggingUpdated:info];
}

// AppKit asks again while the mouse rests.
- (void)scrollFor:(id<NSDraggingInfo>)info {
    const NSRect visible = self.visiblePart;
    const CGFloat x = [self convertPoint:info.draggingLocation fromView:nil].x;
    const CGFloat by = x < NSMinX(visible) + kScrollEdge ? -kScrollStep : x > NSMaxX(visible) - kScrollEdge ? kScrollStep : 0;
    const NSRect next = NSIntersectionRect(NSOffsetRect(visible, by, 0), self.bounds);
    if (by != 0 && !NSContainsRect(visible, next)) [self scrollRectToVisible:next];
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info {
    _target = [self targetOf:info];
    if (_target.onto || _target.place) {
        [self scrollFor:info];
        _target = [self targetOf:info];
    }
    _newOne = !_dragged && (_target.onto || _target.place);
    self.needsDisplay = YES;
    if (!_target.onto && !_target.place) return NSDragOperationNone;
    return _newOne ? NSDragOperationCopy : NSDragOperationMove;
}

- (void)draggingExited:(id<NSDraggingInfo>)info {
    _target = {};
    _newOne = NO;
    self.needsDisplay = YES;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    const Target target = [self targetOf:info];
    const auto dragged = _dragged;
    _target = {};
    _newOne = NO;
    self.needsDisplay = YES;
    if (!dragged) {
        const auto item = [self newItemOf:info];
        if (!item) return NO;
        if (target.onto) return static_cast<bool>(_editor->group(*item, *target.onto));
        return target.place && _editor->insert(*item, *target.place);
    }
    if (target.onto) return static_cast<bool>(_editor->group(*dragged, *target.onto));
    return target.place && _editor->move(*dragged, *target.place);
}

- (std::optional<Item>)newItemOf:(id<NSDraggingInfo>)info {
    NSString *text = [info.draggingPasteboard stringForType:PlaybackControlsNewItemPasteboardType];
    return text ? itemOf(jl::str(text)) : std::nullopt;
}

// Nothing for what comes from elsewhere
- (Target)targetOf:(id<NSDraggingInfo>)info {
    NSString *session = [info.draggingPasteboard stringForType:PlaybackControlsItemPasteboardType];
    if (!session || jl::str(session) != _editor->session().text(false)) return {};
    if (!_dragged && ![self newItemOf:info]) return {};
    const jl::Point point = jl::point([self convertPoint:info.draggingLocation fromView:nil]);
    bool isGroup = false;
    eachItem(_editor->now(), [&](const Item &item) { isGroup = isGroup || (item.id == _dragged && item.type == ItemType::Group); });
    if (const auto onto = groupAt(_editor->now(), _places, point); onto && onto != _dragged && !isGroup) return {.onto = onto};
    return {.place = dropAt(_editor->now(), _places, point, !isGroup)};
}

#pragma mark - Keyboard

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (void)keyDown:(NSEvent *)event {
    const auto key = jl::key(event);
    if (!key) return;
    switch (key->key) {
        case jl::Key::Left:
        case jl::Key::Up: [self arrow:-1 modifiers:key->modifiers]; break;
        case jl::Key::Right:
        case jl::Key::Down: [self arrow:1 modifiers:key->modifiers]; break;
        case jl::Key::Delete:
        case jl::Key::Backspace:
            if (const auto selected = _editor->selected(); selected && !key->repeat) [self remove:*selected];
            break;
        case jl::Key::Return:
        case jl::Key::Escape:
            if (void (^end)(void) = _onEnd; !key->repeat) end();  // this view may be gone then
            break;
        case jl::Key::Tab:
            if (key->modifiers & jl::ModShift) [self.window selectPreviousKeyView:self];
            else [self.window selectNextKeyView:self];
            break;
        default: break;  // not up to the host, which may play or stop
    }
}

- (void)arrow:(int)direction modifiers:(unsigned)modifiers {
    if (modifiers == 0) {
        [self selectNext:direction];
    } else if (const auto selected = _editor->selected(); selected && modifiers == jl::ModAlt) {
        [self step:*selected by:direction];
    }
}

// Before foobar2000's Edit menu, whose Undo is that of the playlists
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.window.firstResponder == self && PlaybackControlsUndoByKey(event, *_editor)) return YES;
    return [super performKeyEquivalent:event];
}

- (BOOL)becomeFirstResponder {
    self.needsDisplay = YES;
    return YES;
}

- (BOOL)resignFirstResponder {
    self.needsDisplay = YES;
    return YES;
}

#pragma mark - Accessibility

- (BOOL)isAccessibilityElement {
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityGroupRole;
}

- (NSString *)accessibilityLabel {
    return @"Customize Controls";
}

- (NSArray *)accessibilityChildren {
    NSMutableArray *children = [NSMutableArray array];
    for (const auto &[item, element] : _elements) [children addObject:element];
    return children;
}

- (id)accessibilityFocusedUIElement {
    const auto selected = _editor->selected();
    const auto element = selected ? _elements.find(*selected) : _elements.end();
    return element == _elements.end() ? self : element->second;
}

- (id)accessibilityHitTest:(NSPoint)screenPoint {
    const NSPoint inWindow = [self.window convertPointFromScreen:screenPoint];
    const auto item = [self itemAt:[self convertPoint:inWindow fromView:nil]];
    const auto element = item ? _elements.find(*item) : _elements.end();
    return element == _elements.end() ? self : element->second;
}

#pragma mark - Drawing

static NSBezierPath *roundedPath(const jl::Rect &rect, double inset, bool dashed) {
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:jl::cg(rect.inset(inset, inset)) xRadius:kRadius yRadius:kRadius];
    const CGFloat dashes[] = {3, 2};
    if (dashed) [path setLineDash:dashes count:2 phase:0];
    return path;
}

// An empty zone that has no place of its own. A drop goes there all the same, and shows its line.
- (BOOL)liesOverItems:(const jl::Rect &)zone {
    return std::ranges::any_of(_places.items, [&](const Placed &p) {
        const jl::Rect around = zone.inset(-1, -1);  // of its own items, whose edges are rounded
        return jl::intersects(p.frame, zone) && !NSContainsRect(jl::cg(around), jl::cg(p.frame));
    });
}

- (void)drawRect:(NSRect)dirtyRect {
    NSColor *accent = NSColor.controlAccentColor;
    const bool dragging = _dragged || _newOne;
    [NSColor.tertiaryLabelColor setStroke];
    for (const auto &row : _places.zones) {
        for (const jl::Rect &zone : row) {
            if (!zone.empty() && ![self liesOverItems:zone]) [roundedPath(zone, 0.5, true) stroke];
        }
    }
    for (const jl::Rect &block : {_places.lead, _places.trail}) {
        const bool strip = block.w <= std::max(kBlockTargetWidth, kMarginX);  // an empty one, there only for a drop
        if (block.empty() || (strip && !dragging)) continue;
        if (dragging) {
            [[accent colorWithAlphaComponent:0.25] setFill];
            [roundedPath(block, 0, false) fill];
        }
        [roundedPath(block, 0.5, true) stroke];
    }

    [NSColor.secondaryLabelColor setStroke];
    std::vector<ItemId> groups;
    eachItem(_editor->now(), [&](const Item &item) { if (item.type == ItemType::Group) groups.push_back(item.id); });
    for (const Placed &placed : _places.items) {
        const bool isGroup = std::ranges::find(groups, placed.id) != groups.end();
        [roundedPath([self handleOf:placed.frame], isGroup ? -1.5 : 0.5, isGroup) stroke];
    }

    if (const jl::Rect *selected = _editor->selected() ? [self frameOf:*_editor->selected()] : nullptr) {
        NSColor *colour = self.window.firstResponder == self ? accent : NSColor.secondaryLabelColor;
        NSBezierPath *path = roundedPath([self handleOf:*selected], 1, false);
        path.lineWidth = 2;
        [colour setStroke];
        [path stroke];
        [[colour colorWithAlphaComponent:0.15] setFill];
        [path fill];
    }
    [self drawTarget:accent];
}

- (void)drawTarget:(NSColor *)accent {
    if (const jl::Rect *onto = _target.onto ? [self frameOf:*_target.onto] : nullptr) {
        [[accent colorWithAlphaComponent:0.4] setFill];
        [roundedPath(*onto, 0, false) fill];
    }
    if (!_target.place) return;
    [accent setFill];
    NSRectFill(jl::cg(_target.place->line));
    if (_target.place->zone < Zone::Lead) return;

    NSDictionary *look = @{NSFontAttributeName : [NSFont systemFontOfSize:10], NSForegroundColorAttributeName : NSColor.labelColor};
    NSString *const text = @"Beside all rows";
    const NSSize size = [text sizeWithAttributes:look];
    const jl::Rect &line = _target.place->line;
    const double x = _target.place->zone == Zone::Lead ? line.right() + 4 : line.x - size.width - 10;
    const NSRect label = NSMakeRect(x, NSMidY(self.bounds) - size.height / 2 - 1, size.width + 6, size.height + 2);
    [NSColor.windowBackgroundColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:label xRadius:3 yRadius:3] fill];
    [text drawAtPoint:NSMakePoint(NSMinX(label) + 3, NSMinY(label) + 1) withAttributes:look];
}

@end
