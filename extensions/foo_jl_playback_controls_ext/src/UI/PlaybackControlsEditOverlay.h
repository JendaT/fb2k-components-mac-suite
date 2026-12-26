//
//  PlaybackControlsEditOverlay.h
//  foo_jl_playback_controls_ext
//
//  Lies on top of a panel while its arrangement is edited, and takes every
//  press and drag, so that no control works meanwhile. It outlines the items and
//  zones, moves items by dragging and by keyboard, and has an accessibility
//  element for each. What a change does is in
//  core/playback_controls/ArrangementEditor.h.
//
//  Keys: arrows select, Option-arrows move, Delete removes, Cmd-Z and
//  Shift-Cmd-Z, and Return or Escape ends.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playback_controls/ArrangementEditor.h"

NS_ASSUME_NONNULL_BEGIN

// What is dragged. It holds the session of the editor: no other panel takes the item.
extern NSPasteboardType const PlaybackControlsItemPasteboardType;
// Beside it for a new item from the palette, as core's textOf writes it
extern NSPasteboardType const PlaybackControlsNewItemPasteboardType;

// Cmd-Z and Shift-Cmd-Z. NO: the event is another key.
BOOL PlaybackControlsUndoByKey(NSEvent *event, jl::playback_controls::ArrangementEditor &editor);

@interface PlaybackControlsEditOverlay : NSView

- (instancetype)initWithEditor:(std::shared_ptr<jl::playback_controls::ArrangementEditor>)editor
                         onEnd:(void (^)(void))onEnd NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

- (const jl::playback_controls::ArrangementEditor &)editor;
// Where the panel, whose bounds it fills, has the items. Told at each layout.
- (void)showPlaces:(const jl::playback_controls::Solved &)places;

@end

NS_ASSUME_NONNULL_END
