//
//  SceneView.h
//  foo_jl_spectrum_mac
//
//  The panel's real view showing one of the scenes of core/spectrum/tests/Scenes.h,
//  without foobar2000 and without a window.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "spectrum/tests/Scenes.h"
#include "../src/Integration/SpectrumServices.h"
#import "../src/UI/SpectrumView.h"

SpectrumServices &spectrumServices() {
    static SpectrumServices services;
    return services;
}

// What the view asks of its window while it draws. AppKit asks a window for more.
@interface SceneWindow : NSObject
@property (nonatomic) CGFloat backingScaleFactor;
@end
@implementation SceneWindow
@end
@interface SceneView : SpectrumView
@property (nonatomic, strong) SceneWindow *sceneWindow;
@property (nonatomic) BOOL drawing;
@end
@implementation SceneView
- (NSWindow *)window { return self.drawing ? (NSWindow *)self.sceneWindow : nil; }
- (void)drawRect:(NSRect)dirty {
    self.drawing = YES;
    [super drawRect:dirty];
    self.drawing = NO;
}
@end

// NSEvents of the kinds that say where the mouse is.
static void moveMouse(SpectrumView *view, jl::Point at) {
    [view mouseMoved:[NSEvent mouseEventWithType:NSEventTypeMouseMoved location:NSMakePoint(at.x, at.y) modifierFlags:0
                                       timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:0 pressure:0]];
}

static SceneView *viewOf(const scenes::Scene &scene) {
    spectrumServices().settings = scenes::settingsOf(scene);
    [NSApplication sharedApplication].appearance = [NSAppearance appearanceNamed:scene.hostIsDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    SceneView *view = [[SceneView alloc] initWithFrame:NSMakeRect(0, 0, scene.size.w, scene.size.h)];
    view.hostTransparent = scene.transparent;
    view.ignoresColourMode = scene.followsHost;
    if (scene.sampleRate > 0) [view setSampleRate:scene.sampleRate];
    const scenes::Levels levels = scenes::levels(scene.count, scene.side);
    [view setBarsData:levels.bars.data() shadow:levels.shadow.data() peaks:levels.peaks.data()
                 side:scene.side ? levels.side.data() : nullptr count:scene.count];
    if (scene.mouse) moveMouse(view, *scene.mouse);
    view.sceneWindow = [SceneWindow new];
    view.sceneWindow.backingScaleFactor = scene.scale;
    return view;
}

static void drawInto(CGContextRef context, SpectrumView *view, bool dark) {
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
    [[NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua] performAsCurrentDrawingAppearance:^{
        [view drawRect:view.bounds];
    }];
    [NSGraphicsContext restoreGraphicsState];
}
static CGContextRef newContext(const scenes::Scene &scene) CF_RETURNS_RETAINED {
    const size_t wide = (size_t)std::ceil(scene.size.w * scene.scale), high = (size_t)std::ceil(scene.size.h * scene.scale);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
    CGContextRef context = CGBitmapContextCreate(NULL, wide, high, 8, wide * 4, space, (uint32_t)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextScaleCTM(context, scene.scale, scene.scale);
    return context;
}
