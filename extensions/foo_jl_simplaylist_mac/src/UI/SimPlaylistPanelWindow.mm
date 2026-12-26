//
//  SimPlaylistPanelWindow.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistPanelWindow.h"
#import "../Core/ConfigHelper.h"
#include "../Core/OpenPathTimers.h"
#import "../Integration/DragSourceBuilder.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "SimPlaylistDragItem.h"
#import "SimPlaylistFindBar.h"
#import "SimPlaylistHeaderBar.h"
#import "SimPlaylistMenuSearch.h"
#import "SimPlaylistPanelMenu.h"
#import "SimPlaylistStatusPopover.h"
#import "SimPlaylistTagField.h"
#import "SimPlaylistViewDrawing.h"
#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/mac/Services.h"
#include "simplaylist/fb2k/DragTracks.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <utility>

using jl::ns, jl::str;
using namespace jl::simplaylist;

// What AppKit tells of the window's own views. One each, which never outlives the window's care of it.
@interface SimPlaylistPanelHears : NSObject <NSTextFieldDelegate, SimPlaylistStatusPopoverDelegate>
@property (nonatomic, assign, nullable) simplaylist::PanelWindow *window;
@end

@implementation SimPlaylistPanelHears

- (void)rootFrameChanged:(NSNotification *)note {
    if (_window) _window->sizesMayHaveChanged();
}

- (void)clipFrameChanged:(NSNotification *)note {
    if (_window) _window->sizesMayHaveChanged();
}

- (void)clipBoundsChanged:(NSNotification *)note {
    if (_window) _window->clipMoved();
}

- (void)scrollerStyleChanged:(NSNotification *)note {
    if (_window) _window->sizesMayHaveChanged();
}

- (void)liveScrollStarts:(NSNotification *)note {
    if (_window) _window->holdChanged(true);
}

- (void)liveScrollEnds:(NSNotification *)note {
    if (_window) _window->holdChanged(false);
}

- (void)displayOptionsChanged:(NSNotification *)note {
    if (_window) _window->displayOptionsChanged();
}

- (void)statusPopoverDidClose:(SimPlaylistStatusPopover *)popover {
    if (_window) _window->statusListDidClose();
}

- (void)controlTextDidEndEditing:(NSNotification *)note {
    if (_window && note.object == _window->tagField()) _window->tagFieldEnds(TagFieldEnd::Left);
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (!_window || control != _window->tagField()) return NO;
    if (command == @selector(insertNewline:) || command == @selector(cancelOperation:)) {
        _window->tagFieldEnds(command == @selector(insertNewline:) ? TagFieldEnd::Return : TagFieldEnd::Escape);
        return YES;
    }
    // Tab goes nowhere, and Option and Control put no line break or tab into a tag.
    return command == @selector(insertTab:) || command == @selector(insertBacktab:) ||
           command == @selector(insertTabIgnoringFieldEditor:) || command == @selector(insertNewlineIgnoringFieldEditor:) ||
           command == @selector(insertLineBreak:);
}

@end

// Its subviews go where the controller says, after its new size is known.
@interface SimPlaylistPanelRoot : NSView
@end
@implementation SimPlaylistPanelRoot
- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
}
@end

