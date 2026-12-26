//
//  PreferencesPageTests.mm
//  foo_jl_playback_controls_ext
//
//  The preferences page with a preview, beside panels that live: what is chosen
//  or edited there reaches them, and only one of them all is edited at a time.
//
// TEST_DEPS: src/UI/PlaybackControlsPreferences.mm src/UI/PlaybackControlsCustomizePanel.mm src/UI/PlaybackControlsDialogs.mm src/UI/PlaybackControlsPalette.mm src/UI/PlaybackControlsPickers.mm src/UI/PlaybackControlsPanelView.mm src/UI/PlaybackControlsEditOverlay.mm src/UI/PlaybackControlsItemViews.mm src/UI/PlaybackControlsSlider.mm src/UI/PlaybackPlayButton.mm src/UI/TrackInfoView.mm src/UI/VolumeSliderView.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacImages.mm ../../shared/mac/MacPrompts.mm
// TEST_LIBS: -framework Cocoa -framework ImageIO -framework QuartzCore -DJL_OBJC_PREFIX=playback_controls_tests

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "../src/UI/PlaybackControlsCustomizePanel.h"
#import "../src/UI/PlaybackControlsEditOverlay.h"
#import "../src/UI/PlaybackControlsPalette.h"
#import "../src/UI/PlaybackControlsPanelView.h"
#import "../src/UI/PlaybackControlsPreferences.h"
#include "Bridge.h"
#include "Dragging.h"
#include "TestHarness.h"
#include "playback_controls/ControlsPreferences.h"
#include "playback_controls/Customize.h"
#include "playback_controls/tests/ControlsFakes.h"

using namespace jl::playback_controls;
using jl::playback_controls::fakes::ModelSetup;

static NSButton *g_info = nil;
extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView *, NSButton *info) { g_info = info; }
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

struct Prompts final : jl::Prompts {
    std::vector<jl::Prompt> asked;
    int answer = -1;  // none
    void ask(jl::Prompt p, std::function<void(int)> onMain) override {
        asked.push_back(std::move(p));
        if (answer >= 0 && onMain) onMain(answer);
    }
};

// What the sheet for a name gets, and what is typed there
static NSString *g_offered = nil, *g_typed = nil;

static __weak PlaybackControlsPreferences *g_last = nil;

@interface PlaybackControlsEditOverlay (Tests)
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)operation;
@end

template <class View> static void collect(NSView *root, std::vector<View *> &all) {
    for (NSView *view in root.subviews) {
        if ([view isKindOfClass:[View class]]) all.push_back((View *)view);
        collect(view, all);
    }
}

struct Page {
    ModelSetup &s;
    std::shared_ptr<Prompts> prompts = std::make_shared<Prompts>();
    PlaybackControlsPreferences *controller;
    NSWindow *window;

