//
//  PanelTrackMenu.cpp
//  foo_simplaylist_mac
//

#include "PanelTrackMenu.h"

#include "ConfigStore.h"
#include "SDKGuard.h"
#include "SdkPlaylists.h"
#include "TrackLinks.h"
#include "common/Text.h"
#include "simplaylist/ConfigKeys.h"
#include "simplaylist/SearchHost.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

using BrowserLinks::LinkKind;
using SourceRelations::Relation;

std::vector<MenuItem> PanelTrackMenu::open(metadb_handle_list_cref tracks, const metadb_handle_ptr &clicked,
                                           std::optional<std::vector<MenuItem>> notes) {
    m_tracks = tracks;
    m_clicked = clicked;
    m_sources.clear();
    m_tags.clear();
    m_actions.clear();

    TrackMenuFacts facts;
    facts.tracks = m_tracks.get_count();
    if (m_clicked.is_valid() && m_host.panel.linksLive()) {
        facts.album = goToTitleOf(LinkKind::Album, m_clicked);
        facts.artist = goToTitleOf(LinkKind::Artist, m_clicked);
        const std::optional<search::TrackSource> source =
            m_host.panel.sourceOf(m_clicked->get_path(), m_clicked->get_subsong_index(), {Relation::Album, Relation::Artist, Relation::Radio});
        if (source) m_sources = sourceItemsOf(*source, m_clicked);
        m_tags = goToTagsOf(m_clicked);
    }
    facts.sources = m_sources;
    facts.tags = m_tags;
    // Only with a Browser panel the user can see, so that it never lands out of sight.
    facts.showInBrowser = m_host.commands.mayShowInBrowser() && m_host.panel.browserVisible();
    facts.remove = !m_host.commands.showsBrowser();
    facts.reloads = m_reloads.titles();
    facts.sort = m_host.commands.sortMenu();
    facts.styles = m_host.panel.styles();
    facts.notes = std::move(notes);
    return trackMenu(facts);
}

void PanelTrackMenu::hostCommandsMade(std::vector<MenuItem> &items) {
    const auto find = [&](TrackCommand id) {
        return std::find_if(items.begin(), items.end(), [&](const MenuItem &item) { return item.id == static_cast<int>(id); });
    };
    m_actions.clear();
    if (RowDecorators *decorators = m_host.panel.decorators()) m_actions = decorators->actions(m_tracks);
    if (!m_actions.empty()) {
        std::vector<MenuItem> theirs{{.kind = MenuItem::Kind::Separator}};
        for (size_t i = 0; i < m_actions.size() && kDecoratorActionId + i < kSourceItemId; i++) {
            theirs.push_back({.id = kDecoratorActionId + static_cast<int>(i), .title = m_actions[i].title, .enabled = m_actions[i].enabled});
        }
        if (const auto host = find(TrackCommand::HostCommands); host != items.end()) items.insert(host + 1, theirs.begin(), theirs.end());
    }
    const auto playing = playingTrack();
    if (const auto focus = find(TrackCommand::FocusPlayingNow); focus != items.end()) focus->enabled = playing && mayFocusPlayingIn(playing->first);
}

bool PanelTrackMenu::choose(int id) {
    if (const std::optional<SortChoice> choice = sortChoice(id)) {
        sort(*choice);
        return true;
    }
    const auto among = [&](int first, size_t count) { return id >= first && static_cast<size_t>(id - first) < count; };
    // Each what the item was made for, as running it may open another menu.
    if (among(kSourceItemId, m_sources.size())) {
        const SourceMenuItem item = m_sources[static_cast<size_t>(id - kSourceItemId)];
        runGuarded("Go to source", [&] { m_host.panel.navigate(wayToSource(item.provider, item.relation, m_clicked, false)); });
        return true;
    }
    if (among(kGoToTagId, m_tags.size())) {
        const GoToTag tag = m_tags[static_cast<size_t>(id - kGoToTagId)];
        runGuarded("Go to tag", [&] { m_host.panel.navigate(wayTo(tag.kind, tag.value, m_clicked)); });
        return true;
    }
    if (among(kDecoratorActionId, m_actions.size())) {
        const DecoratorAction action = m_actions[static_cast<size_t>(id - kDecoratorActionId)];
        if (RowDecorators *decorators = m_host.panel.decorators()) decorators->run(action.provider, action.id);
        return true;
    }
    switch (static_cast<TrackCommand>(id)) {
        case TrackCommand::GoToAlbum: runGuarded("Go to album", [&] { m_host.panel.navigate(wayTo(LinkKind::Album, {}, m_clicked)); }); return true;
        case TrackCommand::GoToArtist: runGuarded("Go to artist", [&] { m_host.panel.navigate(wayTo(LinkKind::Artist, {}, m_clicked)); }); return true;
        case TrackCommand::ShowInBrowser: m_host.panel.showSelectionInBrowser(); return true;
        case TrackCommand::ReloadInfo: reload(); return true;
        case TrackCommand::Remove: m_host.panel.removeSelection(); return true;
        case TrackCommand::FocusPlayingNow: runGuarded("Focus playing now", [&] { focusPlaying(); }); return true;
        case TrackCommand::None:
        case TrackCommand::GoToMenu:
        case TrackCommand::SortMenu:
        case TrackCommand::StyleMenu:
        case TrackCommand::HostCommands:
        case TrackCommand::NoteMenu:
        case TrackCommand::NoteAboveTrack:
        case TrackCommand::NoteAboveAlbum:
        case TrackCommand::NoteAtEnd:
        case TrackCommand::NoteOverTrack: break;
    }
    return false;
}

