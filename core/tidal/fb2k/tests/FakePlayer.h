#pragma once
//
//  FakePlayer.h
//
//  foobar2000 as the part of the component that plays sees it: inputs of its
//  own, files on the network, the library, playlists, the settings and the
//  console. Everything in memory, and what happens is written down. For tests
//  on both platforms; include it once in a program.
//

#include <SDK/foobar2000.h>
#include <SDK/component.h>
#include <SDK/file_info_const_impl.h>
#include <SDK/metadb_info_container_impl.h>
#include "common/Numbers.h"
#include "tidal/FlacFromFmp4.h"
#include <algorithm>
#include <cmath>
#include <deque>
#include <fstream>
#include <map>
#include <mutex>
#include <thread>

JL_COMPONENT_BEGIN(tidal)
namespace player {

struct NetFile {                           // what the network has at an address
    std::string content;
    std::uint64_t shownSize = 5'000'000;   // filesize_invalid: not told
    std::string type;
    std::string refusal;                   // opening throws this
    std::size_t failsAt = SIZE_MAX;        // reading this byte throws failure
    std::string failure;
    std::string sizeFailure;               // asking for the size throws this
    bool abortsOnOpen = false;             // as a network layer that makes a text of an abort
};

/// What the test sets and what it reads. The writing is the test's own thread's; others only leave lines for later.
struct World {
    const std::thread::id mainThread = std::this_thread::get_id();
    std::string written;

    std::map<std::string, NetFile> files;              // by address without its query
    std::map<std::string, std::string> rejecting;      // inputs that reject every file, and why
    std::string seekRefusal;                           // the next seek of an inner decoder throws this
    bool canSeek = true;
    bool infoFails = false;
    std::string oddFailure;                            // the next run throws this, and it is no exception_io
    std::map<std::string, std::string> failing;        // the next such call of an inner decoder throws this, and it is no exception_io
    std::string innerAlbumArtist;                      // a tag of the file itself
    replaygain_info innerGain = replaygain_info_invalid;
    std::function<void()> onOpen;                      // while a file is being opened

    std::map<std::string, file_info_impl> stored;      // the library, by path
    std::vector<std::vector<std::string>> playlists;
    std::size_t playing = SIZE_MAX;                    // the playlist
    std::optional<std::pair<std::size_t, std::size_t>> playingAt;
    std::vector<std::string> queue;
    std::string playlistFailure;
    std::string hintFailure;
    std::function<void()> onHints;                     // on the thread that asks for a list of hints
    /// Tags being written. Nothing happens to them without it.
    std::function<void(const std::vector<std::string> &paths, const service_ptr_t<file_info_filter> &filter, t_uint32 flags, const completion_notify_ptr &done)> onTags;
    bool hasNoPaths = false;                           // no address can be made of a path
    std::string profile;                               // the folder

    void line(const std::string &s) { written += "  " + s + "\n"; }
    bool onMain() const { return std::this_thread::get_id() == mainThread; }

    void fromElsewhere(const std::string &s) {
        const std::lock_guard lock(mutex_);
        elsewhere_.push_back(s);
    }
    std::vector<std::string> takeElsewhere() {
        const std::lock_guard lock(mutex_);
        return std::exchange(elsewhere_, {});
    }

private:
    std::mutex mutex_;
    std::vector<std::string> elsewhere_;
};
inline World &world() {
    static World w;
    return w;
}

inline std::string withoutQuery(const std::string &url) { return url.substr(0, url.find('?')); }

// MARK: Files

struct NetStream : file {
    NetFile from;
    std::size_t at = 0;