namespace simplaylist {

namespace {

constexpr NSEventMask kPresses = NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown;

std::optional<InputSeen> seenIn(NSEvent *event) {
    switch (event.type) {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown: return InputSeen::Press;
        case NSEventTypeKeyDown: return InputSeen::Key;
        case NSEventTypeFlagsChanged: return InputSeen::Modifiers;
        default: return std::nullopt;
    }
}

}  // namespace

PanelWindow::PanelWindow(PanelAround a) : around(std::move(a)), m_fonts(jl::makeTextMeasurer()) {}

PanelWindow::~PanelWindow() { close(); }

NSView *PanelWindow::open(std::shared_ptr<PanelInput> input) {
    m_input = std::move(input);
    SimPlaylistPanelHears *hears = [[SimPlaylistPanelHears alloc] init];
    hears.window = this;
    m_hears = hears;

    m_root = [[SimPlaylistPanelRoot alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    m_root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    m_scroll = [[NSScrollView alloc] initWithFrame:m_root.bounds];
    m_scroll.hasVerticalScroller = YES;
    m_scroll.hasHorizontalScroller = YES;
    m_scroll.autohidesScrollers = YES;
    m_scroll.borderType = NSNoBorder;
    m_scroll.wantsLayer = YES;
    m_list = [[SimPlaylistPanelList alloc] initWithFrame:m_root.bounds];
    m_scroll.documentView = m_list;
    m_header = [[SimPlaylistPanelPart alloc] initWithPart:PanelPart::Header list:m_list];
    m_band = [[SimPlaylistPanelPart alloc] initWithPart:PanelPart::Band list:m_list];
    m_band.hidden = YES;
    m_pill = [[SimPlaylistPanelPart alloc] initWithPart:PanelPart::StatusPill list:m_list];
    for (NSView *view in @[m_header, m_band, m_scroll, m_pill]) [m_root addSubview:view];

    NSClipView *clip = m_scroll.contentView;
    clip.postsFrameChangedNotifications = YES;
    clip.postsBoundsChangedNotifications = YES;
    m_root.postsFrameChangedNotifications = YES;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:hears selector:@selector(rootFrameChanged:) name:NSViewFrameDidChangeNotification object:m_root];
    [center addObserver:hears selector:@selector(clipFrameChanged:) name:NSViewFrameDidChangeNotification object:clip];
    [center addObserver:hears selector:@selector(clipBoundsChanged:) name:NSViewBoundsDidChangeNotification object:clip];
    [center addObserver:hears selector:@selector(scrollerStyleChanged:) name:NSPreferredScrollerStyleDidChangeNotification object:nil];
    [center addObserver:hears selector:@selector(liveScrollStarts:) name:NSScrollViewWillStartLiveScrollNotification object:m_scroll];
    [center addObserver:hears selector:@selector(liveScrollEnds:) name:NSScrollViewDidEndLiveScrollNotification object:m_scroll];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:hears
                                                       selector:@selector(displayOptionsChanged:)
                                                           name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                                                         object:nil];

    m_told = sizes();
    m_open = true;
    for (SimPlaylistPanelPart *part in @[m_header, m_band, m_pill]) part.input = m_input;
    m_list.input = m_input;
    m_input->opened();
    lookChanged();
    return m_root;
}

void PanelWindow::close() {
    if (!m_open) return;
    m_open = false;
    watchInput(false);
    SimPlaylistPanelHears *hears = m_hears;
    hears.window = nullptr;
    [NSNotificationCenter.defaultCenter removeObserver:hears];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:hears];
    m_statusList.delegate = nil;
    [m_statusList close];
    m_tag.delegate = nil;
    [m_tag removeFromSuperview];
    m_tag = nil;
    m_list.input = nullptr;
    for (SimPlaylistPanelPart *part in @[m_header, m_band, m_pill]) part.input = nullptr;
    m_find.onTextChanged = nil;
    m_find.onStep = nil;
    m_find.onEscape = nil;
    m_find.onDone = nil;
    std::exchange(m_input, nullptr)->closed();
}

NSView *PanelWindow::viewOf(PanelPart part) const {
    if (part == PanelPart::List) return m_list;
    if (part == PanelPart::FindBar) return m_find;
    return this->part(part);
}

SimPlaylistPanelPart *PanelWindow::part(PanelPart part) const {
    switch (part) {
        case PanelPart::Header: return m_header;
        case PanelPart::Band: return m_band;
        case PanelPart::StatusPill: return m_pill;
        default: return nil;
    }
}

// MARK: - The system's side

