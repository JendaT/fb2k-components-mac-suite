//
//  FileInfoReader.mm
//  foo_simplaylist_mac
//

#include "FileInfoReader.h"

#include "DragNativePath.h"

#include <algorithm>
#include <vector>

namespace simplaylist {

namespace {

std::vector<FileInfoWatch *> &liveWatches() {
    static std::vector<FileInfoWatch *> watches;
    return watches;
}

bool g_quitting = false;
size_t g_made = 0;

std::string textOf(const char *text) {
    return text ? std::string(text) : std::string();
}

// runGuarded's two catches around a C++ callable: a block would capture the callbacks' reference parameters as
// references (knowledge_base/16_BLOCKS_AND_CPP_REFERENCES.md). Nothing may escape into the host's frames.
template <typename F>
void guarded(const char *what, F &&body) {
    try {
        @try {
            body();
        } @catch (NSException *exception) {
            FB2K_console_formatter() << "[SimPlaylist] " << what << " failed: " << (exception.reason.UTF8String ?: "unknown");
        }
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] " << what << " failed: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] " << what << " failed: unknown exception";
    }
}

}  // namespace

fileinfo::TrackFacts readTrackFacts(const metadb_handle_ptr &track) {
    fileinfo::TrackFacts facts;
    if (!track.is_valid()) return facts;
    file_info_impl info;
    if (track->get_browse_info_merged(info)) {
        facts.infoLoaded = true;
        const size_t metas = info.meta_get_count();
        facts.metas.reserve(metas);
        for (size_t i = 0; i < metas; i++) {
            fileinfo::MetaField field;
            field.name = textOf(info.meta_enum_name(i));
            const size_t values = info.meta_enum_value_count(i);
            for (size_t v = 0; v < values; v++) field.values.push_back(textOf(info.meta_enum_value(i, v)));
            facts.metas.push_back(std::move(field));
        }
        const size_t infos = info.info_get_count();
        facts.infos.reserve(infos);
        for (size_t i = 0; i < infos; i++) {
            facts.infos.push_back({textOf(info.info_enum_name(i)), textOf(info.info_enum_value(i))});
        }
        facts.length = info.get_length();
        const replaygain_info gain = info.get_replaygain();
        if (gain.is_track_gain_present()) facts.trackGain = gain.m_track_gain;
        if (gain.is_album_gain_present()) facts.albumGain = gain.m_album_gain;
        if (gain.is_track_peak_present()) facts.trackPeak = gain.m_track_peak;
        if (gain.is_album_peak_present()) facts.albumPeak = gain.m_album_peak;
    }
    facts.path = textOf(track->get_path());
    facts.subsong = track->get_subsong_index();
    pfc::string8 native;
    foobar2000_io::filesystem::ptr reuse;
    if (dragNativePath(facts.path.c_str(), native, reuse) && native.get_ptr()[0] == '/') facts.nativePath = native.c_str();
    // What the metadb last saw of the file: no stat here.
    const t_filestats2 stats = track->get_stats2_();
    if (stats.m_size != filesize_invalid) facts.size = stats.m_size;
    facts.modified = stats.m_timestamp;
    return facts;
}

void readSelection(metadb_handle_list &out) {
    out.remove_all();
    ui_selection_manager_v2::get()->get_selection(out, ui_selection_manager_v2::flag_no_now_playing);
}

namespace {

class FileInfoSelectionCallback
    : public ui_selection_callback_impl_base_ex<ui_selection_manager_v2::flag_no_now_playing> {
public:
    explicit FileInfoSelectionCallback(const FileInfoEvents &events) : m_events(events) {}
    void on_selection_changed(metadb_handle_list_cref selection) override {
        if (!m_events.selection) return;
        guarded("File Info selection", [&] { m_events.selection(selection); });
    }

private:
    const FileInfoEvents &m_events;
};

class FileInfoPlaylistCallback : public playlist_callback_single_impl_base {
public:
    explicit FileInfoPlaylistCallback(const FileInfoEvents &events)
        : playlist_callback_single_impl_base(flag_on_item_focus_change | flag_on_playlist_switch), m_events(events) {}
    void on_item_focus_change(t_size, t_size) override { notify(); }
    void on_playlist_switch() override { notify(); }

private:
    void notify() {
        if (!m_events.focus) return;
        guarded("File Info focus", [&] { m_events.focus(); });
    }
    const FileInfoEvents &m_events;
};

class FileInfoPlayCallback : public play_callback_impl_base {
public:
    explicit FileInfoPlayCallback(const FileInfoEvents &events)
        : play_callback_impl_base(flag_on_playback_new_track | flag_on_playback_stop), m_events(events) {}
    void on_playback_new_track(metadb_handle_ptr) override { notify(); }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        // Another track starting: its new track follows.
        if (reason != play_control::stop_reason_starting_another) notify();
    }

private:
    void notify() {
        if (!m_events.playback) return;
        guarded("File Info playback", [&] { m_events.playback(); });
    }
    const FileInfoEvents &m_events;
};

class FileInfoMetadbCallback : public metadb_io_callback_dynamic_impl_base {
public:
    explicit FileInfoMetadbCallback(const FileInfoEvents &events) : m_events(events) {}
    void on_changed_sorted(metadb_handle_list_cref items, bool fromhook) override {
        // A display hook's: the file's info is as it was, only what titles format to changed (B.5).
        if (fromhook || !m_events.changed) return;
        guarded("File Info metadb", [&] { m_events.changed(items); });
    }

private:
    const FileInfoEvents &m_events;
};

}  // namespace

// Declared in the class, defined here: the four callbacks, made together and gone together.
struct FileInfoWatch::Callbacks {
    explicit Callbacks(const FileInfoEvents &events)
        : selection(events), playlist(events), play(events), metadb(events) {}
    FileInfoSelectionCallback selection;
    FileInfoPlaylistCallback playlist;
    FileInfoPlayCallback play;
    FileInfoMetadbCallback metadb;
};

FileInfoWatch::FileInfoWatch(FileInfoEvents events) : m_events(std::move(events)) {
    if (g_quitting) return;
    m_callbacks = std::make_unique<Callbacks>(m_events);
    liveWatches().push_back(this);
    g_made++;
}

FileInfoWatch::~FileInfoWatch() {
    detach();
}

void FileInfoWatch::detach() {
    auto &watches = liveWatches();
    watches.erase(std::remove(watches.begin(), watches.end(), this), watches.end());
    m_callbacks.reset();
}

bool FileInfoWatch::attached() const {
    return m_callbacks != nullptr;
}

void fileInfoQuit() {
    g_quitting = true;
    // A copy: detach takes each out of the list.
    const std::vector<FileInfoWatch *> watches = liveWatches();
    for (FileInfoWatch *watch : watches) watch->detach();
}

size_t fileInfoWatchCount() {
    return liveWatches().size();
}

size_t fileInfoWatchesMade() {
    return g_made;
}

}  // namespace simplaylist