    t_size read(void *out, t_size bytes, abort_callback &abort) override {
        abort.check();
        const std::size_t count = std::min<std::size_t>(bytes, from.content.size() - at);
        if (at + count > from.failsAt) pfc::throw_exception_with_message<exception_io>(from.failure.c_str());
        std::copy_n(from.content.data() + at, count, static_cast<char *>(out));
        at += count;
        return count;
    }
    void write(const void *, t_size, abort_callback &) override { throw exception_io_denied(); }
    t_filesize get_size(abort_callback &) override {
        if (!from.sizeFailure.empty()) pfc::throw_exception_with_message<exception_io>(from.sizeFailure.c_str());
        return from.shownSize;
    }
    t_filesize get_position(abort_callback &) override { return at; }
    void resize(t_filesize, abort_callback &) override { throw exception_io_denied(); }
    void seek(t_filesize to, abort_callback &) override {
        if (to > from.content.size()) throw exception_io_seek_out_of_range();
        at = static_cast<std::size_t>(to);
    }
    bool can_seek() override { return true; }
    bool get_content_type(pfc::string_base &out) override {
        out = from.type.c_str();
        return !from.type.empty();
    }
    void reopen(abort_callback &) override { at = 0; }
    bool is_remote() override { return true; }
    t_filetimestamp get_timestamp(abort_callback &) override { return filetimestamp_invalid; }
};

struct Network : filesystem {
    bool get_canonical_path(const char *path, pfc::string_base &out) override {
        out = world().hasNoPaths ? "" : path;
        return true;
    }
    bool is_our_path(const char *path) override { return std::string_view(path).starts_with("https://"); }
    bool get_display_path(const char *path, pfc::string_base &out) override { return get_canonical_path(path, out); }
    void open(service_ptr_t<file> &out, const char *path, t_open_mode, abort_callback &abort) override {
        World &w = world();
        w.line(std::string("open ") + path);
        if (w.onOpen) std::exchange(w.onOpen, nullptr)();
        const auto found = w.files.find(withoutQuery(path));
        if (found == w.files.end()) throw exception_io_not_found();
        if (found->second.abortsOnOpen) pfc::throw_exception_with_message<exception_io>("the user stopped it");
        abort.check();
        if (!found->second.refusal.empty()) pfc::throw_exception_with_message<exception_io>(found->second.refusal.c_str());
        const service_ptr_t<service_impl_t<NetStream>> stream = new service_impl_t<NetStream>();
        stream->from = found->second;
        out = stream;
    }
    void remove(const char *, abort_callback &) override {}
    void move(const char *, const char *, abort_callback &) override {}
    bool is_remote(const char *) override { return true; }
    void get_stats(const char *, t_filestats &, bool &, abort_callback &) override { throw exception_io_not_found(); }
    void create_directory(const char *, abort_callback &) override {}
    void list_directory(const char *, directory_callback &, abort_callback &) override {}
    bool supports_content_types() override { return true; }
};

// MARK: Inputs

/// One second of sound, whose samples are the bytes of the file.
inline constexpr unsigned kBytesPerSecond = 8;

/// A decoder of foobar2000's. The sound is what follows a FLAC header, what is in the boxes of an MP4 file, or all of
/// the file.
struct InnerDecoder : input_decoder {
    service_ptr_t<file> source;
    std::string name;
    bool isWhole = false;      // read at once, as an MP4 file
    std::string sound;         // when it is whole
    std::size_t at = 0;
    std::size_t start = 0;     // of the sound in the file

    static void failIfAsked(const char *call) {
        if (const auto why = world().failing.extract(call)) throw std::runtime_error(why.mapped());
    }

    void take(bool wantsFlac, abort_callback &abort) {
        std::string head(8, '\0');
        head.resize(source->read(head.data(), wantsFlac ? 4 : 8, abort));
        if (wantsFlac) {
            if (head != "fLaC") throw exception_io_unsupported_format();
            char info[38];
            if (source->read(info, sizeof info, abort) != sizeof info) throw exception_io_data_truncation();
            start = 42;
            return;
        }
        isWhole = head.size() == 8 && head.compare(4, 4, "ftyp") == 0;
        if (!isWhole) return source->reopen(abort);
        char part[64];
        while (const std::size_t n = source->read(part, sizeof part, abort)) head.append(part, n);
        sound = demuxed(head);
    }
    static std::string demuxed(const std::string &all) {
        std::string out(all.size(), '\0');
        std::size_t size = 0, count = 0;
        FlacFromFmp4 remux;
        while (remux.produce(reinterpret_cast<const std::uint8_t *>(all.data()), all.size(), true, reinterpret_cast<std::uint8_t *>(out.data()) + size,
                             out.size() - size, &count) == FlacFromFmp4::Status::Progress) size += count;
        return out.substr(42, size - 42);
    }