    explicit Page(ModelSetup &setup, BOOL shell = YES) : s(setup) {
        const PanelShared shared{s.store, std::make_shared<fakes::Lines>(s.calls), s.updates, s.memory, s.selectors, s.commands, s.settings};
        controller = [[PlaybackControlsPreferences alloc] initWithShared:shared player:std::make_unique<fakes::FakePlayer>(s.calls) shellInstalled:shell];
        g_last = controller;
        [controller setPrompts:prompts];
        window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 660, 500) styleMask:NSWindowStyleMaskBorderless
                                               backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        controller.view.frame = window.contentView.bounds;
        [window.contentView addSubview:controller.view];
        [controller viewWillAppear];
        layOut();
    }
    ~Page() { [controller viewDidDisappear]; }
    void layOut() { [window.contentView layoutSubtreeIfNeeded]; }
    template <class View> std::vector<View *> all() const {
        std::vector<View *> found;
        collect<View>(controller.view, found);
        return found;
    }
    NSPopUpButton *popup(NSString *label) const {
        for (NSPopUpButton *popup : all<NSPopUpButton>()) if ([popup.accessibilityLabel isEqual:label]) return popup;
        return nil;
    }
    NSButton *button(NSString *title) const {
        for (NSButton *button : all<NSButton>()) {
            if (![button isKindOfClass:NSPopUpButton.class] && [button.title isEqual:title]) return button;
        }
        return nil;
    }
    void choose(NSString *label, NSString *title) const {
        NSPopUpButton *popup = this->popup(label);
        CHECK([popup itemWithTitle:title] != nil, title.UTF8String);
        [popup selectItemWithTitle:title];
        [NSApp sendAction:popup.action to:popup.target from:popup];
    }
    void click(NSString *title) const {
        CHECK(button(title).enabled && !button(title).hidden, title.UTF8String);
        [button(title) performClick:nil];
    }
    NSString *chosen(NSString *label = @"Arrangement") const { return popup(label).titleOfSelectedItem; }
    PlaybackControlsPanelView *preview() const { return all<PlaybackControlsPanelView>().at(0); }
    PlaybackControlsPaletteView *palette() const {
        const auto found = all<PlaybackControlsPaletteView>();
        return found.empty() ? nil : found[0];
    }
    PlaybackControlsEditOverlay *overlay() const {
        NSView *top = preview().subviews.lastObject;
        return [top isKindOfClass:PlaybackControlsEditOverlay.class] ? (PlaybackControlsEditOverlay *)top : nil;
    }
    ArrangementEditor &editor() const { return const_cast<ArrangementEditor &>(overlay().editor); }
    BOOL says(const char *text) const {
        for (NSTextField *label : all<NSTextField>()) if (!label.hidden && [label.stringValue isEqual:@(text)]) return YES;
        return NO;
    }
    void width(double points) const {
        for (NSSlider *slider : all<NSSlider>()) {
            if (![slider.accessibilityLabel isEqual:@"Preview width"]) continue;
            slider.doubleValue = points;
            [NSApp sendAction:slider.action to:slider.target from:slider];
        }
    }
};

struct Panel {
    PlaybackControlsPanelDisplay display;
    std::unique_ptr<PanelModel> model;
    PlaybackControlsPanelView *view;
    explicit Panel(ModelSetup &s, const jl::HostParameters &parameters = {}) {
        model = s.panel(parameters, display);
        view = [[PlaybackControlsPanelView alloc] initWithModel:*model memory:s.memory];
        display.view = view;
    }
    ~Panel() { [view clearModel]; }
    std::string id() const { return model->arrangement().id; }
};

#pragma mark -

static void checkLoads(ModelSetup &s) {
    g_context = "loads";
    Panel bar(s, fakes::kBar);
    g_info = nil;
    Page page(s);
    CHECK(g_info && g_info.bezelStyle == NSBezelStyleHelpButton && [g_info isDescendantOf:page.controller.view], "the ? and the download button");
    CHECK([page.controller respondsToSelector:NSSelectorFromString(@"preferencesTitle")], "a title");
    CHECK_FLOAT_EQ(NSWidth(((NSScrollView *)page.controller.view).documentView.frame), 660, "the page's width");
    CHECK([page.chosen() isEqual:@"Player Bar"], "what the bar uses");
    CHECK(page.overlay() && page.palette() && page.button(@"Undo") && !page.button(@"Done"), "it can be edited at once");
    CHECK(page.window.firstResponder != page.overlay(), "and leaves the keys where they are");
    CHECK_FLOAT_EQ(NSWidth(page.preview().frame), 320, "as wide as the bar");
    CHECK_FLOAT_EQ(NSHeight(page.preview().frame), 60, "and as high");
    CHECK([page.chosen(@"Layout panels") isEqual:@"Classic"] && [page.chosen(@"JL Shell: top band") isEqual:@"Player Bar"], "who uses what");
    CHECK(!page.popup(@"JL Shell: pane"), "no panel was there");
    Panel pane(s, {{"jl_host", "shell"}, {"jl_slot", "pane"}});
    [page.controller viewWillAppear];
    CHECK([page.chosen(@"JL Shell: pane") isEqual:@"Classic"], "now one is");

    // Nothing lies over something else in a card.
    page.layOut();
    std::vector<NSView *> parts;
    for (NSView *view in ((NSScrollView *)page.controller.view).documentView.subviews) {
        if (!view.hidden && ![view isKindOfClass:NSBox.class]) parts.push_back(view);
    }
    for (std::size_t i = 0; i < parts.size(); i++) {
        for (std::size_t j = 0; j < i; j++) {
            const NSRect both = NSIntersectionRect([parts[i] alignmentRectForFrame:parts[i].frame], [parts[j] alignmentRectForFrame:parts[j].frame]);
            NSString *const what = [NSString stringWithFormat:@"%@ over %@", parts[i], parts[j]];
            CHECK(NSWidth(both) < 1 || NSHeight(both) < 1, what.UTF8String);
        }
    }
    CHECK(!Page(s, NO).popup(@"JL Shell: player bar"), "without JL Shell");
}

