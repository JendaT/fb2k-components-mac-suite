//
//  PanelTrackMenu.h
//  foo_simplaylist_mac
//
//  A panel's track menu: what it shows for the tracks it was opened for, and what a chosen item does. TrackMenu.h has the
//  items and their order. The host's own commands are the platform's to add and run.
//
//  Main thread.
//

#pragma once

#include "PanelView.h"
#include "RowDecorators.h"
#include "simplaylist/PanelCommands.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "simplaylist/TrackMenu.h"
#include "common/Executor.h"

#include <functional>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

namespace search { struct TrackSource; }

// The rest of the panel, as its menu needs it.
class TrackMenuPort {
public:
    virtual ~TrackMenuPort() = default;
    virtual bool linksLive() = 0;
    // The provider that has any of these of the track (SearchHost's sourceOfTrack). None for a library file.
    virtual std::optional<search::TrackSource> sourceOf(const std::string &location, uint32_t subsong,
                                                        const std::vector<SourceRelations::Relation> &asked) = 0;
    virtual void navigate(BrowserLinks::Navigation go) = 0;                 // no location: to nowhere
    virtual bool browserVisible() = 0;                                      // the user can see a Browser panel
    virtual std::optional<std::vector<MenuItem>> styles() = 0;              // the Display Style submenu's, whose ids are the panel's to run
    virtual RowDecorators *decorators() = 0;                                // null: none
    virtual void askText(TextPrompt prompt, std::function<void(std::optional<std::string>)> onMain) = 0;   // as PanelView's
    virtual void showSelectionInBrowser() = 0;                              // the list's selection as it is then
    virtual void removeSelection() = 0;
};

class PanelTrackMenu {
public:
    // All of it outlives this; the executor is never destroyed.
    struct Host {
        TrackMenuPort &panel;
        PlaylistViewportSession &session;
        PanelCommands &commands;
        Executor &executor;
    };
    explicit PanelTrackMenu(const Host &host) : m_host(host) {}
    PanelTrackMenu(const PanelTrackMenu &) = delete;
    PanelTrackMenu &operator=(const PanelTrackMenu &) = delete;

    // The items for these tracks, kept for what is chosen until the next menu. clicked: the one under the pointer, which
    // the Go to items are for; none on empty space. notes: the Add Note submenu's, whose ids are the panel's to run.
    // The host's commands go where TrackCommand::HostCommands is.
    std::vector<MenuItem> open(metadb_handle_list_cref tracks, const metadb_handle_ptr &clicked, std::optional<std::vector<MenuItem>> notes = {});
    // Once the host's commands are made: the decorators' actions behind theirs, and whether Focus Playing Now is enabled.
    void hostCommandsMade(std::vector<MenuItem> &items);
    // An item of the last menu. False: it isn't one of these, but a style's or a new note's.
    bool choose(int id);

private:
    void sort(const SortChoice &choice);
    void sortBy(const std::string &pattern, bool selectionOnly);
    void askPattern(bool selectionOnly);
    void reload();
    std::optional<std::pair<size_t, size_t>> playingTrack() const;  // its playlist and its place there
    bool mayFocusPlayingIn(size_t playlist) const;
    void focusPlaying();

    const Host m_host;
    metadb_handle_list m_tracks;
    metadb_handle_ptr m_clicked;
    std::vector<SourceMenuItem> m_sources;
    std::vector<GoToTag> m_tags;
    std::vector<DecoratorAction> m_actions;
    ReloadRows m_reloads;
    LifeToken m_life;
};

JL_COMPONENT_END