    t_uint32 get_subsong_count() override { return 1; }
    t_uint32 get_subsong(t_uint32) override { return 0; }
    void get_info(t_uint32 subsong, file_info &info, abort_callback &) override {
        if (world().infoFails) throw exception_io_data();
        info.set_length(isWhole ? static_cast<double>(sound.size()) / kBytesPerSecond : 0);
        info.info_set("codec", name.c_str());
        info.meta_set("TITLE", "from the file");
        info.meta_set("COMMENT", ("subsong " + std::to_string(subsong)).c_str());
        if (!world().innerAlbumArtist.empty()) info.meta_set("ALBUM ARTIST", world().innerAlbumArtist.c_str());
        info.set_replaygain(world().innerGain);
    }
    t_filestats get_file_stats(abort_callback &abort) override {
        failIfAsked("stats");
        return {source->get_size(abort), 1234};
    }
    void initialize(t_uint32 subsong, unsigned flags, abort_callback &) override {
        world().line(name + ": initialize " + std::to_string(subsong) + " flags " + std::to_string(flags));
        failIfAsked("initialize");
        at = 0;
        if (!isWhole) {
            abort_callback_dummy none;
            if (source->can_seek()) source->seek(start, none);
        }
    }
    bool run(audio_chunk &out, abort_callback &abort) override {
        abort.check();
        World &w = world();
        if (!w.oddFailure.empty()) throw std::runtime_error(std::exchange(w.oddFailure, {}));
        char bytes[kBytesPerSecond];
        std::size_t count = 0;
        if (isWhole) {
            count = std::min<std::size_t>(sizeof bytes, sound.size() - std::min(at, sound.size()));
            std::copy_n(sound.data() + std::min(at, sound.size()), count, bytes);
        } else {
            count = source->read(bytes, sizeof bytes, abort);
        }
        if (count == 0) return false;
        at += count;
        audio_sample samples[kBytesPerSecond];
        std::copy_n(bytes, count, samples);
        out.set_data(samples, count, 1, kBytesPerSecond);
        return true;
    }
    void seek(double to, abort_callback &abort) override {
        world().line(name + ": seek " + num::fixed(to, 2));
        failIfAsked("seek");
        if (!world().seekRefusal.empty()) {
            const std::string why = std::exchange(world().seekRefusal, {});
            if (why == "abort") throw exception_aborted();
            pfc::throw_exception_with_message<exception_io>(why.c_str());
        }
        at = static_cast<std::size_t>(std::llround(to * kBytesPerSecond));
        if (!isWhole) source->seek(start + at, abort);
    }
    bool can_seek() override { return world().canSeek; }
    bool get_dynamic_info(file_info &out, double &delta) override {
        failIfAsked("dynamic info");
        out.info_set_int("bitrate_dynamic", 321);
        delta = 0.5;
        return true;
    }
    bool get_dynamic_info_track(file_info &out, double &delta) override {
        failIfAsked("dynamic track info");
        out.meta_set("TITLE", "dynamic");
        delta = 0.25;
        return true;
    }
    void on_idle(abort_callback &) override {
        world().line(name + ": idle");
        failIfAsked("idle");
    }
};

struct Input : input_entry_v2 {
    std::string name;
    std::vector<std::string> extensions, types;
    bool wantsFlac = false;