static void checkUses(ModelSetup &s) {
    g_context = "uses";
    Panel panel(s), own(s, {{"instance_id", "a"}});
    Page page(s);
    page.choose(@"Layout panels", @"Compact");
    CHECK(panel.id() == kCompactId && own.id() == kClassicId, "a choice reaches a live panel, and only that");
    page.choose(@"Layout panel \"a\"", @"Everything");
    CHECK(own.id() == "builtin.full", "one with an id");
    CHECK([page.chosen() isEqual:@"Classic"], "the preview stays");
    CHECK(static_cast<bool>(s.store.choose({"main"}, kPlayerBarId)), "from the panel's menu");
    CHECK([page.chosen(@"Layout panels") isEqual:@"Player Bar"], "shows too");
    s.settings->setString("foo_jl_playback_controls.arrangement.newer", R"({"format":"jl.playback-controls.arrangement","version":2,"name":"Newer"})");
    [page.controller viewWillAppear];
    CHECK(![page.popup(@"Layout panels") itemWithTitle:@"Newer"].enabled, "what can't be shown can't be used");

    page.choose(@"Arrangement", @"Newer");
    CHECK(page.says(kUnreadable) && page.preview().hiddenOrHasHiddenAncestor && !page.palette(), "but it is told");
    CHECK(!page.button(@"Duplicate").enabled && !page.button(@"Rename...").enabled && page.button(@"Delete...").enabled, "it can only go");
    page.choose(@"Arrangement", @"Compact");
    CHECK(!page.says(kUnreadable) && !page.preview().hiddenOrHasHiddenAncestor && page.palette(), "another one");
}

static void checkEditing(ModelSetup &s) {
    g_context = "editing";
    Panel panel(s);
    Page page(s);
    CHECK([page.chosen() isEqual:@"Classic"] && !page.button(@"Rename...").enabled && !page.button(@"Delete...").enabled, "a built-in");
    page.click(@"Mute");
    CHECK([page.chosen() isEqual:@"Classic 2"] && page.overlay() && page.button(@"Rename...").enabled, "the first change copies it");
    CHECK(panel.id() == kClassicId, "which no panel uses yet");
    const std::string copy = s.store.list().back().id;
    page.choose(@"Layout panels", @"Classic 2");
    CHECK(panel.id() == copy, "now one does");
    const auto items = [&] {
        int count = 0;
        eachItem(panel.model->arrangement(), [&](const Item &) { count++; });
        return count;
    };
    const int before = items();
    page.click(@"Stop");
    CHECK_EQ(items(), before + 1, "and it follows each change");
    page.click(@"Undo");
    CHECK_EQ(items(), before, "also back");

    page.layOut();
    page.editor().select(1);
    [page.overlay() keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                                           characters:@"\e" charactersIgnoringModifiers:@"\e" isARepeat:NO keyCode:53]];
    CHECK(page.overlay() && !page.editor().selected() && page.editor().canUndo(), "Escape only selects nothing");

    [page.controller viewDidDisappear];
    CHECK(!PlaybackControlsPanelView.edited && !page.palette(), "not while the page is away");
    [page.controller viewWillAppear];
    CHECK(page.overlay() && [page.chosen() isEqual:@"Classic 2"], "and on");
}