void PanelWindow::sizesMayHaveChanged() {
    if (m_blur && !NSEqualRects(m_blur.frame, m_root.bounds)) m_blur.frame = m_root.bounds;
    if (!m_open || m_placing) return;
    const Sizes now = sizes();
    if (std::exchange(m_told, now) != now) m_input->resized();
}

void PanelWindow::clipMoved() {
    if (!m_open || m_placing) return;
    m_input->scrolled(jl::point(m_scroll.contentView.bounds.origin));
    SPL_ON_SCROLL(m_list);
}

void PanelWindow::holdChanged(bool held) {
    m_held = held;
    if (m_open) m_input->scrollHeldChanged(held);
}

void PanelWindow::tagFieldEnds(TagFieldEnd how) {
    if (!m_open) return;
    m_tagEnding = how == TagFieldEnd::Left;
    m_input->tagFieldEnded(how);
    m_tagEnding = false;
}

void PanelWindow::statusListDidClose() {
    if (!m_open) return;
    NSEvent *event = NSApp.currentEvent;
    m_input->statusListClosed(event.type == NSEventTypeLeftMouseDown ? std::optional<double>(event.timestamp) : std::nullopt);
}

void PanelWindow::displayOptionsChanged() {
    if (m_open) m_input->themeChanged();
}

// MARK: - Facts

jl::Size PanelWindow::panelSize() const { return jl::size(m_root.bounds.size); }
jl::Size PanelWindow::listSize() const { return jl::size(m_scroll.contentView.bounds.size); }

double PanelWindow::scale() const {
    if (around.scale) return *around.scale;
    if (NSWindow *window = m_root.window) {
        m_screenScale.reset();
        return window.backingScaleFactor;
    }
    // Once while there is no window: a panel that opens asks many times, and the main screen is slow to say.
    if (!m_screenScale) m_screenScale = NSScreen.mainScreen ? NSScreen.mainScreen.backingScaleFactor : 1;
    return *m_screenScale;
}

double PanelWindow::screenHeight() const { return NSHeight(NSScreen.mainScreen.frame); }

PanelScene PanelWindow::scene() const {
    NSWindow *window = m_root.window;
    return {.inWindow = window != nil,
            .window = (__bridge const void *)window,
            .windowShown = window.isVisible == YES,
            .windowMinimised = window.isMiniaturized == YES,
            .windowActive = window.isKeyWindow == YES,
            .hidden = m_root.isHiddenOrHasHiddenAncestor == YES,
            .hasArea = viewHasVisibleArea(m_root)};
}

bool PanelWindow::listFocused() const { return m_root.window && m_root.window.firstResponder == m_list; }
bool PanelWindow::reducesTransparency() const { return fb2k_ui::shouldReduceTransparency(); }
jl::TextMeasurer &PanelWindow::measurer() { return *m_fonts; }
jl::Size PanelWindow::sortMark(bool descending) const { return jl::size(SimPlaylistSortChevron(descending).size); }
double PanelWindow::findBarHeight() const { return SimPlaylistFindBar.preferredHeight; }

double PanelWindow::overlayBars() const {
    return m_scroll.scrollerStyle == NSScrollerStyleOverlay
               ? [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleOverlay]
               : 0;
}

// A live scroll is a gesture's too: only one with the button down holds the bar.
bool PanelWindow::scrollHeld() const {
    return around.knobHeld.value_or(m_held && (NSEvent.pressedMouseButtons & 1) != 0 && m_root.window != nil);
}
void PanelWindow::endScrollHold() { m_held = false; }

std::optional<jl::Point> PanelWindow::mouse() const {
    NSWindow *window = m_root.window;
    if (!window) return std::nullopt;
    const NSPoint at = [m_list convertPoint:window.mouseLocationOutsideOfEventStream fromView:nil];
    const NSPoint corner = m_scroll.contentView.bounds.origin;
    return jl::Point{at.x - corner.x, at.y - corner.y};
}

