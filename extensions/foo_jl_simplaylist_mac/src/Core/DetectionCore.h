//
//  DetectionCore.h
//  foo_simplaylist_mac
//
//  Pure group detection. So far only the fingerprint a cached layout is checked against; S14 adds
//  the rest. No SDK here.
//

#pragma once

#import <Foundation/Foundation.h>

#include "PlaylistHost.h"

#include <cstddef>
#include <cstdint>

namespace simplaylist {

// Whether a layout still belongs to a list, without reading a single tag: 64-bit FNV-1a over the
// item count, then the location of each sampled group's first track. Written out rather than
// std::hash so it's the same on every run. It's stored, so a change here is a format change.
//
// Every group when there are at most 4,096, otherwise every ceil(G/4096)th and the last, so the
// cost has a ceiling and the stride depends only on G.
//
// It catches inserts, removals and most reorders that happened while the playlist wasn't
// watched. It can miss a change between two samples above 4,096 groups, and it can't see a tag
// edit. Those show until validation lands, which corrects them.
uint64_t layoutFingerprint(NSArray<NSNumber *> *groupStarts, size_t itemCount, const TrackList &tracks);

}  // namespace simplaylist