    bool is_our_content_type(const char *type) override { return std::ranges::count(types, std::string(type)) > 0; }
    bool is_our_path(const char *, const char *extension) override { return std::ranges::count(extensions, std::string(extension)) > 0; }
    void open_for_decoding(service_ptr_t<input_decoder> &out, service_ptr_t<file> hint, const char *path, abort_callback &abort) override {
        World &w = world();
        pfc::string8 type;
        const std::string shownType = hint->get_content_type(type) ? type.c_str() : "-";
        w.line(name + ": opens " + path + " (" + shownType + ")");
        if (const auto why = w.rejecting.find(name); why != w.rejecting.end()) {
            char probe[4];
            (void)hint->read(probe, sizeof probe, abort);
            pfc::throw_exception_with_message<exception_io_unsupported_format>(why->second.c_str());
        }
        const service_ptr_t<service_impl_t<InnerDecoder>> made = new service_impl_t<InnerDecoder>();
        made->source = hint;
        made->name = name;
        abort_callback_dummy none;
        if (hint->can_seek()) hint->reopen(none);
        made->take(wantsFlac, abort);
        out = made;
    }
    void open_for_info_read(service_ptr_t<input_info_reader> &, service_ptr_t<file>, const char *, abort_callback &) override { throw exception_io_data(); }
    void open_for_info_write(service_ptr_t<input_info_writer> &, service_ptr_t<file>, const char *, abort_callback &) override { throw exception_io_data(); }
    void get_extended_data(service_ptr_t<file>, const playable_location &, const GUID &, mem_block_container &, abort_callback &) override {}
    unsigned get_flags() override { return 0; }
    GUID get_guid() override { return pfc::guid_null; }
    const char *get_name() override { return name.c_str(); }
    GUID get_preferences_guid() override { return pfc::guid_null; }
    bool is_low_merit() override { return false; }
};
inline service_ptr input(std::string name, std::vector<std::string> extensions, std::vector<std::string> types, bool wantsFlac) {
    const service_ptr_t<service_impl_t<Input>> made = new service_impl_t<Input>();
    made->name = std::move(name);
    made->extensions = std::move(extensions);
    made->types = std::move(types);
    made->wantsFlac = wantsFlac;
    return made;
}

// MARK: The library and the playlists

struct Handle : metadb_handle {
    playable_location_impl location;
    const playable_location &get_location() const override { return location; }
    bool get_info_ref(metadb_info_container::ptr &out) const override {
        const auto found = world().stored.find(location.get_path());
        if (found == world().stored.end()) return false;
        const service_ptr_t<service_impl_t<metadb_info_container_const_impl>> made = new service_impl_t<metadb_info_container_const_impl>();
        made->m_info = file_info_const_impl(found->second);
        made->m_stats.m_size = 77;
        out = made;
        return true;
    }

