//
//  TrackImport.h
//  foo_simplaylist_mac
//
//  Files, folders and URLs into a playlist, through the host's process_locations_async, which reads them off main and
//  answers on it.
//

#pragma once

#include "simplaylist/ImportPaths.h"
#include "simplaylist/PlaylistActionPlan.h"
#include "simplaylist/PlaylistRef.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

// Nothing for a gone playlist. The sources go to the host by name, or as given with keepOrder, and their tracks into the
// playlist at insertAt, or at its end with none, once they're read: where is decided then (planImportInsert). The tracks go
// in by planImportOrder (ImportSorter.h) unless keepOrder. Main thread.
void startTrackImport(const PlaylistRef &playlist, InsertionPoint insertAt, std::vector<ImportSource> sources, bool keepOrder,
                      const NameOrder &nameOrder);

// Tracks that were read for a playlist, into it as an import's are. Main thread.
void landTracks(const PlaylistRef &playlist, InsertionPoint insertAt, metadb_handle_list_cref tracks, bool keepOrder);

JL_COMPONENT_END
