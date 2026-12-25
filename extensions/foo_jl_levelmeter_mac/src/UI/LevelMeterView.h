//
//  LevelMeterView.h
//  foo_jl_levelmeter_mac
//
//  Flipped view that draws the latest snapshot through MeterRenderer and
//  reports clicks (reset) and context-menu requests to its delegate.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "levelmeter/MeterDisplay.h"

NS_ASSUME_NONNULL_BEGIN

@class LevelMeterView;

@protocol LevelMeterViewDelegate <NSObject>
- (void)levelMeterViewRequestsContextMenu:(LevelMeterView *)view atPoint:(NSPoint)point;
// NO: a click there does nothing for the meter.
- (BOOL)levelMeterView:(LevelMeterView *)view clicked:(jl::levelmeter::HitArea)area;
@end

@interface LevelMeterView : NSView

@property (nonatomic, weak, nullable) id<LevelMeterViewDelegate> delegate;

// Re-read display settings from config (colors follow the Use setting:
// foobar2000's appearance, or always light or dark).
- (void)reloadSettings;

// Show a new set of readings.
- (void)showSnapshot:(const jl::levelmeter::Snapshot &)snapshot;

@end

NS_ASSUME_NONNULL_END
