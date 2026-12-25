//
//  ConfigAnchorStore.h
//  foo_simplaylist_mac
//
//  Scroll anchors in fb2k::configStore, one row per playlist by GUID (core/simplaylist/ScrollAnchorCodec.h),
//  and the run-once steps that bring a profile's stored data up to date (core/simplaylist/SchemaRunner.h).
//

#pragma once

#include "simplaylist/PlaylistViewportSession.h"
#include "../Core/CoreNames.h"

namespace simplaylist {

class ConfigAnchorStore final : public AnchorStore {
public:
    std::optional<ScrollAnchor> load(const PlaylistRef &ref) override;
    void save(const PlaylistRef &ref, const ScrollAnchor &anchor) override;
};

// Before a playlist opens. Main thread. Once it has run to any end but the host having no
// playlists yet, it costs a flag test for the rest of the launch.
void ensureSchemaCurrent();

}  // namespace simplaylist
