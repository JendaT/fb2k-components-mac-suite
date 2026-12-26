//
//  PlaybackControlsItemViews.h
//  foo_jl_playback_controls_ext
//
//  The views of an arrangement's items, for PlaybackControlsPanelView. Each
//  shows an ItemLook of core and tells of a click.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "PlaybackControlsSlider.h"
#include "playback_controls/ArrangementLayout.h"
#include "playback_controls/ItemLook.h"
#include "playback_controls/SeekModel.h"
#include "playback_controls/StepVolume.h"
#include "playback_controls/VolumeMemory.h"

NS_ASSUME_NONNULL_BEGIN

@protocol PlaybackControlsItemView <NSObject>
- (void)showLook:(const jl::playback_controls::ItemLook &)look;
@end

// A symbol, a text or both, without a border. With `pressed` it has the accent
// colour and is read out as a switch. If this macOS doesn't have the symbol there
// is only the text.
@interface PlaybackControlsItemButton : NSButton <PlaybackControlsItemView>
@property (nonatomic, readonly) jl::playback_controls::Face face;  // as it shows now
- (instancetype)initWithIconSize:(CGFloat)iconSize face:(jl::playback_controls::Face)face
                         onClick:(void (^)(NSView *view))onClick NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
@end

// The cover, as a button. Without one it is the symbol of its look.
@interface PlaybackControlsArtButton : PlaybackControlsItemButton
- (void)showCover:(const jl::SharedBytes &)file;
@end

// The place in the track. It tells where to go when the mouse lets go of the knob, and the tooltip has the time under the
// pointer.
@interface PlaybackControlsSeekItem : PlaybackControlsSlider <PlaybackControlsItemView>
- (instancetype)initWithOnSeek:(void (^)(const jl::playback_controls::SeekTo &to))onSeek NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
- (void)showPosition:(const jl::playback_controls::SeekDisplay &)position;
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
@property (nonatomic, strong, nullable) NSColor *fillColor;  // left of the knob; nil for the system's accent
@property (nonatomic) BOOL collapsed;
@end

// The view of an item, or nil if it is only space
NSView *_Nullable PlaybackControlsMakeItemView(const jl::playback_controls::Item &item,
                                               jl::playback_controls::VolumeMemory &memory,
                                               id<VolumeSliderViewDelegate> volumeDelegate,
                                               void (^onSeek)(const jl::playback_controls::SeekTo &to),
                                               void (^onClick)(NSView *view));

NS_ASSUME_NONNULL_END
