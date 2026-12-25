//
//  PlaylistSelectionModel.h
//  foo_simplaylist_mac
//
//  Pure selection/focus/anchor state machine for the playlist view.
//
//  Contains NO foobar2000 SDK dependency and NO AppKit: only the multi-select
//  math (single/extend/toggle, group clicks, keyboard focus navigation) over
//  playlist indices. Extracted from SimPlaylistView so this logic can be
//  unit-tested without an NSView or a running host.
//
//  Row navigation (skipping header/subgroup/padding rows) is computed against
//  the PlaylistLayoutModel supplied at init. Methods mutate state only; the
//  owning view is responsible for delegate notifications, scrolling, and
//  redraw. `selectedIndices` is a single stable instance for the model's
//  lifetime, which the view (and, through it, the controller) alias and only
//  read: every write is one of the methods here.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class PlaylistLayoutModel;

@interface PlaylistSelectionModel : NSObject

- (instancetype)initWithLayout:(PlaylistLayoutModel *)layout;

@property (nonatomic, strong, readonly) PlaylistLayoutModel *layout;
@property (nonatomic, strong, readonly) NSIndexSet *selectedIndices;  // stable identity, playlist indices
@property (nonatomic, assign) NSInteger focusIndex;    // playlist index, -1 = none
@property (nonatomic, assign) NSInteger anchorIndex;   // shift-selection anchor, -1 = none

// Single click / shift-click on a track. With extend YES and a valid anchor,
// replaces the selection with the anchor..index range; otherwise selects just
// the index and moves the anchor. Focus follows the index in both cases.
- (void)selectPlaylistIndex:(NSInteger)playlistIndex extendFromAnchor:(BOOL)extend;

// Cmd-click on a track: toggles membership. Focus and anchor are untouched.
- (void)togglePlaylistIndex:(NSInteger)playlistIndex;

// Additive range selection (no anchor/focus change).
- (void)addIndexesInRange:(NSRange)range;

// The host's selection taken over: what's selected is these indices, none for nil. No anchor/focus change.
- (void)replaceSelection:(nullable NSIndexSet *)indices;

// Select all tracks (additive, like the original). No anchor/focus change.
- (void)selectAll;

// Clear the selection. Anchor and focus are untouched (original semantics).
- (void)deselectAll;

// Click on a group header / album-art column. range is the group's playlist
// index range. Cmd toggles the whole group; shift (with a valid anchor)
// extends from the anchor to the group's far edge; otherwise the group
// replaces the selection and the anchor moves to its first track. Focus moves
// to the group's first track in all cases.
- (void)clickGroupRange:(NSRange)range commandKey:(BOOL)hasCmd shiftKey:(BOOL)hasShift;

// A press on a track, held until the mouse is done with it: what a double-click plays, and what a click
// held for the mouse coming up selects. Held as a playlist index, as a row can be another track by then:
// a window's correction renumbers every row with the mouse down, and no track moves. track is what the
// owner knows the track by again, compared with isEqual:, or nil if it can't tell. It replaces any press
// before it, and what that held.
- (void)pressPlaylistIndex:(NSInteger)playlistIndex track:(nullable id)track;
// The press is a plain click on a track already in a multi-selection: the mouse coming up decides, as a
// drag of them all may start first. Nothing if nothing's pressed.
- (void)holdClickOnPress;
// The playlist may have changed: the press, and what it holds, stay only if trackAt gives the pressed
// index a track equal to the one pressed. A press with no track goes. trackAt isn't called with none.
- (void)keepPressIfTrackIsAt:(id _Nullable (^)(NSInteger playlistIndex))trackAt;
// A drag began: the click held isn't one.
- (void)dropHeldClick;
// The mouse is done with the press, or a new one starts: the press and what it holds go.
- (void)dropPress;
// The playlist index pressed, or -1.
@property (nonatomic, readonly) NSInteger pressedPlaylistIndex;
// The mouse came up. Selects what's held as a single click would, and says whether it did: there may
// be nothing held, or nothing at that index any more. No click's held after this either way, and the
// press stays for a double-click.
- (BOOL)commitHeldClick;

// Keyboard navigation by `delta` display rows from the current focus,
// skipping header/subgroup/padding rows (searching forward in the movement
// direction, then backward from the target). Updates selection, anchor and
// focus like the original view logic. Returns the display row the view should
// scroll to, or -1 if no move happened.
- (NSInteger)moveFocusBy:(NSInteger)delta extendSelection:(BOOL)extend;

@end

NS_ASSUME_NONNULL_END
