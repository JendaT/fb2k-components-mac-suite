#pragma once

#include <SDK/foobar2000.h>
#include "album_art/HeroSettings.h"

#include <mutex>

JL_COMPONENT_BEGIN(album_art)

// A panel, as foobar2000's callbacks see it. Every call comes on the main thread.
struct ArtPanel {
    virtual ~ArtPanel() = default;
    virtual void trackSourceChanged() = 0;                         // the track to show may have changed: the panel asks trackFor
    virtual void playingTrackInfoChanged() = 0;                    // its title or tags
    virtual void tracksChanged(metadb_handle_list_cref tracks) = 0;   // their tags; sorted by pointer
    virtual void artChanged(metadb_handle_list_cref tracks) = 0;   // their pictures; sorted by pointer
    virtual void drivesChanged() = 0;
    virtual void releaseTracksForQuit() = 0;                       // after the shutdown gate closed: let go of every track
};

// The panels and the playing track. No hop to the main thread takes a track along: each panel reads its track when it runs.
class ArtPanels {
public:
    static ArtPanels& instance();

    void add(const std::shared_ptr<ArtPanel>& panel);              // held weakly
    void remove(const ArtPanel* panel);

    metadb_handle_ptr trackFor(TrackSource source) const;          // may be empty

    void playingTrack(metadb_handle_ptr track);
    void stopped(play_control::t_stop_reason reason);
    void selectionChanged();
    void playingTrackInfoChanged();
    void tracksChanged(metadb_handle_list_cref tracks);
    // Main thread, after pictures were saved: the panels that show one of these tracks read them again, and foobar2000 tells
    // the other components to look at these tracks.
    void artChanged(metadb_handle_list_cref tracks);
    void drivesChanged();                                          // a drive came, or the computer woke up: main thread
    void shutdownForQuit();                                        // the playing track goes, and every panel releases its own

private:
    ArtPanels() = default;
    std::vector<std::shared_ptr<ArtPanel>> live() const;
    void setPlaying(metadb_handle_ptr track);
    metadb_handle_ptr playing() const;
    void postChanged();

    mutable std::mutex mutex_;
    std::vector<std::weak_ptr<ArtPanel>> panels_;
    metadb_handle_ptr playing_;
};

JL_COMPONENT_END