bool PanelWindow::isAt(jl::Point at) const {
    NSView *content = m_root.window.contentView;
    if (!content) return true;
    const NSPoint inWindow = [m_list convertPoint:[m_list documentPoint:at] toView:nil];
    NSView *hit = [content hitTest:[content.superview convertPoint:inWindow fromView:nil]];
    return hit == m_list || [hit isDescendantOf:m_list];
}

double PanelWindow::doubleClickTime() const { return NSEvent.doubleClickInterval; }
bool PanelWindow::buttonsDown() const { return NSEvent.pressedMouseButtons != 0; }

bool PanelWindow::inputQueued() const {
    return [NSApp nextEventMatchingMask:kPresses | NSEventMaskKeyDown
                              untilDate:NSDate.distantPast
                                 inMode:NSDefaultRunLoopMode
                                dequeue:NO] != nil;
}

void PanelWindow::watchInput(bool on) {
    if (on == (m_monitor != nil)) return;
    if (on) {
        __weak SimPlaylistPanelHears *weakHears = m_hears;
        m_monitor = [NSEvent addLocalMonitorForEventsMatchingMask:kPresses | NSEventMaskKeyDown | NSEventMaskFlagsChanged
                                                          handler:^NSEvent *_Nullable(NSEvent *event) {
            // Read anew: what the controller does with it can close the panel.
            if (PanelWindow *window = weakHears.window) {
                const std::shared_ptr<PanelInput> input = window->m_input;
                window->m_inMonitor = true;
                if (const auto what = seenIn(event)) input->sawInput(*what, jl::modifiers(event.modifierFlags));
                if (PanelWindow *still = weakHears.window) still->m_inMonitor = false;
            }
            return event;
        }];
        return;
    }
    id monitor = std::exchange(m_monitor, nil);
    if (!m_inMonitor) {
        [NSEvent removeMonitor:monitor];
        return;
    }
    // Not from inside its own block.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSEvent removeMonitor:monitor];
    });
}

// MARK: - Where the parts are

// The root isn't flipped, the controller's points are.
void PanelWindow::put(NSView *view, const jl::Rect &frame) {
    const NSRect next = NSMakeRect(frame.x, NSHeight(m_root.bounds) - frame.y - frame.h, frame.w, frame.h);
    if (!NSEqualRects(next, view.frame)) view.frame = next;
}

void PanelWindow::showFindBar(bool shown) {
    if (shown == (m_find != nil)) return;
    if (!shown) {
        SimPlaylistFindBar *bar = std::exchange(m_find, nil);
        bar.onTextChanged = nil;
        [bar removeFromSuperview];
        return;
    }
    m_find = [[SimPlaylistFindBar alloc] initWithFrame:NSZeroRect];
    __weak SimPlaylistPanelHears *weakHears = m_hears;
    const auto tell = [weakHears](void (^what)(PanelInput &)) {
        PanelWindow *window = weakHears.window;
        if (const std::shared_ptr<PanelInput> input = window ? window->m_input : nullptr) what(*input);
    };
    m_find.onTextChanged = ^(NSString *text) {
        tell(^(PanelInput &input) { input.findEdited(str(text)); });
    };
    m_find.onStep = ^(BOOL backward) {
        tell(^(PanelInput &input) { input.findStepped(backward); });
    };
    m_find.onEscape = ^{
        tell(^(PanelInput &input) { input.findClosed(true); });
    };
    m_find.onDone = ^{
        tell(^(PanelInput &input) { input.findClosed(false); });
    };
    m_find.text = ns(m_input->findBar().text);
    m_find.glassBackground = !m_input->look().background.fill;
    [m_root addSubview:m_find];
    redraw(PanelPart::FindBar);
}

