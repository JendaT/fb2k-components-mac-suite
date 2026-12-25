//
//  SpectrogramViewTests.mm
//  foo_jl_spectrogram_mac
//
//  What the panel's view lays out, draws and answers, against the recorded
//  text (core/spectrogram/tests/fixtures: layout.txt, panel.txt, scale.txt; the script
//  is in PanelScript.h there). It is the real view; only the size of text is a
//  fixed rule here, so that no font of the system decides it, and the lines
//  and texts it draws are written down on their way.
//  Run with JL_RECORD=1 to write the files again.
//

// TEST_DEPS: ../../shared/mac/MacBridge.mm ../../shared/mac/MacCanvas.mm ../../shared/mac/MacText.mm

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include "spectrogram/tests/PanelScript.h"
#include "spectrogram/tests/Recorded.h"
#include "StubServices.h"

__asm__(".linker_option \"-framework\", \"Cocoa\"");
__asm__(".linker_option \"-framework\", \"QuartzCore\"");

namespace script = jl::spectrogram::script;

namespace {

jl::Colour colourOf(NSColor* color) {
    NSColor* c = [color colorUsingColorSpace:NSColorSpace.displayP3ColorSpace];
    return {{c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent}, jl::ColourSpace::DisplayP3};
}
jl::Rect rectOf(NSRect r) { return {r.origin.x, r.origin.y, r.size.width, r.size.height}; }

CGFloat fontSize(NSDictionary* attributes) { return [(NSFont*)attributes[NSFontAttributeName] pointSize]; }
NSSize fixedSize(NSUInteger length, CGFloat size) {
    const jl::Size s = script::textSize(length, size);
    return NSMakeSize(s.w, s.h);
}

} // namespace

// What the view draws is written down on its way to the screen.
#include "MacCanvas.h"
#include "spectrogram/tests/NotingCanvas.h"
struct NotingMacCanvas : jl::spectrogram::script::NotingCanvas {
    NotingMacCanvas(CGContextRef context, jl::MacCanvas::Y y) : NotingCanvas(&real_), real_(context, y) {}
    using Y = jl::MacCanvas::Y;
private:
    jl::MacCanvas real_;
};
namespace jl { using ::NotingMacCanvas; }

#define CACurrentMediaTime() (script::now)
#define MacCanvas NotingMacCanvas
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#include "../src/UI/SpectrogramView.mm"
#pragma clang diagnostic pop
#undef MacCanvas
#undef CACurrentMediaTime

@interface NSString (SpectrogramViewTests)
@end
@implementation NSString (SpectrogramViewTests)
- (NSSize)jlt_sizeWithAttributes:(NSDictionary*)attributes { return fixedSize(self.length, fontSize(attributes)); }
@end

// The view with a screen scale of its own.
@interface ScaledSpectrogramView : SpectrogramView
@property (nonatomic) CGFloat testScale;
@end
@implementation ScaledSpectrogramView
- (CGFloat)columnsPerPoint { return self.testScale; }
@end

@implementation SpectrogramView (Tests)
- (void)jlt_noteLayout { script::noteLayout(_panel.layout().plot, _panel.wantedRows(), _panel.layout().axis, _panel.layout().legend); }
- (void)jlt_noteTiles {
    const auto& tiles = _panel.strip().tiles();
    script::noteTiles(_panel.strip().columns(), tiles.size());
    CHECK_EQ(_layers.size(), tiles.size());
    CHECK_EQ(_plotView.layer.sublayers.count, tiles.size());
    for (size_t i = 0; i < std::min(_layers.size(), tiles.size()); ++i) {
        CHECK_EQ(_layers[i].id, tiles[i].id);
        CGImageRef image = (__bridge CGImageRef)_layers[i].layer.contents;
        NSData* pixels = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
        script::noteTile(tiles[i].start, rectOf(_layers[i].layer.frame), (int)CGImageGetWidth(image), (int)CGImageGetHeight(image),
                         {(const uint8_t*)pixels.bytes, pixels.length});
    }
}
@end

namespace { std::string g_answer; }

@interface NSView (SpectrogramViewTests)
@end
@implementation NSView (SpectrogramViewTests)
- (void)jlt_setNeedsDisplay:(BOOL)needed {
    if ([self isKindOfClass:SpectrogramOverlayView.class]) g_answer += " redraw";
    [self jlt_setNeedsDisplay:needed];
}
@end

@interface ScriptDelegate : NSObject <SpectrogramViewDelegate>
@end
@implementation ScriptDelegate
- (void)spectrogramViewRequestsContextMenu:(SpectrogramView*)view atPoint:(NSPoint)p { g_answer += " menu at " + script::brief(p.x) + " " + script::brief(p.y); }
- (void)spectrogramViewRequestsFullScreenToggle:(SpectrogramView*)view { g_answer += " full screen"; }
@end

