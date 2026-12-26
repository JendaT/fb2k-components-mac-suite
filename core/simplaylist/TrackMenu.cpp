#include "simplaylist/TrackMenu.h"
#include "simplaylist/StyleMenu.h"
JL_COMPONENT_BEGIN(simplaylist)
namespace {
using Kind = MenuItem::Kind;

// The host's titles and order, but for the first, which it doesn't have: an album's running order, the sort people reach
// for most, needs both fields. They are padded, so disc 10 follows disc 9 and a missing disc number is disc 0. Several
// albums get interleaved, as by the host's track number sort: it is meant for one album's tracks.
constexpr SortEntry kSortEntries[] = {
    {"Sort by disc and track number", SortAction::Pattern, "$num(%discnumber%,3)$num(%tracknumber%,4)"},
    {"Sort by...", SortAction::Prompt, nullptr},
    {"Randomize", SortAction::Randomize, nullptr},
    {"Reverse", SortAction::Reverse, nullptr},
    {"Sort by album", SortAction::Pattern, "%album%"},
    {"Sort by artist", SortAction::Pattern, "%artist%"},
    {"Sort by file path", SortAction::Pattern, "%path%"},
    {"Sort by title", SortAction::Pattern, "%title%"},
    {"Sort by track number", SortAction::Pattern, "%tracknumber%"},
};
constexpr int kSortEntryCount = static_cast<int>(std::size(kSortEntries));

MenuItem command(TrackCommand id, std::string title) { return {.id = static_cast<int>(id), .title = std::move(title)}; }
MenuItem submenu(TrackCommand id, std::string title, std::vector<MenuItem> children) {
    return {.kind = Kind::Submenu, .id = static_cast<int>(id), .title = std::move(title), .children = std::move(children)};
}
MenuItem separator() { return {.kind = Kind::Separator}; }

void addSourceItems(std::vector<MenuItem>& menu, const TrackMenuFacts& facts, SourceRelations::Relation relation) {
    for (std::size_t i = 0; i < facts.sources.size() && kSourceItemId + i < kGoToTagId; ++i) {
        const SourceMenuItem& s = facts.sources[i];
        if (s.relation == relation) menu.push_back({.id = kSourceItemId + static_cast<int>(i), .title = s.title, .enabled = s.enabled});
    }
}

// The year and the BPM, a separator, the genres: one submenu, so they take one line however many there are.
std::vector<MenuItem> goToItems(const std::vector<GoToTag>& tags) {
    std::vector<MenuItem> menu;
    bool genres = false;
    for (std::size_t i = 0; i < tags.size() && kGoToTagId + i < kTrackMenuIdEnd; ++i) {
        const bool genre = tags[i].kind == BrowserLinks::LinkKind::Genre;
        if (genre && !genres && !menu.empty()) menu.push_back(separator());
        genres = genre;
        menu.push_back({.id = kGoToTagId + static_cast<int>(i), .title = tags[i].title});
    }
    return menu;
}

std::vector<MenuItem> sortItems(bool selectionOnly, bool enabled) {
    std::vector<MenuItem> menu;
    for (int i = 0; i < kSortEntryCount; ++i) menu.push_back({.id = (selectionOnly ? kSelectionSortEntryId : kSortEntryId) + i, .title = kSortEntries[i].title, .enabled = enabled});
    return menu;
}
}

std::span<const SortEntry> sortEntries() { return kSortEntries; }

std::optional<SortChoice> sortChoice(int id) {
    for (const bool selectionOnly : {false, true}) {
        const int index = id - (selectionOnly ? kSelectionSortEntryId : kSortEntryId);
        if (index >= 0 && index < kSortEntryCount) return SortChoice{&kSortEntries[index], selectionOnly};
    }
    return std::nullopt;
}

std::vector<MenuItem> trackMenu(const TrackMenuFacts& facts) {
    using enum TrackCommand;
    using SourceRelations::Relation;
    std::vector<MenuItem> menu;

    // What the source has of the album or artist is under Local's (S51); a radio is one track's.
    if (facts.album) menu.push_back(command(GoToAlbum, *facts.album));
    addSourceItems(menu, facts, Relation::Album);
    if (facts.artist) menu.push_back(command(GoToArtist, *facts.artist));
    addSourceItems(menu, facts, Relation::Artist);
    if (!facts.tags.empty()) menu.push_back(submenu(GoToMenu, "Go to", goToItems(facts.tags)));
    if (facts.tracks == 1) addSourceItems(menu, facts, Relation::Radio);
    if (!menu.empty()) menu.push_back(separator());

    if (facts.showInBrowser) {
        menu.push_back(command(ShowInBrowser, "Show in Browser"));
        menu.push_back(separator());
    }

    menu.push_back(command(ReloadInfo, "Reload Info"));
    if (facts.remove) menu.push_back(command(Remove, "Remove"));
    for (const std::string& title : facts.reloads) menu.push_back({.title = title, .enabled = false});
    menu.push_back(separator());

    // With two or more tracks selected the user means "sort these". The title says so, as a playlist can be too long to
    // see what gets sorted.
    const bool selectionOnly = facts.tracks > 1, sorts = facts.sort != SortMenuState::Hidden;
    if (sorts) menu.push_back(submenu(SortMenu, selectionOnly ? "Sort Selection" : "Sort", sortItems(selectionOnly, facts.sort == SortMenuState::Enabled)));
    if (facts.styles) menu.push_back(submenu(StyleMenu, kStyleMenuTitle, *facts.styles));
    if (facts.notes) menu.push_back(submenu(NoteMenu, "Add Note", *facts.notes));
    if (sorts || facts.styles || facts.notes) menu.push_back(separator());

    menu.push_back(command(HostCommands, {}));
    menu.push_back(separator());
    menu.push_back(command(FocusPlayingNow, "Focus Playing Now"));
    return menu;
}

std::uint64_t ReloadRows::begin(std::size_t tracks) {
    rows_.push_back({next_, tracks, false});
    return next_++;
}
void ReloadRows::end(std::uint64_t id) {
    for (Row& row : rows_) if (row.id == id) row.ended = true;
}
std::vector<std::string> ReloadRows::titles() {
    std::erase_if(rows_, [](const Row& row) { return row.ended; });
    std::vector<std::string> titles;
    // The host doesn't say how far it is.
    for (const Row& row : rows_) titles.push_back("Reloading: 0 / " + std::to_string(row.tracks));
    return titles;
}
JL_COMPONENT_END
