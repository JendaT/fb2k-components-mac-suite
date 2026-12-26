//
//  DragSourceBuilder.h
//  foo_simplaylist_mac
//
//  What a drag from a panel carries, built at drag start, with no session or event: the payload through
//  SimPlaylistDropPayload's encoder and its archive, each file's writer for Finder, a URL or a promise (DragNativePath.h),
//  and the capture. PanelWindow::dragSource wraps it.
//
//  SDK. Main thread.
//

#pragma once

#import <Foundation/Foundation.h>

#include "simplaylist/DragPlan.h"

#include <cstdint>
#include <optional>
#include <vector>

@class SimPlaylistDragSource;

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

// What a drag of these playlist indices carries: tracks, none if they couldn't be read, in which case the drag still
// carries the source playlist, its ref and the indices, with no paths and no entities. capture is only handed on. The
// payload: sourcePlaylist, the host's number for the playlist on screen, or -1; sourceRef, its ref as text, or nil;
// indices, as given, unfiltered, or an empty array with archivesIndices false (D220: a bound panel whose playlist isn't
// active); paths, the tracks', with what the host keeps for each one's file in the same order, for a promise read with no
// resolver answer. The entity list (shared/jl_pasteboard.h, W10): those same tracks in that order, each with its path and
// subsong. debugRendering prints the drag's start.
SimPlaylistDragSource *buildDragSource(NSIndexSet *indices, std::optional<std::vector<jl::simplaylist::DragTrack>> tracks,
                                       id _Nullable capture, NSInteger sourcePlaylist, NSString *_Nullable sourceRef,
                                       bool archivesIndices, bool debugRendering);

// The JL entity list (shared/jl_pasteboard.h, p7-design 3.10, D219) of these tracks, in the order given: one entity of the
// kind each ("track", or "mix" for a result's playable mix, S47), its location, its subsong and, when ids has one at its
// place, its source's id; source the writer's GUID as text
// (SimPlaylist's component GUID for a panel's drag, a result row's provider's for a search result's, U3-1 P5). One new drag
// id. nil with no location, or with subsongs (or ids) not one a location. Strings and numbers only: no file is read.
NSArray *_Nullable dragTrackEntities(NSString *source, NSString *kind, NSArray<NSString *> *locations,
                                     const std::vector<uint32_t> &subsongs, NSArray<NSString *> *_Nullable ids);

}  // namespace simplaylist

NS_ASSUME_NONNULL_END