namespace {

// For the script: the real view, without a window.
class ViewPanel {
public:
    explicit ViewPanel(const script::PanelSetup& s) {
        fb2k::configStore::get()->values = script::stored(s.settings);
        NSApplication.sharedApplication.appearance = [NSAppearance appearanceNamed:script::hostDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        view_ = [[ScaledSpectrogramView alloc] initWithFrame:NSMakeRect(0, 0, s.size.w, s.size.h)];
        view_.testScale = s.scale;
        view_.hostTransparent = s.transparent;
        view_.ignoresColourMode = s.ignoresColourMode;
        view_.delegate = delegate_;
        [view_ reloadSettings];
    }
    void layout() { [view_ jlt_noteLayout]; }
    void tiles() { [view_ jlt_noteTiles]; }
    void draw() {
        NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:16 pixelsHigh:16
            bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
            bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [view_ drawOverlay];
        [NSGraphicsContext restoreGraphicsState];
    }
    std::string colours() {
        [view_ updateLayer];
        CGColorRef background = view_.layer.backgroundColor, floor = view_.subviews[0].layer.backgroundColor;
        NSAppearanceName pinned = view_.appearance.name;
        return std::string("appearance ") + (pinned ? [pinned isEqual:NSAppearanceNameDarkAqua] ? "dark" : "light" : "inherited") + " background "
            + (background ? script::argb(colourOf([NSColor colorWithCGColor:background])) : "none") + " floor " + script::argb(colourOf([NSColor colorWithCGColor:floor]));
    }
    int rows() { return (int)[view_ plotRows]; }
    void append(const float* levels, int rows) { [view_ appendColumn:levels rows:rows]; }
    void flush(double phase) { [view_ flushWithPhase:phase]; }
    void clear() { [view_ clear]; }
    void resize(jl::Size s) { [view_ setFrameSize:NSMakeSize(s.w, s.h)]; }
    void store(const char* key, int64_t value) {
        fb2k::configStore::get()->values[std::string("foo_jl_spectrogram.") + key] = value;
        [view_ reloadSettings];
    }
    void fullScreen(bool on) { view_.fullScreen = on; }
    void scale(double x) {
        view_.testScale = x;
        [view_ viewDidChangeBackingProperties];
    }
    std::string press(jl::Point at, unsigned modifiers, int clicks) { return answer([&] { [view_ mouseDown:event(NSEventTypeLeftMouseDown, at, modifiers, clicks)]; }); }
    std::string drag(jl::Point at) { return answer([&] { [view_ mouseDragged:event(NSEventTypeLeftMouseDragged, at, 0, 1)]; }); }
    std::string release() { return answer([&] { [view_ mouseUp:event(NSEventTypeLeftMouseUp, {}, 0, 1)]; }); }

private:
    template <class Do> static std::string answer(Do what) {
        g_answer.clear();
        what();
        return g_answer;
    }
    static NSEvent* event(NSEventType type, jl::Point at, unsigned modifiers, int clicks) {
        const NSEventModifierFlags flags = (modifiers & jl::ModShift ? NSEventModifierFlagShift : 0) | (modifiers & jl::ModMacControl ? NSEventModifierFlagControl : 0);
        return [NSEvent mouseEventWithType:type location:NSMakePoint(at.x, at.y) modifierFlags:flags timestamp:0 windowNumber:0
                                   context:nil eventNumber:0 clickCount:clicks pressure:1];
    }
    ScriptDelegate* delegate_ = [ScriptDelegate new];
    ScaledSpectrogramView* view_;
};

void swap(Class type, SEL a, SEL b) {
    method_exchangeImplementations(class_getInstanceMethod(type, a), class_getInstanceMethod(type, b));
}
void prepare() {
    static const bool once = [] {
        swap(NSView.class, @selector(setNeedsDisplay:), @selector(jlt_setNeedsDisplay:));
        swap(NSString.class, @selector(sizeWithAttributes:), @selector(jlt_sizeWithAttributes:));
        return true;
    }();
    (void)once;
}

} // namespace

TEST(layoutIsTheRecordedOne) {
    @autoreleasepool {
        prepare();
        jl::spectrogram::checkRecorded(__FILE__, "/../../../core/spectrogram/tests/fixtures/layout.txt", script::layoutScript<ViewPanel>());
    }
}
TEST(thePanelDoesWhatIsRecorded) {
    @autoreleasepool {
        prepare();
        jl::spectrogram::checkRecorded(__FILE__, "/../../../core/spectrogram/tests/fixtures/panel.txt", script::panelScript<ViewPanel>());
    }
}
TEST(anotherScreenStartsThePictureAnew) {
    @autoreleasepool {
        prepare();
        jl::spectrogram::checkRecorded(__FILE__, "/../../../core/spectrogram/tests/fixtures/scale.txt", script::scaleScript<ViewPanel>());
    }
}
