//
//  PlaylistNotesService.h
//  foo_simplaylist_mac
//
//  PlaylistNotesStore.h on playlist_manager: the one store of every panel's note rows, and what PanelCallbacks.h tells it.
//  Main thread only.
//

#pragma once

#include "common/Executor.h"
#include "simplaylist/PlaylistEditHost.h"
#include "simplaylist/PlaylistNotesStore.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

// Never destroyed, so that work still queued at exit finds it.
class PlaylistNotesService final : private NotesHost {
public:
    // The executor outlives this. roleOf: SdkPlaylists::roleOf.
    PlaylistNotesService(Executor &executor, std::function<PlaylistRole(const PlaylistRef &)> roleOf)
        : m_executor(executor), m_roleOf(std::move(roleOf)) {}
    PlaylistNotesService(const PlaylistNotesService &) = delete;
    PlaylistNotesService &operator=(const PlaylistNotesService &) = delete;

    PlaylistNotesStore &store() { return m_store; }

    // From the callback that hears every playlist's item events, shown or not. None throws, and none writes.
    void itemsAdded(t_size playlist, t_size base, t_size count);
    void itemsRemoved(t_size playlist, const bit_array &mask, t_size oldCount);
    void itemsReordered(t_size playlist, const t_size *order, t_size count);
    void itemsReplaced(t_size playlist, const bit_array &mask);
    void playlistsRemoved();

    // on_quit, while that callback still listens.
    void flushForQuit();

private:
    bool exists(const PlaylistRef &ref) override;
    bool takesNotes(const PlaylistRef &ref) override { return m_roleOf(ref) == PlaylistRole::None; }
    std::unique_ptr<NoteTracks> tracks(const PlaylistRef &ref) override;
    bool hasProperty(const PlaylistRef &ref) override;
    std::string readProperty(const PlaylistRef &ref) override;
    void writeProperty(const PlaylistRef &ref, const std::string &bytes) override;
    void removeProperty(const PlaylistRef &ref) override;
    void later(double seconds, std::function<void()> work) override;
    void log(const std::string &line) override;

    Executor &m_executor;
    const std::function<PlaylistRole(const PlaylistRef &)> m_roleOf;
    TimerToken m_delayed;  // the store asks for one delay at a time
    PlaylistNotesStore m_store{*this};
};

JL_COMPONENT_END
