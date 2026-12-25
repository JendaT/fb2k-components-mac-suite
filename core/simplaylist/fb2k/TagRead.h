//
//  TagRead.h
//  foo_simplaylist_mac
//
//  A track's date, genres and BPM as its tags have them (S48), read without title formatting. The links in the list, the
//  track menu and Local's table all read through here, so a track clicked is among the ones its value finds.
//

#pragma once

#include "simplaylist/TagTexts.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

// From what foobar2000 has read of the track; each field from the file's own info, else the one a stream announced.
// Empty for a track it has no info of. Any thread.
TagTexts tagTextsOf(const metadb_handle_ptr &track);

JL_COMPONENT_END