static void checkOneAtATime(ModelSetup &s) {
    g_context = "one at a time";
    Panel panel(s);
    Page page(s);
    const auto customize = [&] { [panel.view beginEditing:std::make_shared<ArrangementEditor>(s.store, panel.id(), panel.model->key())]; };
    CHECK(!page.says(kEditedElsewhere), "the page has it");
    customize();
    CHECK(PlaybackControlsPanelView.edited == panel.view && !page.overlay() && !page.palette() && page.says(kEditedElsewhere), "a panel takes it");
    page.choose(@"Arrangement", @"Compact");
    CHECK(PlaybackControlsPanelView.edited == panel.view && page.says(kEditedElsewhere), "which goes on");
    page.click(@"Edit Here");
    CHECK(PlaybackControlsPanelView.edited == page.preview() && page.palette() && !page.says(kEditedElsewhere), "until it is wanted here");
    [page.controller viewDidDisappear];
    customize();
    [page.controller viewWillAppear];
    CHECK(PlaybackControlsPanelView.edited == panel.view && page.says(kEditedElsewhere), "to open the page doesn't end it");
    [panel.view endEditing];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    CHECK(PlaybackControlsPanelView.edited == page.preview() && !page.says(kEditedElsewhere), "when that is done the page goes on");
    customize();
    Panel other(s, {{"instance_id", "a"}});
    [other.view beginEditing:std::make_shared<ArrangementEditor>(s.store, other.id(), other.model->key())];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    CHECK(PlaybackControlsPanelView.edited == other.view && page.says(kEditedElsewhere), "but not between two panels");
}

static void checkTypingThenCustomize(ModelSetup &s) {
    g_context = "typing, then customize";
    Arrangement a;
    a.id = a.name = "mine";
    a.rows.push_back({.zones = {{std::vector<Item>{Item(ItemType::Volume), Item(ItemType::Mute)}}}});
    CHECK(static_cast<bool>(s.store.save(a)) && static_cast<bool>(s.store.choose({"main"}, "mine")), "stored");
    Panel panel(s);
    Page page(s);
    page.choose(@"Arrangement", @"mine");
    page.editor().select(page.editor().now().rows.at(0).zones[0].at(0).id);
    NSTextField *width = nil;
    for (NSTextField *field : page.all<NSTextField>()) if ([field.accessibilityLabel isEqual:@"Width"]) width = field;
    CHECK(width && [page.window makeFirstResponder:width], "it takes the keys");
    NSText *typed = width.currentEditor;
    [typed selectAll:nil];
    [(NSTextView *)typed insertText:@"150" replacementRange:typed.selectedRange];

    [PlaybackControlsCustomizePanel customize:panel.view model:*panel.model];
    CHECK(PlaybackControlsPanelView.edited == panel.view && page.says(kEditedElsewhere), "the panel takes it");
    PlaybackControlsEditOverlay *overlay = (PlaybackControlsEditOverlay *)panel.view.subviews.lastObject;
    CHECK(static_cast<bool>(const_cast<ArrangementEditor &>(overlay.editor).add(Item(ItemType::Stop))), "a change there");
    const auto stored = s.store.find("mine");
    CHECK(stored && stored->rows.at(0).zones[0].size() == 3, "is stored");
    CHECK_FLOAT_EQ(stored->rows.at(0).zones[0].at(0).width, 150, "with what was typed on the page");
    [panel.view endEditing];
}

static void checkNames(ModelSetup &s) {
    g_context = "names";
    Panel panel(s);
    Page page(s);
    page.click(@"Duplicate");
    page.click(@"Duplicate");
    CHECK([page.chosen() isEqual:@"Classic 2 2"] && page.overlay(), page.chosen().UTF8String);
    const std::string second = page.editor().id();
    g_typed = @"  Mine ";
    page.click(@"Rename...");
    CHECK([g_offered isEqual:@"Classic 2 2"] && [page.chosen() isEqual:@"Mine"] && page.editor().id() == second, "renamed");
    CHECK(page.says("Changes every panel that uses \"Mine\"."), "everywhere");
    g_typed = @"classic";
    page.click(@"Rename...");
    CHECK([page.chosen() isEqual:@"Mine"] && page.prompts->asked.back().message == "the name is taken", "a name that is there");
    g_typed = nil;
    page.click(@"Rename...");
    CHECK([page.chosen() isEqual:@"Mine"], "Cancel");

    page.choose(@"Layout panels", @"Mine");
    page.prompts->answer = 1;
    page.click(@"Delete...");
    CHECK(page.prompts->asked.back().title == "Delete \"Mine\"?" && panel.id() == second, "not without a yes");
    CHECK(page.prompts->asked.back().message == "These panels go back to their default:\nLayout panels", "whom it concerns");
    page.prompts->answer = kDelete;
    page.click(@"Delete...");
    CHECK(panel.id() == kClassicId && [page.chosen(@"Layout panels") isEqual:@"Classic"], "the panel has its default");
    CHECK([page.chosen() isEqual:@"Classic"] && page.overlay() && !s.store.find(second), "the page too");

    page.prompts->answer = kCopyLine;
    page.prompts->asked.clear();
    page.click(@(kCopyLayoutLine));
    CHECK(page.prompts->asked.size() == 1 && page.prompts->asked[0].message.ends_with("playback_controls instance_id=controls-2"), "the line");
}