    // Not asked for.
    bool format_title(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override { return false; }
    void metadb_lock() override {}
    void metadb_unlock() override {}
    t_filestats get_filestats() const override { return filestats_invalid; }
    bool is_info_loaded() const override { return false; }
    bool get_info(file_info &) const override { return false; }
    bool get_info_locked(const file_info *&) const override { return false; }
    bool is_info_loaded_async() const override { return false; }
    bool get_info_async(file_info &) const override { return false; }
    bool get_info_async_locked(const file_info *&) const override { return false; }
    void format_title_from_external_info(const file_info &, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override {}
    bool format_title_nonlocking(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override { return false; }
    void format_title_from_external_info_nonlocking(const file_info &, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override {}
    bool get_browse_info(file_info &, t_filetimestamp &) const override { return false; }
    bool get_browse_info_locked(const file_info *&, t_filetimestamp &) const override { return false; }
    bool get_async_info_ref(metadb_info_container::ptr &) const override { return false; }
    void get_browse_info_ref(metadb_info_container::ptr &, metadb_info_container::ptr &) const override {}
    metadb_info_container::ptr get_info_ref() const override { return {}; }
    metadb_info_container::ptr get_async_info_ref() const override { return {}; }
};

/// One for each path, as foobar2000 has it. Any thread.
inline metadb_handle_ptr handleOf(const std::string &path) {
    static std::mutex mutex;
    static std::map<std::string, service_ptr_t<service_impl_t<Handle>>> all;
    const std::lock_guard lock(mutex);
    auto &out = all[path];
    if (out.is_empty()) {
        out = new service_impl_t<Handle>();
        out->location = make_playable_location(path.c_str(), 0);
    }
    return out;
}

struct Library : metadb {
    void database_lock() override {}
    void database_unlock() override {}
    void handle_create(metadb_handle_ptr &out, const playable_location &at) override { out = handleOf(at.get_path()); }
};

/// The info with all its tags, as lines.
inline std::vector<std::string> linesOf(const file_info &info) {
    std::vector<std::string> out;
    out.push_back("length " + num::fixed(info.get_length(), 3));
    for (t_size i = 0; i < info.meta_get_count(); ++i) {
        std::string tag = std::string(info.meta_enum_name(i)) + "=";
        for (t_size n = 0; n < info.meta_enum_value_count(i); ++n) tag += std::string(n ? " | " : "") + info.meta_enum_value(i, n);
        out.push_back(std::move(tag));
    }
    for (t_size i = 0; i < info.info_get_count(); ++i) out.push_back(std::string("<") + info.info_enum_name(i) + "> " + info.info_enum_value(i));
    const replaygain_info gain = info.get_replaygain();
    std::string gains;
    if (gain.is_track_gain_present()) gains += " track " + num::fixed(static_cast<double>(gain.m_track_gain), 3);
    if (gain.is_track_peak_present()) gains += " track peak " + num::fixed(static_cast<double>(gain.m_track_peak), 6);
    if (gain.is_album_gain_present()) gains += " album " + num::fixed(static_cast<double>(gain.m_album_gain), 3);
    if (gain.is_album_peak_present()) gains += " album peak " + num::fixed(static_cast<double>(gain.m_album_peak), 6);
    if (!gains.empty()) out.push_back("gain" + gains);
    return out;
}

/// Hints reach the library when they are done, written down on whichever thread they were made.
struct Hints : metadb_hint_list {
    std::vector<std::pair<std::string, file_info_impl>> all;
    std::vector<std::string> notes;
    void add_hint(metadb_handle_ptr const &track, const file_info &info, const t_filestats &stats, bool isFresh) override {
        all.emplace_back(track->get_path(), info);
        notes.push_back(std::string("hint for ") + track->get_path() + (isFresh ? ", fresh" : ", not fresh") +
                        (stats.m_size == filesize_invalid ? ", no size" : ", size " + std::to_string(stats.m_size)));
    }
    void add_hint_reader(const char *, service_ptr_t<input_info_reader> const &, abort_callback &) override {}
    void on_done() override {
        for (std::size_t i = 0; i < all.size(); ++i) {
            world().line(notes[i]);
            for (const std::string &tag : linesOf(all[i].second)) world().line("  " + tag);
            world().stored[all[i].first] = all[i].second;
        }
        world().line("hints done");
    }
};

struct LibraryIo : metadb_io_v2 {
    metadb_hint_list::ptr create_hint_list() override {
        if (const auto arrived = world().onHints) arrived();
        if (!world().hintFailure.empty()) throw std::runtime_error(world().hintFailure);
        return new service_impl_t<Hints>();
    }
    void load_info_async(metadb_handle_list_cref tracks, t_load_info_type type, fb2k::hwnd_t, t_uint32 flags, completion_notify_ptr) override {
        std::string out = "reads the info of";
        for (t_size i = 0; i < tracks.get_count(); ++i) out += std::string(" ") + tracks[i]->get_path();
        world().line(out + ", type " + std::to_string(type) + " flags " + std::to_string(flags));
    }
    void update_info_async(metadb_handle_list_cref tracks, service_ptr_t<file_info_filter> filter, fb2k::hwnd_t, t_uint32 flags, completion_notify_ptr done) override {
        std::vector<std::string> paths;
        for (t_size i = 0; i < tracks.get_count(); ++i) paths.push_back(tracks[i]->get_path());
        if (world().onTags) world().onTags(paths, filter, flags, done);
    }

    // Not asked for.
    bool is_busy() override { return false; }
    bool is_updating_disabled() override { return false; }
    bool is_file_updating_blocked() override { return false; }
    void highlight_running_process() override {}
    t_load_info_state load_info_multi(metadb_handle_list_cref, t_load_info_type, fb2k::hwnd_t, bool) override { return load_info_aborted; }
    t_update_info_state update_info_multi(metadb_handle_list_cref, const pfc::list_base_const_t<file_info *> &, fb2k::hwnd_t, bool) override { return update_info_aborted; }
    t_update_info_state rewrite_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { return update_info_aborted; }
    t_update_info_state remove_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { return update_info_aborted; }
    void hint_multi(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info *> &, const pfc::list_base_const_t<t_filestats> &, const bit_array &) override {}
    void hint_multi_async(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info *> &, const pfc::list_base_const_t<t_filestats> &, const bit_array &) override {}
    void hint_reader(service_ptr_t<input_info_reader>, const char *, abort_callback &) override {}
    void path_to_handles_simple(const char *, metadb_handle_list_ref) override {}
    void dispatch_refresh(metadb_handle_list_cref) override {}
    void rewrite_info_async(metadb_handle_list_cref, fb2k::hwnd_t, t_uint32, completion_notify_ptr) override {}
    void remove_info_async(metadb_handle_list_cref, fb2k::hwnd_t, t_uint32, completion_notify_ptr) override {}
};

/// On any version of the service.
template <class Manager> struct PlaylistsOn : Manager {
    void use() const {
        if (!world().playlistFailure.empty()) throw std::runtime_error(world().playlistFailure);
    }
    t_size get_playlist_count() override { return world().playlists.size(); }
    t_size get_playing_playlist() override { return world().playing; }
    t_size playlist_get_item_count(t_size i) override { return world().playlists.at(i).size(); }
    void playlist_enum_items(t_size i, playlist_manager::enum_items_callback &callback, const bit_array &mask) override {
        for (std::size_t row = 0; row < world().playlists.at(i).size(); ++row) {
            if (mask.get(row) && !callback.on_item(row, handleOf(world().playlists[i][row]), false)) return;
        }
    }
    bool get_playing_item_location(t_size *playlist, t_size *item) override {
        if (!world().playingAt) return false;
        *playlist = world().playingAt->first;
        *item = world().playingAt->second;
        return true;
    }
    t_size queue_get_count() override {
        use();
        return world().queue.size();
    }
    void queue_get_contents(pfc::list_base_t<t_playback_queue_item> &out) override {
        for (const std::string &path : world().queue) {
            t_playback_queue_item item;
            item.m_handle = handleOf(path);
            item.m_playlist = item.m_item = pfc_infinite;
            out.add_item(item);
        }
    }

    // Not asked for.
    t_size get_active_playlist() override { return pfc_infinite; }
    void set_active_playlist(t_size) override {}
    void set_playing_playlist(t_size) override {}
    bool remove_playlists(const bit_array &) override { return false; }
    t_size create_playlist(const char *, t_size, t_size) override { return pfc_infinite; }
    bool reorder(const t_size *, t_size) override { return false; }
    bool playlist_get_name(t_size, pfc::string_base &) override { return false; }
    t_size playlist_get_focus_item(t_size) override { return pfc_infinite; }
    bool playlist_reorder_items(t_size, const t_size *, t_size) override { return false; }
    void playlist_set_selection(t_size, const bit_array &, const bit_array &) override {}
    bool playlist_remove_items(t_size, const bit_array &) override { return false; }
    bool playlist_replace_item(t_size, t_size, const metadb_handle_ptr &) override { return false; }
    void playlist_set_focus_item(t_size, t_size) override {}
    t_size playlist_insert_items(t_size, t_size, const pfc::list_base_const_t<metadb_handle_ptr> &, const bit_array &) override { return pfc_infinite; }
    void playlist_ensure_visible(t_size, t_size) override {}
    bool playlist_rename(t_size, const char *, t_size) override { return false; }
    void playlist_undo_backup(t_size) override {}
    bool playlist_undo_restore(t_size) override { return false; }
    bool playlist_redo_restore(t_size) override { return false; }
    bool playlist_is_undo_available(t_size) override { return false; }
    bool playlist_is_redo_available(t_size) override { return false; }
    void playlist_item_format_title(t_size, t_size, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *,
                                    playback_control::t_display_level) override {}
    bool playlist_sort_by_format(t_size, const char *, bool) override { return false; }
    void on_files_deleted_sorted(const pfc::list_base_const_t<const char *> &) override {}
    void on_files_moved_sorted(const pfc::list_base_const_t<const char *> &, const pfc::list_base_const_t<const char *> &) override {}
    bool playlist_lock_install(t_size, const service_ptr_t<playlist_lock> &) override { return false; }
    bool playlist_lock_uninstall(t_size, const service_ptr_t<playlist_lock> &) override { return false; }
    bool playlist_lock_is_present(t_size) override { return false; }
    bool playlist_lock_query_name(t_size, pfc::string_base &) override { return false; }
    bool playlist_lock_show_ui(t_size) override { return false; }
    t_uint32 playlist_lock_get_filter_mask(t_size) override { return 0; }
    t_size playback_order_get_count() override { return 0; }
    const char *playback_order_get_name(t_size) override { return ""; }
    GUID playback_order_get_guid(t_size) override { return pfc::guid_null; }
    t_size playback_order_get_active() override { return 0; }
    void playback_order_set_active(t_size) override {}
    void queue_remove_mask(bit_array const &) override {}
    void queue_add_item_playlist(t_size, t_size) override {}
    void queue_add_item(metadb_handle_ptr) override {}
    t_size queue_find_index(t_playback_queue_item const &) override { return pfc_infinite; }
    void register_callback(playlist_callback *, unsigned) override {}
    void register_callback(playlist_callback_single *, unsigned) override {}
    void unregister_callback(playlist_callback *) override {}
    void unregister_callback(playlist_callback_single *) override {}
    void modify_callback(playlist_callback *, unsigned) override {}
    void modify_callback(playlist_callback_single *, unsigned) override {}
    bool playlist_execute_default_action(t_size, t_size) override { return false; }
};
using Playlists = PlaylistsOn<playlist_manager>;

// MARK: The program

struct Settings : fb2k::configStore {
    std::mutex mutex;
    std::map<std::string, std::int64_t> ints;
    std::map<std::string, std::string> strings;
    fb2k::objRef acquireTransactionScope() override { return fb2k::string::stringWithString("scope"); }
    void commitBlocking() override {}
    int64_t getConfigInt(const char *name, int64_t otherwise) override {
        const std::lock_guard lock(mutex);
        const auto found = ints.find(name);
        return found == ints.end() ? otherwise : found->second;
    }
    void setConfigInt(const char *name, int64_t value) override {
        const std::lock_guard lock(mutex);
        ints[name] = value;
    }
    void deleteConfigInt(const char *) override {}
    fb2k::stringRef getConfigString(const char *name, fb2k::stringRef otherwise) override {
        const std::lock_guard lock(mutex);
        const auto found = strings.find(name);
        return found == strings.end() ? otherwise : fb2k::makeString(found->second.c_str());
    }
    void setConfigString(const char *name, const char *value) override {
        const std::lock_guard lock(mutex);
        strings[name] = value;
    }
    void deleteConfigString(const char *) override {}
    fb2k::memBlockRef getConfigBlob(const char *, fb2k::memBlockRef otherwise) override { return otherwise; }
    void setConfigBlob(const char *, const void *, size_t) override {}
    void setConfigBlob(const char *, fb2k::memBlockRef) override {}
    void deleteConfigBlob(const char *) override {}
    double getConfigFloat(const char *, double otherwise) override { return otherwise; }
    void setConfigFloat(const char *, double) override {}
    void deleteConfigFloat(const char *) override {}
    void addNotify(const char *, fb2k::configStoreNotify *) override {}
    void removeNotify(const char *, fb2k::configStoreNotify *) override {}
    void callNotify(const char *) override {}
    fb2k::arrayRef listDomainValues(const char *, bool) override { return fb2k::arrayMutable::empty()->makeConst(); }
};

/// The lines of the parts below that have tests of their own, and the times.
inline bool isNoise(const std::string &line) {
    if (line.find(" quality fields: ") != std::string::npos) return true;
    for (const char *start : {"API request: ", "StreamCache ", "Playback info: ", "Manifest", "DASH SegmentTemplate: ", "DASH manifest",
                              "DASH prefetch", "BTS manifest", "Using direct URL", "Retrying ",
                              "parseURL: ", "getMetadataForTrackID: ", "Trying quality "}) {
        if (line.starts_with(start)) return true;
    }
    return false;
}
inline std::string withoutTimes(std::string line) {
    const bool isTiming = line.starts_with("Open timing for track ") || line.starts_with("Decoder initialize for track ");
    if (!isTiming) return line;
    std::string out = line.substr(0, line.find(": "));
    for (std::size_t i = out.size(); i < line.size(); ++i) {
        if (line[i] < '0' || line[i] > '9') out += line[i];
        else if (out.back() != 'N') out += 'N';
    }
    return out;
}

struct Console : console_receiver {
    void print(const char *message, t_size length) override {
        std::string line(message, strnlen(message, length));
        while (line.ends_with('\n')) line.pop_back();
        const std::string mark = line.starts_with("Error: ") ? "E " : "";
        for (const std::string_view start : {"Error: ", "[Tidal] "}) {
            if (line.starts_with(start)) line.erase(0, start.size());
        }
        if (isNoise(line)) return;
        if (world().onMain()) world().line("log " + mark + withoutTimes(line));
        else if (line.starts_with("Prefetch")) world().fromElsewhere("log " + mark + line);
    }
};

struct Program final : foobar2000_api {
    /// Services by class. Filled before the SDK starts: it keeps pointers to them.
    std::deque<std::pair<GUID, std::vector<service_ptr>>> services;
    void add(const GUID &id, service_ptr made) {
        for (auto &[kind, all] : services) {
            if (kind == id) return all.push_back(std::move(made));
        }
        services.push_back({id, {std::move(made)}});
    }

    service_class_ref service_enum_find_class(const GUID &id) override {
        for (const auto &kind : services) {
            if (kind.first == id) return &kind;
        }
        return nullptr;
    }
    static const std::vector<service_ptr> &of(service_class_ref c) { return static_cast<const std::pair<GUID, std::vector<service_ptr>> *>(c)->second; }
    bool service_enum_create(service_ptr_t<service_base> &out, service_class_ref c, t_size i) override {
        if (!c || i >= of(c).size()) return false;
        out = of(c)[i];
        return true;
    }
    t_size service_enum_get_count(service_class_ref c) override { return c ? of(c).size() : 0; }
    fb2k::hwnd_t get_main_window() override { return nullptr; }
    bool assert_main_thread() override { return true; }
    bool is_main_thread() override { return world().onMain(); }
    bool is_shutting_down() override { return false; }
    const char *get_profile_path() override { return world().profile.c_str(); }
    bool is_initializing() override { return false; }
    bool is_portable_mode_enabled() override { return false; }
    bool is_quiet_mode_enabled() override { return false; }
};
inline Program &program() {
    static Program p;
    return p;
}

/// The component's services of this kind, in the order of its list.
template <class T> std::vector<service_ptr_t<T>> registered(foobar2000_client &component) {
    std::vector<service_ptr_t<T>> out;
    for (auto *factory = component.get_service_list(); factory; factory = factory->__internal__next) {
        if (factory->get_class_guid() != T::class_guid) continue;
        service_ptr made;
        factory->instance_create(made);
        out.push_back(service_ptr_t<T>(static_cast<T *>(made.get_ptr())));
    }
    return out;
}

/// Everything above, and the component's own input among foobar2000's.
inline void startProgram(foobar2000_client &component) {
    Program &p = program();
    world();
    p.add(console_receiver::class_guid, new service_impl_t<Console>());
    p.add(fb2k::configStore::class_guid, new service_impl_t<Settings>());
    p.add(filesystem::class_guid, new service_impl_t<Network>());
    p.add(metadb::class_guid, new service_impl_t<Library>());
    p.add(metadb_io::class_guid, new service_impl_t<LibraryIo>());
    p.add(playlist_manager::class_guid, new service_impl_t<Playlists>());
    p.add(input_entry::class_guid, input("MP4 Demuxer", {"m4a", "mp4"}, {"audio/mp4"}, false));
    p.add(input_entry::class_guid, input("MP4 Stream Demuxer", {"m4a", "mp4"}, {}, false));
    p.add(input_entry::class_guid, input("FLAC Decoder", {"flac"}, {"audio/flac"}, true));
    p.add(input_entry::class_guid, input("FLAC by type", {}, {"audio/flac", "audio/x-flac"}, true));
    p.add(input_entry::class_guid, input("EAC3 Decoder", {}, {"audio/eac3"}, false));
    for (const auto &own : registered<input_entry>(component)) p.add(input_entry::class_guid, own);
}

// MARK: Recorded text

/// By scenario.
inline std::map<std::string, std::vector<std::string>> readRecorded(const std::string &path) {
    std::map<std::string, std::vector<std::string>> out;
    std::ifstream in(path, std::ios::binary);
    std::string line, name;
    while (std::getline(in, line)) {
        if (line.starts_with("== ")) name = line.substr(3);
        else if (!line.starts_with("#")) out[name].push_back(line);
        if (line.starts_with("== ")) out[name];
    }
    return out;
}
inline std::vector<std::string> writtenLines(const std::string &written) {
    std::vector<std::string> out;
    for (std::size_t at = 0; at < written.size();) {
        const std::size_t end = written.find('\n', at);
        out.push_back(written.substr(at, end - at));
        at = end + 1;
    }
    return out;
}
/// Where what is written differs from the recorded lines, or nothing.
inline std::string firstDifference(const std::string &scenario, const std::string &written, const std::vector<std::string> &recorded) {
    const std::vector<std::string> lines = writtenLines(written);
    for (std::size_t i = 0; i < std::max(lines.size(), recorded.size()); ++i) {
        const std::string is = i < lines.size() ? lines[i] : "(nothing)", was = i < recorded.size() ? recorded[i] : "(nothing)";
        if (is != was) return scenario + ", line " + std::to_string(i + 1) + ":\n    " + is + "\n    not\n    " + was;
    }
    return "";
}

}
JL_COMPONENT_END
