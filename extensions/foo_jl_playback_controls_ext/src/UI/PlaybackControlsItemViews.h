//
//  PlaybackControlsItemViews.h
//  foo_jl_playback_controls_ext
//
//  The views of an arrangement's items, for PlaybackControlsPanelView. Each
//  shows an ItemLook of core and tells of a click.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playback_controls/ArrangementLayout.h"
#include "playback_controls/ItemLook.h"
#include "playback_controls/StepVolume.h"
#include "playback_controls/VolumeMemory.h"

NS_ASSUME_NONNULL_BEGIN

@protocol PlaybackControlsItemView <NSObject>
- (void)showLook:(const jl::playback_controls::ItemLook &)look;
@end

// A symbol, a text or both, without a border. With `pressed` it has the accent
// colour and is read out as a switch.
@interface PlaybackControlsItemButton : NSButton <PlaybackControlsItemView>
- (instancetype)initWithIconSize:(CGFloat)iconSize face:(jl::playback_controls::Face)face
                         onClick:(void (^)(NSView *view))onClick NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
@end

@interface PlaybackControlsTimeLabel : NSTextField <PlaybackControlsItemView>
+ (instancetype)label;
@end

@interface PlaybackControlsDividerView : NSView
@end

// Behind the items of a group. It takes no clicks.
@interface PlaybackControlsGroupBackground : NSView
@end

@protocol VolumeSliderViewDelegate;

// The slider or the steps, or where they have no room a speaker button that opens them.
@interface PlaybackControlsVolumeItem : NSView <PlaybackControlsItemView>
// The memory has to outlive the view
- (instancetype)initWithIconSize:(CGFloat)iconSize memory:(jl::playback_controls::VolumeMemory &)memory
                        delegate:(id<VolumeSliderViewDelegate>)delegate NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
- (void)showVolume:(const jl::playback_controls::VolumeDisplay &)volume;
@property (nonatomic) BOOL collapsed;
@end

// The view of an item, or nil if it is only space, or none is made for it yet
NSView *_Nullable PlaybackControlsMakeItemView(const jl::playback_controls::Item &item,
                                               jl::playback_controls::VolumeMemory &memory,
                                               id<VolumeSliderViewDelegate> volumeDelegate,
                                               void (^onClick)(NSView *view));

NS_ASSUME_NONNULL_END
