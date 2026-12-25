//
//  MetadataSeed.h
//  foo_jl_tidal_mac
//
//  Fills the track metadata cache from tracks a list response already
//  carried. Foundation-only, unit-tested standalone
//  (Tests/MetadataSeedTests.mm).
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalModels.h"

NS_ASSUME_NONNULL_BEGIN

/// Puts `tracks` into `cache` (track id -> track), which never grows past
/// `max` entries.
///
/// - A cached entry is never overwritten: it may come from the richer
///   per-track endpoint, and a list entry carries less.
/// - At most the first `max` tracks not cached yet are taken; tracks without
///   an id are skipped.
/// - When they don't fit, just enough entries that aren't among `tracks` are
///   evicted. Which ones is unspecified. If there aren't enough of those, the
///   last of the new tracks are left out.
void JLTidalSeedTracks(NSMutableDictionary<NSString *, JLTidalTrack *> *cache,
                       NSArray<JLTidalTrack *> *tracks, NSUInteger max);

NS_ASSUME_NONNULL_END