void PanelWindow::place(const PanelFrames &frames) {
    // The clip's changes on the way are told once, when everything has its place.
    const bool outer = std::exchange(m_placing, true);
    showFindBar(frames.findBarShown);
    if (m_find) put(m_find, frames.findBar);
    put(m_band, frames.band);
    m_band.hidden = !frames.bandShown;
    if (frames.bandShown) [m_band renew];
    put(m_header, frames.header);
    m_header.hidden = !frames.headerShown;
    put(m_scroll, frames.list);
    m_placing = outer;
    sizesMayHaveChanged();
}

void PanelWindow::placePill(std::optional<jl::Rect> frame) {
    if (frame) put(m_pill, *frame);
    m_pill.hidden = !frame;
    [m_pill renew];
}

void PanelWindow::setDocument(jl::Size content, jl::Point offset) {
    const bool outer = std::exchange(m_placing, true);
    if (!NSEqualSizes(m_list.frame.size, jl::cg(content))) m_list.frame = NSMakeRect(0, 0, content.w, content.h);
    NSClipView *clip = m_scroll.contentView;
    if (!NSEqualPoints(clip.bounds.origin, jl::cg(offset))) [clip scrollToPoint:jl::cg(offset)];
    [m_scroll reflectScrolledClipView:clip];
    m_placing = outer;
    SPL_ON_SCROLL(m_list);
    sizesMayHaveChanged();
}

// MARK: - Drawing

void PanelWindow::redraw(PanelPart part) {
    if (part == PanelPart::FindBar) {
        const FindBarState state = m_input->findBar();
        m_find.status = ns(state.status);
        m_find.canStep = state.canStep;
    } else if (part == PanelPart::List) {
        [m_list setNeedsDisplay:YES];
    } else {
        [this->part(part) renew];
    }
}

void PanelWindow::redraw(PanelPart part, const jl::Rect &area) { [viewOf(part) setNeedsDisplayInRect:jl::cg(area)]; }

// The commit draws what was asked for meanwhile, when no other transaction is open.
void PanelWindow::showAtOnce(const std::function<void()> &change) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    change();
    [CATransaction commit];
}

void PanelWindow::drawNow() {
    [m_root.window displayIfNeeded];
    [CATransaction flush];
}

void PanelWindow::lookChanged() {
    if (!m_open) return;
    const PanelBackground background = m_input->look().background;
    m_list.fillsBackground = background.fill;
    fb2k_ui::configureScrollViewForGlass(m_scroll, !background.fill);
    m_find.glassBackground = !background.fill;
    if (background.ownBlur && !m_blur) {
        m_blur = (NSVisualEffectView *)fb2k_ui::createGlassContainer(m_root.bounds);
        [m_root addSubview:m_blur positioned:NSWindowBelow relativeTo:nil];
    } else if (!background.ownBlur && m_blur) {
        [m_blur removeFromSuperview];
        m_blur = nil;
    }
    for (const PanelPart part : {PanelPart::List, PanelPart::Header, PanelPart::Band, PanelPart::StatusPill}) redraw(part);
}

void PanelWindow::focus(PanelPart part) {
    if (part == PanelPart::FindBar) [m_find focusSelectingAll];
    else [m_root.window makeFirstResponder:viewOf(part)];
}

void PanelWindow::setCursor(PanelPart, jl::Cursor c) {
    NSCursor *cursor = NSCursor.arrowCursor;
    if (c == jl::Cursor::ResizeColumn) cursor = NSCursor.resizeLeftRightCursor;
    if (c == jl::Cursor::Hand) cursor = NSCursor.pointingHandCursor;
    if (c == jl::Cursor::ResizeBottomLeft || c == jl::Cursor::ResizeBottomRight) {
        cursor = NSCursor.resizeLeftRightCursor;
        if (@available(macOS 15.0, *)) {
            cursor = [NSCursor frameResizeCursorFromPosition:c == jl::Cursor::ResizeBottomLeft ? NSCursorFrameResizePositionBottomLeft
                                                                                              : NSCursorFrameResizePositionBottomRight
                                                inDirections:NSCursorFrameResizeDirectionsAll];
        }
    }
    [cursor set];
}