static void checkSize(ModelSetup &s) {
    g_context = "size";
    Page page(s);
    page.choose(@"Preview height", @"Top band (120)");
    CHECK_FLOAT_EQ(NSHeight(page.preview().frame), 120, "height");
    NSScrollView *scroll = page.preview().enclosingScrollView;
    CHECK(NSWidth(scroll.documentView.frame) <= NSWidth(scroll.contentView.bounds), "nothing to scroll");
    page.width(900);
    page.layOut();
    CHECK_FLOAT_EQ(NSWidth(page.preview().frame), 900, "full size");
    CHECK(NSWidth(scroll.documentView.frame) > NSWidth(scroll.contentView.bounds), "so it scrolls");

    Dragging *info = [[Dragging alloc] init];
    info.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [info.draggingPasteboard setString:jl::ns(page.editor().session().text(false)) forType:PlaybackControlsItemPasteboardType];
    [info.draggingPasteboard setString:jl::ns(textOf(Item(ItemType::Stop))) forType:PlaybackControlsNewItemPasteboardType];
    const auto dragAt = [&](CGFloat fromLeft) {
        const NSRect visible = page.overlay().visibleRect;
        info.draggingLocation = [page.overlay() convertPoint:NSMakePoint(NSMinX(visible) + fromLeft, 60) toView:nil];
        CHECK_EQ([page.overlay() draggingUpdated:info], NSDragOperationCopy, "it can be dropped");
        return NSMinX(scroll.contentView.bounds);
    };
    const CGFloat start = NSMinX(scroll.contentView.bounds);
    CHECK_FLOAT_EQ(dragAt(200), start, "not in the middle");
    const CGFloat right = dragAt(NSWidth(page.overlay().visibleRect) - 5);
    CHECK(right > start, "a drag near the right end scrolls");
    for (int i = 0; i < 100; i++) dragAt(NSWidth(page.overlay().visibleRect) - 5);
    CHECK_FLOAT_EQ(NSMaxX(page.overlay().visibleRect), 900, "to its end");
    const CGFloat end = NSMinX(scroll.contentView.bounds);
    CHECK(dragAt(5) < end, "and near the left end back");
    [info.draggingPasteboard releaseGlobally];

    // An item let go of beside what shows of the preview, though its hidden part would be there
    [scroll.contentView scrollToPoint:NSZeroPoint];
    const Placed first = page.preview().places.items.front();
    const NSPoint at = [page.overlay() convertPoint:NSMakePoint(first.frame.centre().x, first.frame.centre().y) toView:nil];
    const auto mouse = [&](NSEventType type, CGFloat x) {
        return [NSEvent mouseEventWithType:type location:NSMakePoint(x, at.y) modifierFlags:0 timestamp:0 windowNumber:page.window.windowNumber
                                   context:nil eventNumber:0 clickCount:1 pressure:1];
    };
    [page.overlay() mouseDown:mouse(NSEventTypeLeftMouseDown, at.x)];
    [page.overlay() mouseDragged:mouse(NSEventTypeLeftMouseDragged, at.x + 20)];
    const NSRect shown = [page.overlay() convertRect:page.overlay().visibleRect toView:nil];
    [page.overlay() draggingSession:(NSDraggingSession *_Nonnull)nil endedAtPoint:[page.window convertPointToScreen:NSMakePoint(NSMaxX(shown) + 25, at.y)]
                          operation:NSDragOperationNone];
    CHECK(page.editor().canUndo(), "is removed");
}

