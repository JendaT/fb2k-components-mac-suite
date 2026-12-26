//
//  PlaybackControlsPanelView.h
//  foo_jl_playback_controls_ext
//
//  A panel with the items of an arrangement, in every slot. It draws no
//  background, and a click between the items goes on up to the host; so does a
//  right-click in JL Shell's bar and top band, elsewhere it opens the panel's menu. What it
//  shows and does is in core/playback_controls/PanelModel.h, where the items go
//  in ArrangementLayout.h.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playback_controls/ArrangementEditor.h"
#include "playback_controls/PanelModel.h"

NS_ASSUME_NONNULL_BEGIN

// One is no longer edited. Another may be right after it.
extern NSNotificationName const PlaybackControlsEditingEndedNotification;
// The page has changed the colour of the sliders
extern NSNotificationName const PlaybackControlsSliderFillNotification;

@interface PlaybackControlsPanelView : NSView

// The model and the memory have to outlive the view, or clearModel is called before they go
- (instancetype)initWithModel:(jl::playback_controls::PanelModel &)model
                       memory:(jl::playback_controls::VolumeMemory &)memory NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
- (void)clearModel;

// What the view can't do itself: MenuCustomize, also when the mouse is held on an empty spot, MenuSaveAsNew,
// MenuSeparate and MenuSettings of core's ArrangementMenu.h
@property (nonatomic, copy, nullable) void (^onMenuCommand)(int command);

// The items can be picked and moved and don't work until that ends: by Return or Escape, endEditing, clearModel, or because
// the panel has another arrangement, or another panel is edited: there is one at a time. The editor is for the arrangement that the panel shows, and for its key.
- (void)beginEditing:(std::shared_ptr<jl::playback_controls::ArrangementEditor>)editor;
// In a page it doesn't take the keys by itself, and Return and Escape don't end it but select nothing.
- (void)beginEditing:(std::shared_ptr<jl::playback_controls::ArrangementEditor>)editor inPage:(BOOL)inPage;
// The one that is edited now
+ (nullable PlaybackControlsPanelView *)edited;
- (void)endEditing;
@property (nonatomic, copy, nullable) void (^onEditingEnded)(void);

// After each layout and whenever the items may look different
@property (nonatomic, copy, nullable) void (^onShown)(void);
// Of the last layout
- (const jl::playback_controls::Solved &)places;

- (void)showArrangement;
- (void)showItems;
- (void)showVolume;
- (void)showCover;

@end

// Passes on what the model says to the view, once there is one
struct PlaybackControlsPanelDisplay final : jl::playback_controls::PanelDisplay {
    __weak PlaybackControlsPanelView *_Nullable view = nil;
    void showArrangement() override { [view showArrangement]; }
    void showItems() override { [view showItems]; }
    void showVolume() override { [view showVolume]; }
    void showCover() override { [view showCover]; }
};

NS_ASSUME_NONNULL_END