void PanelWindow::setToolTip(PanelPart part, std::string text, const jl::Rect &) { viewOf(part).toolTip = text.empty() ? nil : ns(text); }

// MARK: - The tag field

bool PanelWindow::openTagField(const TagFieldSpec &spec) {
    SimPlaylistTagField *field = [[SimPlaylistTagField alloc] initWithFrame:jl::cg(spec.frame)];
    field.font = jl::font(spec.font);
    field.alignment = drawing::alignmentOf(spec.align);
    field.bezeled = NO;
    field.bordered = NO;
    field.drawsBackground = YES;
    field.backgroundColor = NSColor.textBackgroundColor;
    field.textColor = NSColor.textColor;
    field.focusRingType = NSFocusRingTypeNone;
    field.editable = YES;
    field.selectable = YES;
    field.usesSingleLineMode = YES;
    field.lineBreakMode = NSLineBreakByClipping;
    field.cell.scrollable = YES;
    field.placeholderString = ns(spec.placeholder);
    field.stringValue = ns(spec.text);
    field.accessibilityLabel = ns(spec.spoken);
    field.delegate = m_hears;
    m_tag = field;
    [m_list addSubview:field];
    // It selects its text as it takes the focus. Asking it to again would end the editing it has begun.
    NSWindow *window = m_root.window;
    if (window && [window makeFirstResponder:field] && m_tag == field) return true;
    if (m_tag == field) m_tag = nil;
    field.delegate = nil;
    [field removeFromSuperview];
    return false;
}

void PanelWindow::moveTagField(const jl::Rect &frame) {
    if (!NSEqualRects(jl::cg(frame), m_tag.frame)) m_tag.frame = jl::cg(frame);
}

std::string PanelWindow::tagFieldText() const { return str([m_tag.currentEditor.string copy] ?: m_tag.stringValue); }

void PanelWindow::closeTagField(bool focusAtOnce) {
    SimPlaylistTagField *field = std::exchange(m_tag, nil);
    if (!field) return;
    field.delegate = nil;
    // Kept a turn: this can come from within its own editor's key handling, which still uses it.
    dispatch_async(dispatch_get_main_queue(), ^{
        (void)field;
    });
    if (m_tagEnding) {   // its editor's own end is on the stack
        dispatch_async(dispatch_get_main_queue(), ^{
            [field removeFromSuperview];
        });
        return;
    }
    NSWindow *window = m_root.window;
    const BOOL focused = field.hasFocus;
    if (focused && focusAtOnce) [window makeFirstResponder:m_list];
    [field removeFromSuperview];
    if (!focused || focusAtOnce) return;
    __weak SimPlaylistPanelList *weakList = m_list;
    dispatch_async(dispatch_get_main_queue(), ^{
        SimPlaylistPanelList *list = weakList;
        if (list.window && list.window == window && !list.isHiddenOrHasHiddenAncestor && window.firstResponder == window) {
            [window makeFirstResponder:list];
        }
    });
}

// MARK: - Menus, drags, questions

void PanelWindow::showMenu(PanelPart part, jl::Point at, PanelMenu menu) {
    NSView *view = viewOf(part);
    NSMenu *layout = nil;
    if (menu.layoutItems) {
        NSEvent *event = NSApp.currentEvent;
        for (NSView *above = m_root; event && above && !layout; above = above.superview) layout = [above menuForEvent:event];
    }
    const NSPoint local = part == PanelPart::List ? [m_list documentPoint:at] : jl::cg(at);
    const NSPoint screen = [view.window convertPointToScreen:[view convertPoint:local toView:nil]];
    SimPlaylistPanelMenu *made = [[SimPlaylistPanelMenu alloc] initWithMenu:std::move(menu) layoutMenu:layout];
#if SIMPLAYLIST_PROBE
    openMenu = made;
#endif
    if (around.showMenu) around.showMenu(made, screen);
    else [made showAtScreenPoint:screen];
}