// Each runs on the playlist on screen while it's the panel's, with an undo point first (PanelCommands).
void PanelTrackMenu::sort(const SortChoice &choice) {
    const bool selectionOnly = choice.selectionOnly;
    switch (choice.entry->action) {
        case SortAction::Prompt: askPattern(selectionOnly); break;
        case SortAction::Randomize: runGuarded("Sort playlist", [&] { m_host.commands.sortPattern(std::nullopt, selectionOnly); }); break;
        case SortAction::Reverse: runGuarded("Sort playlist", [&] { m_host.commands.reverse(selectionOnly); }); break;
        case SortAction::Pattern: sortBy(choice.entry->pattern, selectionOnly); break;
    }
}

void PanelTrackMenu::sortBy(const std::string &pattern, bool selectionOnly) {
    runGuarded("Sort playlist", [&] { m_host.commands.sortPattern(pattern, selectionOnly); });
}

// The commands look the playlist up only once it's answered: the active one can change while it's open. The pattern is
// kept for the next time also when the panel has gone by then.
void PanelTrackMenu::askPattern(bool selectionOnly) {
    std::string last = text::decodeLikeNSString(simplaylist_config::getConfigString(simplaylist_config::kLastSortPattern, "")).value_or("");
    if (last.empty()) last = kSortPromptFirst;
    m_host.panel.askText({kSortPromptTitle, kSortPromptText, kSortPromptButton, kSortPromptCancel, std::move(last)},
                         [sort = m_life.guard([this, selectionOnly](const std::string &pattern) { sortBy(pattern, selectionOnly); })](
                             std::optional<std::string> answer) mutable {
                             if (!answer) return;
                             const std::string pattern(text::trim(*answer));
                             if (pattern.empty()) return;
                             simplaylist_config::setConfigString(simplaylist_config::kLastSortPattern, pattern.c_str());
                             sort(pattern);
                         });
}

// In the background, with no window of the host's. It doesn't say how far it is.
void PanelTrackMenu::reload() {
    if (m_tracks.get_count() == 0) return;
    const uint64_t row = m_reloads.begin(m_tracks.get_count());
    const Task ended = m_life.guard([this, row] { m_reloads.end(row); });
    Executor &executor = m_host.executor;
    metadb_io_v2::get()->load_info_async(m_tracks, metadb_io::load_info_force, core_api::get_main_window(),
                                         metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui,
                                         ::fb2k::makeCompletionNotify([ended, &executor](unsigned) { executor.postMain(ended); }));
}

std::optional<std::pair<size_t, size_t>> PanelTrackMenu::playingTrack() const {
    t_size playlist = SIZE_MAX, item = SIZE_MAX;
    if (!playlist_manager::get()->get_playing_item_location(&playlist, &item)) return std::nullopt;
    return std::pair<size_t, size_t>(playlist, item);
}

// In a panel that follows the active playlist, whichever playlist plays; in a bound panel only while it plays the
// playlist on screen.
bool PanelTrackMenu::mayFocusPlayingIn(size_t playlist) const {
    PlaylistViewportSession &session = m_host.session;
    if (session.followsActive()) return true;
    const std::optional<PlaylistRef> &current = session.current();
    return playlist != SIZE_MAX && current && session.target() == current && playlistIndexOf(*current) == playlist;
}

void PanelTrackMenu::focusPlaying() {
    const auto manager = playlist_manager::get();
    const auto playing = playingTrack();
    if (!playing || playing->first == SIZE_MAX || playing->second == SIZE_MAX) return;
    const auto [playlist, item] = *playing;
    const t_size count = manager->playlist_get_item_count(playlist);
    // As the menu was made: a bound panel's playlist may have stopped playing since.
    if (item >= count || !mayFocusPlayingIn(playlist)) return;

    // Also in a playlist that isn't active; the callbacks bring it to the list.
    manager->playlist_set_focus_item(playlist, item);
    bit_array_bittable selection(count);
    selection.set(item, true);
    manager->playlist_set_selection(playlist, pfc::bit_array_true(), selection);

    const std::optional<PlaylistRef> target = playlistRefAt(playlist);
    if (!target) return;
    PlaylistViewportSession &session = m_host.session;
    // A bound panel centres only its own playlist, on screen, and never makes another one active.
    if (!session.followsActive()) {
        if (target == session.current()) session.requestCenter(*target, item);
        return;
    }
    // Centred at once if it's on screen, otherwise once the playlist has opened, ahead of its saved anchor.
    if (session.requestCenter(*target, item)) manager->set_active_playlist(playlist);
}

JL_COMPONENT_END
