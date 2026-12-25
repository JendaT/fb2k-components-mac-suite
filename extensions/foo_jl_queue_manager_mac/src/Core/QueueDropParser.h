//
//  QueueDropParser.h
//  foo_jl_queue_manager
//
//  Reads the SimPlaylist drag payload: a keyed-archived NSDictionary with
//  @"sourcePlaylist" (NSNumber, optional), @"indices" (NSArray of
//  NSNumber, required) and optionally @"paths".
//
//  Foundation-only (no foobar2000 SDK, no AppKit) so it can be
//  unit-tested standalone.
//

#pragma once

#import <Foundation/Foundation.h>
#include "queue_manager/QueueDrop.h"

JL_COMPONENT_BEGIN(queue_manager)

// Nothing if the data is missing, is not a keyed-archived NSDictionary, or
// carries no indices.
std::optional<PlaylistRows> playlistRowsFromDrag(NSData* _Nullable data);

JL_COMPONENT_END
