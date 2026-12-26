#pragma once
#include "biography/ArtistIdentity.h"
JL_COMPONENT_BEGIN(biography)
// Which track a panel shows, and what of its tags says who its artist is.

enum class Follow { Last = 0, Playing = 1, SelectionFirst = 2 };   // whichever changed last, the playing track, the selection if there is one
enum class Shown { Nothing, Selection, Playing };
Shown shownTrack(Follow follow, bool selected, bool playing, bool selectionIsNewer);

struct Tag { std::string name; std::vector<std::string> values; };
// The values of a tag, empty ones too, so that two tags can be paired by position.
using TagReader = std::function<std::vector<std::string>(std::string_view name)>;
// Case, spaces and "_" in names don't count. Of several such tags the first that has any text.
TagReader readerOf(std::vector<Tag> tags);

// The names of the first of ARTIST, ALBUM ARTIST and PERFORMER that has somebody's, with MusicBrainz's IDs if there are as many of
// them as names. A name that stands for nobody, such as Various Artists, counts only if there is no other. No artists: no tag has a name.
ArtistQuery artistQuery(const TagReader& tags);
// For what a stream says of its track: "Artist - Title" in the title is cut if there is no artist.
ArtistQuery streamQuery(const TagReader& tags);
JL_COMPONENT_END
