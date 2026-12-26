//
//  FileInfoReader.h
//  foo_simplaylist_mac
//
//  The File Info element's SDK side (display-profiles design B.2, B.3, B.5): a track's facts for FileInfoModel.h,
//  and the callbacks a panel listens to.
//
//  readTrackFacts reads cached info only, never the file (B.3): get_browse_info_merged, which adds browse info to the
//  primary info for streams and is false when neither is known; the location; the native path as a drag takes it
//  (DragNativePath.h: file:// off, or a mac-volume path's display text, with no resolve that could wait on a volume); the
//  size and modified time the metadb last saw (get_stats2_), timestamp 0 meaning unknown. get_full_info_ref, which reads
//  the file, is never called.
//
//  FileInfoWatch is one panel's four callbacks, registered when it is made and gone with it or at on_quit, whichever comes
//  first: the selection without the playing track mixed in (ui_selection_manager_v2::flag_no_now_playing), the active
//  playlist's focus and switch, a new track or a stop, and metadb changes that aren't a display hook's (p_fromhook). Each
//  hands its event to the panel on main, as the host calls them there. Nothing is registered while no File Info panel
//  exists, and nothing here acquires a ui_selection_holder: the panel only reads (B.2).
//
//  Main thread only.
//

#pragma once

#include "simplaylist/FileInfoModel.h"

#include <SDK/foobar2000.h>

#include <functional>
#include <memory>

JL_COMPONENT_BEGIN(simplaylist)

// Cached info only: no file is opened. An invalid handle gives empty facts.
fileinfo::TrackFacts readTrackFacts(const metadb_handle_ptr &track);

// The selection as the core holds it, without the playing track mixed in: the seed a new panel starts from.
void readSelection(metadb_handle_list &out);

struct FileInfoEvents {
    std::function<void(metadb_handle_list_cref)> selection;  // the new selection, in its order
    std::function<void()> focus;                             // the active playlist's focus moved, or another is active
    std::function<void()> playback;                          // a new track, or playback stopped
    std::function<void(metadb_handle_list_cref)> changed;    // tracks whose info changed, sorted by pointer
    std::function<void()> quit;                              // foobar2000 quits, after the last event: let go of its tracks
};

class FileInfoWatch {
public:
    // Registers the callbacks; after on_quit, registers none.
    explicit FileInfoWatch(FileInfoEvents events);
    ~FileInfoWatch();
    FileInfoWatch(const FileInfoWatch &) = delete;
    FileInfoWatch &operator=(const FileInfoWatch &) = delete;

    // The callbacks let go of; nothing more comes. on_quit does it for every watch.
    void detach();
    bool attached() const;
    void quit();  // detaches, then hands the quit on

    struct Callbacks;

private:
    FileInfoEvents m_events;
    std::unique_ptr<Callbacks> m_callbacks;
};

// on_quit (Main.mm): every watch detaches, and none made later registers anything.
void fileInfoQuit();

// The probe's count of live watches, and of all made since launch.
size_t fileInfoWatchCount();
size_t fileInfoWatchesMade();

JL_COMPONENT_END
