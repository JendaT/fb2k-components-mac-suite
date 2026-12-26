#pragma once
#include "biography/ArtistChoices.h"
JL_COMPONENT_BEGIN(biography)
// The popover in which the user says who an artist is.
struct ChooserRow {
    std::string title, note = {};
    bool checked = false;                                          // the one that is shown now
    ArtistChoices::Choice choice = {};
};
struct ChooserPage {
    std::string title, message = {};                               // empty message: the rows say it all
    bool loading = false, retry = false;                           // retry: with a button
    std::vector<ChooserRow> rows = {};
    std::string onlyAlbum = {};                                    // the switch that keeps a choice to this album; empty: there is none
    bool isOnlyAlbum = false;                                      // at first
};

// who: as whom the artist is shown. found: MusicBrainz's artists of that name; nothing: they are being looked for.
ChooserPage chooserPage(const ArtistQuery& query, const ArtistIdentity& who, const ArtistChoices& choices, const std::optional<Result<std::vector<Namesake>>>& found);
JL_COMPONENT_END
