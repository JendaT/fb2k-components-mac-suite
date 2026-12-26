//
//  PlaybackControlsPalette.h
//  foo_jl_playback_controls_ext
//
//  The controls that can be added to an arrangement while a panel is edited,
//  and the settings of the item that is selected there. An entry is dragged
//  into the panel or pressed. What there is comes from
//  core/playback_controls/Customize.h.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playback_controls/ArrangementEditor.h"
#include "playback_controls/PanelModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface PlaybackControlsPaletteView : NSView

// The model has to outlive the view, or clearModel is called before it goes. The editor is that of the panel's overlay.
// Without onDone there is no such button.
- (instancetype)initWithEditor:(std::shared_ptr<jl::playback_controls::ArrangementEditor>)editor
                         model:(jl::playback_controls::PanelModel &)model
                        onDone:(nullable void (^)(void))onDone NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
- (void)clearModel;

// The panel was laid out, or its items may look different
- (void)showPlaces:(const jl::playback_controls::Solved &)places;
// Takes over what is being typed. It also happens when the field loses the keys.
- (void)commitTyping;

@end

NS_ASSUME_NONNULL_END
