#include "biography/ChooserPage.h"
#include "biography/Names.h"
JL_COMPONENT_BEGIN(biography)
using Kind = ArtistChoices::Choice::Kind;

ChooserPage chooserPage(const ArtistQuery& query, const ArtistIdentity& who, const ArtistChoices& choices, const std::optional<Result<std::vector<Namesake>>>& found) {
    const std::string name = query.artists.empty() ? std::string() : query.artists.front().name, key = nameKey(name), albumKey = nameKey(query.album);
    ChooserPage page{.title = "Who is " + name + "?"};
    if (!query.album.empty()) {
        page.onlyAlbum = "Only for the album " + query.album;
        page.isOnlyAlbum = choices.hasForAlbum(key, albumKey);
    }
    if (!found) {
        page.message = "Looking for artists called " + name + "...";
        page.loading = true;
        return page;
    }
    if (!*found) {
        page.message = "MusicBrainz, which knows who is called " + name + ", doesn't answer.";
        page.retry = true;
    } else if (found->value().empty()) {
        page.message = "MusicBrainz knows nobody called " + name + ".";
    }

    const ArtistChoices::Choice chosen = choices.chosen(key, albumKey);
    if (*found)
        for (const Namesake& n : found->value())
            page.rows.push_back({.title = n.name, .note = n.note.empty() ? "No description at MusicBrainz" : n.note, .checked = chosen.kind != Kind::NameOnly && who.mbid == n.mbid,
                                 .choice = {.kind = Kind::Artist, .artist = n}});
    // A longer credit is shown by its first artist, a name without one as it is in the tags.
    page.rows.push_back({.title = "None of these (search by name only)", .checked = chosen.kind == Kind::NameOnly,
                         .choice = {.kind = Kind::NameOnly, .artist = {.mbid = {}, .name = creditParts(name).size() > 1 && !who.name.empty() ? who.name : name, .note = {}}}});
    if (chosen.kind != Kind::NotMade) page.rows.push_back({.title = "Find out automatically", .note = "Takes your choice back"});
    return page;
}
JL_COMPONENT_END
