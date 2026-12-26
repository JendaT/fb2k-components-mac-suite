//
//  PlaybackControlsSlider.mm
//  foo_jl_playback_controls_ext
//
//  The slider of the volume and of the position
//

#import "PlaybackControlsSlider.h"
#include <algorithm>

static const double kFineSpeed = 0.25;

@implementation PlaybackControlsSlider

// NSSlider follows the mouse inside mouseDown:, so its return is the end of a drag.
- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) {
        [super mouseDown:event];
        return;
    }
    if (self.dragBegan) self.dragBegan();
    if (event.modifierFlags & NSEventModifierFlagOption) {
        [self dragFinely:event];
    } else {
        [super mouseDown:event];
    }
    if (self.dragEnded) self.dragEnded();
}

- (void)dragFinely:(NSEvent *)event {
    NSWindow *window = self.window;
    const double travel = std::max(1.0, self.vertical ? NSHeight(self.bounds) - self.knobThickness : NSWidth(self.knobRange));
    double value = self.doubleValue;  // the action may round what the slider has
    NSPoint last = event.locationInWindow;
    while (NSEvent *next = [window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
                                               untilDate:NSDate.distantFuture
                                                  inMode:NSEventTrackingRunLoopMode
                                                 dequeue:YES]) {
        if (next.type == NSEventTypeLeftMouseUp) break;
        const NSPoint now = next.locationInWindow;
        const double moved = self.vertical ? now.y - last.y : now.x - last.x;
        last = now;
        value = std::clamp(value + moved / travel * (self.maxValue - self.minValue) * kFineSpeed, self.minValue, self.maxValue);
        self.doubleValue = value;
        [self sendAction:self.action to:self.target];
    }
}

- (NSRect)knobRange {
    return NSInsetRect(self.bounds, std::min(self.knobThickness, NSWidth(self.bounds)) / 2, 0);
}

// The panel's, not the slider's
- (void)scrollWheel:(NSEvent *)event {
    [self.nextResponder scrollWheel:event];
}

@end
