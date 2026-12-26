#include "biography/ShownTrack.h"
#include "biography/MusicBrainzReply.h"
#include "biography/Names.h"
#include "common/Text.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
std::string levelled(std::string_view name) {
    std::string out;
    for (const char c : name) if (c != ' ' && c != '_') out += text::lowerAscii(c);
    return out;
}

bool isBlank(std::string_view s) { return text::trim(s).empty(); }

std::string first(const std::vector<std::string>& values) {
    const auto found = std::ranges::find_if_not(values, isBlank);
    return found == values.end() ? std::string() : *found;
}

std::optional<std::string> musicBrainzId(std::string_view value) {
    const std::string_view id = text::trim(value);
    return isMusicBrainzId(id) ? std::optional(text::lower(id)) : std::nullopt;
}

std::vector<ArtistQuery::Credit> credits(const TagReader& tags) {
    constexpr std::pair<std::string_view, std::string_view> sources[] = {
        {"ARTIST", "MUSICBRAINZ_ARTISTID"}, {"ALBUM ARTIST", "MUSICBRAINZ_ALBUMARTISTID"}, {"PERFORMER", {}}};
    std::vector<ArtistQuery::Credit> nobody;
    for (const auto& [nameTag, idTag] : sources) {
        const std::vector<std::string> names = tags(nameTag), ids = idTag.empty() ? std::vector<std::string>() : tags(idTag);
        std::vector<ArtistQuery::Credit> all;
        for (std::size_t i = 0; i < names.size(); ++i) {
            if (isBlank(names[i])) continue;
            if (!isNobody(names[i])) all.push_back({names[i], ids.size() == names.size() ? musicBrainzId(ids[i]) : std::nullopt});
            else if (nobody.empty()) nobody.push_back({names[i]});
        }
        if (!all.empty()) return all;
    }
    return nobody;
}
}

Shown shownTrack(Follow follow, bool selected, bool playing, bool selectionIsNewer) {
    if (follow == Follow::Playing) selected = false;
    if (selected && (!playing || selectionIsNewer || follow == Follow::SelectionFirst)) return Shown::Selection;
    return playing ? Shown::Playing : Shown::Nothing;
}

TagReader readerOf(std::vector<Tag> tags) {
    for (Tag& t : tags) t.name = levelled(t.name);
    return [tags = std::move(tags)](std::string_view name) {
        const std::string wanted = levelled(name);
        for (const Tag& t : tags) if (t.name == wanted && !first(t.values).empty()) return t.values;
        return std::vector<std::string>();
    };
}

ArtistQuery artistQuery(const TagReader& tags) {
    return {.artists = credits(tags), .album = first(tags("ALBUM")), .title = first(tags("TITLE")), .releaseId = musicBrainzId(first(tags("MUSICBRAINZ_ALBUMID")))};
}

ArtistQuery streamQuery(const TagReader& tags) {
    ArtistQuery query = artistQuery(tags);
    if (!query.artists.empty()) return query;
    constexpr std::string_view dash = " - ";
    const std::size_t at = query.title.find(dash);
    if (at == query.title.npos || isBlank(query.title.substr(0, at))) return query;
    query.artists = {{std::string(text::trim(query.title.substr(0, at)))}};
    query.title = text::trim(std::string_view(query.title).substr(at + dash.size()));
    return query;
}
JL_COMPONENT_END
