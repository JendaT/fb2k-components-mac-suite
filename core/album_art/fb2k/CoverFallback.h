#pragma once

#include <SDK/foobar2000.h>
#include "common/Base.h"

JL_COMPONENT_BEGIN(album_art)

// What foobar2000 gets from this component when it has found no picture for these tracks: the cover that AutoCovers keeps for the
// album of the first one, without a path, so nobody takes it for the album's own. Throws exception_album_art_not_found if there
// is none. Any thread; no network.
album_art_extractor_instance_v2::ptr openShownCover(metadb_handle_list_cref tracks, const pfc::list_base_const_t<GUID>& types);

JL_COMPONENT_END