SimPlaylistDragSource *PanelWindow::dragSource(const PanelDragContent &content) {
    NSMutableIndexSet *positions = [NSMutableIndexSet indexSet];
    for (const size_t position : content.positions) [positions addIndex:position];
    std::optional<std::vector<DragTrack>> tracks;
    if (content.captured) tracks = dragTracksOf(content.tracks);
    const bool notes = simplaylist_config::getConfigBool(simplaylist_config::kDebugRendering, false);
    return buildDragSource(positions, std::move(tracks), nil, (NSInteger)content.playlistIndex,
                           content.playlist.empty() ? nil : ns(content.playlist), content.positionsOfActive, notes);
}

bool PanelWindow::startDrag(PanelDragContent content) {
    m_list.dragMovesFiles = content.movesFiles;
    return [m_list beginDragOf:dragSource(content) count:content.positions.size()];
}

// The Mac's list has neither Copy nor Paste.
void PanelWindow::setClipboard(PanelDragContent) {}
std::unique_ptr<PanelDrop> PanelWindow::clipboard() { return nullptr; }

void PanelWindow::askText(TextPrompt prompt, std::function<void(std::optional<std::string>)> onMain) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = ns(prompt.title);
    alert.informativeText = ns(prompt.message);
    [alert addButtonWithTitle:ns(prompt.ok)];
    [alert addButtonWithTitle:ns(prompt.cancel)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
    field.stringValue = ns(prompt.text);
    alert.accessoryView = field;
    alert.window.initialFirstResponder = field;
    const bool taken = [alert runModal] == NSAlertFirstButtonReturn;
    onMain(taken ? std::optional(str(field.stringValue)) : std::nullopt);
}

// MARK: - The status list

SimPlaylistStatusPopover *PanelWindow::statusList() {
    if (!m_statusList) setStatusList([[SimPlaylistStatusPopover alloc] init]);
    return m_statusList;
}

void PanelWindow::setStatusList(SimPlaylistStatusPopover *list) {
    m_statusList.delegate = nil;
    m_statusList = list;
    m_statusList.delegate = m_hears;
}

void PanelWindow::showStatusList(std::vector<status::ListRow> rows) {
    if (rows.empty()) {
        [m_statusList close];
        return;
    }
    [statusList() setListRows:std::move(rows)];
    if (!m_statusList.shown && ![m_statusList showRelativeToView:m_pill]) m_input->statusListClosed(std::nullopt);
}

// MARK: - Around the panel

void PanelWindow::landed() {
    if (around.landed) around.landed();
}

void PanelWindow::beep() { NSBeep(); }

bool PanelWindow::toSearch(SearchMove move) {
    if (const std::optional<bool> taken = around.embeddedSearch ? around.embeddedSearch(move) : std::nullopt) return *taken;
    if (move == SearchMove::Field) return false;
    if (move == SearchMove::Back) {
        if (!backOwner(m_root.window)) return false;
        if (around.backToResults) around.backToResults();
        return true;
    }
    // Another source only of a search the user can see: the focus stays here.
    id<SimPlaylistSearchFieldOwner> owner = backOwner(m_root.window);
    return searchFieldOwnerShowsIn([owner searchFieldOwnerView], m_root.window) && [owner respondsToSelector:@selector(showSourceFromBrowser:)] &&
           [owner showSourceFromBrowser:move == SearchMove::PreviousSource ? -1 : 1];
}

bool PanelWindow::searchReachable(bool browserVisible) const { return anySearchReachable(browserVisible); }

bool PanelWindow::navigate(const BrowserLinks::Navigation &go, bool browserVisible) {
    id<SimPlaylistSearchFieldOwner> owner = navigationOwner(m_root, go.fromBrowserPanel, browserVisible);
    if (!owner) return false;
    [owner navigateTo:go];
    return true;
}

}  // namespace simplaylist
