//
//  ArtHostTracks.h
//  foo_simplaylist_mac
//
//  foobar2000's side of the art cache: tracks to ask about, through album_art_manager_v2.
//

#pragma once

#include "simplaylist/ArtHost.h"
#include "simplaylist/QuitGate.h"

#include <SDK/foobar2000.h>

#include <memory>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

// The gate is the process's: none of these call the host once it has closed.
std::shared_ptr<const ArtJob> makeArtJob(const metadb_handle_ptr &track, const QuitGate &gate);
std::unique_ptr<ArtChange> makeArtChange(metadb_handle_list_cref tracks, const QuitGate &gate);

}  // namespace art
JL_COMPONENT_END