static void checkSwitches(ModelSetup &s) {
    g_context = "switches";
    Panel panel(s);
    Page page(s);
    NSButton *scroll = page.button(@"Change the volume by scrolling over it"), *hold = page.button(@"Hold the mouse on an empty spot to customize");
    CHECK(scroll.state == NSControlStateValueOn && hold.state == NSControlStateValueOn, "on by default");
    page.click(scroll.title);
    CHECK(!panel.model->turnsByWheel() && panel.model->customizesByHolding(), "off at once");
    page.click(hold.title);
    CHECK(!panel.model->customizesByHolding(), "and the other");
    CHECK(Page(s).button(hold.title).state == NSControlStateValueOff, "kept");
}

static void run(void (*check)(ModelSetup &s)) {
    ModelSetup s;  // has to outlive the pages
    @autoreleasepool {
        check(s);
    }
    CHECK(!g_last && !PlaybackControlsPanelView.edited, "it goes");
}

static void checkSliderColour(ModelSetup &s) {
    g_context = "slider colour";
    Panel panel(s);
    Page page(s);
    [panel.view layoutSubtreeIfNeeded];
    std::vector<NSSlider *> sliders;
    collect<NSSlider>(panel.view, sliders);
    CHECK(!sliders.empty() && !sliders[0].trackFillColor, "the system's accent at first");
    NSColorWell *well = page.all<NSColorWell>().at(0);
    CHECK(well.hidden, "no colour to choose");
    page.choose(@"Color of the sliders", @"Grey");
    CHECK([sliders[0].trackFillColor isEqual:NSColor.secondaryLabelColor], "a live panel follows");
    page.choose(@"Color of the sliders", @"Own color");
    CHECK(!well.hidden && [sliders[0].trackFillColor isEqual:well.color], "the well has what shows");
    NSColor *green = [NSColor colorWithDisplayP3Red:0 green:1 blue:0 alpha:1];
    well.color = green;
    [NSApp sendAction:well.action to:well.target from:well];
    CHECK([sliders[0].trackFillColor isEqual:green], "and one picked there reaches the panel");
    page.choose(@"Color of the sliders", @"System accent");
    CHECK(well.hidden && !sliders[0].trackFillColor, "back");
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Method sheet = class_getInstanceMethod(NSAlert.class, @selector(beginSheetModalForWindow:completionHandler:));
        method_setImplementation(sheet, imp_implementationWithBlock(^(NSAlert *alert, NSWindow *window, void (^ended)(NSModalResponse)) {
            NSTextField *field = (NSTextField *)alert.accessoryView;
            g_offered = field.stringValue;
            if (g_typed) field.stringValue = g_typed;
            ended(g_typed ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn);
        }));
        // Nothing comes on screen.
        Method front = class_getInstanceMethod(PlaybackControlsCustomizePanel.class, @selector(orderFront:));
        class_replaceMethod(PlaybackControlsCustomizePanel.class, @selector(orderFront:),
                            imp_implementationWithBlock(^(PlaybackControlsCustomizePanel *panel, id sender) {}), method_getTypeEncoding(front));
        // A real drag needs the real mouse.
        Method drag = class_getInstanceMethod(PlaybackControlsEditOverlay.class, @selector(beginDraggingSessionWithItems:event:source:));
        class_replaceMethod(PlaybackControlsEditOverlay.class, @selector(beginDraggingSessionWithItems:event:source:),
                            imp_implementationWithBlock(^NSDraggingSession *(NSView *view, NSArray *items, NSEvent *event, id source) { return nil; }),
                            method_getTypeEncoding(drag));
        run(checkLoads);
        run(checkUses);
        run(checkEditing);
        run(checkOneAtATime);
        run(checkTypingThenCustomize);
        run(checkNames);
        run(checkSize);
        run(checkSwitches);
        run(checkSliderColour);
    }
    TEST_MAIN_END();
}
