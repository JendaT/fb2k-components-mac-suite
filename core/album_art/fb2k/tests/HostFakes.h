#pragma once

#include "album_art/fb2k/HostCover.h"
#include "album_art/fb2k/HostCovers.h"
#include "album_art/fb2k/HostExecutor.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "fb2k/tests/FakeHost.h"

#include <SDK/album_art_helpers.h>
#include <SDK/metadb_info_container_impl.h>

// foobar2000 with a disk, a database and pictures, for the programs here. Include it once in a program.

using namespace jl;
using namespace jl::album_art;

// Of foobar2000's shared.dll. The constructor and the destructor of uCallStackTracker, which notes for a crash report what is
// going on, and the comparison of tag names, which are ASCII here.
static void* noTracker(void* self) { return self; }
static int compareNames(const char* a, t_size aLength, const char* b, t_size bLength) noexcept { return pfc::stricmp_ascii_ex(a, strnlen(a, aLength), b, strnlen(b, bLength)); }
extern "C" {
extern void* const trackerBegins __asm__("__imp_??0uCallStackTracker@@QEAA@PEBD@Z");
extern void* const trackerEnds __asm__("__imp_??1uCallStackTracker@@QEAA@XZ");
extern void* const __imp_stricmp_utf8_ex;
void* const trackerBegins = reinterpret_cast<void*>(noTracker);
void* const trackerEnds = reinterpret_cast<void*>(noTracker);
void* const __imp_stricmp_utf8_ex = reinterpret_cast<void*>(compareNames);
}

namespace {

using Strings = std::vector<std::string>;

const std::string kFolder = "C:\\Music\\Album\\", kSong = "file://" + kFolder + "01.flac";

// The disk as foobar2000 sees it.
struct Disk : filesystem {
    std::set<std::string> there;                                   // files and folders
    bool broken = false;
    void use(const char* path) const {
        if (broken) throw exception_io();
        if (!there.contains(path)) throw exception_io_not_found();
    }
    bool get_canonical_path(const char* path, pfc::string_base& out) override { out = path; return is_our_path(path); }
    bool is_our_path(const char* path) override { return std::string_view(path).starts_with("file://"); }
    bool get_display_path(const char* path, pfc::string_base& out) override { out = path; return true; }
    void open(service_ptr_t<file>&, const char*, t_open_mode, abort_callback&) override { throw exception_io_denied(); }
    void remove(const char*, abort_callback&) override { throw exception_io_denied(); }
    void move(const char*, const char*, abort_callback&) override { throw exception_io_denied(); }
    bool is_remote(const char*) override { return false; }
    void get_stats(const char* path, t_filestats& stats, bool& writable, abort_callback&) override { use(path); stats = filestats_invalid; writable = false; }
    void create_directory(const char*, abort_callback&) override { throw exception_io_denied(); }
    void list_directory(const char* path, directory_callback&, abort_callback&) override { use(path); }
    bool supports_content_types() override { return false; }
};

// What it answers, one after the other; the last one stays.
struct Art : album_art_manager_v2 {
    struct Answer { std::function<void()> fails; Strings paths; bool pathsFail = false; };
    std::vector<Answer> answers;
    int asked = 0;

    struct Extractor : album_art_extractor_instance_v2 {
        Answer answer;
        album_art_data_ptr query(const GUID&, abort_callback&) override {
            if (answer.fails) answer.fails();
            return album_art_data_impl::g_create("x", 1);
        }
        album_art_path_list::ptr query_paths(const GUID&, abort_callback&) override {
            if (answer.pathsFail) throw exception_io();
            pfc::list_t<pfc::string8> paths;
            for (const std::string& p : answer.paths) paths.add_item(p.c_str());
            return new service_impl_t<album_art_path_list_impl>(paths);
        }
    };
    album_art_extractor_instance_v2::ptr open(metadb_handle_list_cref, const pfc::list_base_const_t<GUID>&, abort_callback&) override {
        const service_ptr_t<service_impl_t<Extractor>> e = new service_impl_t<Extractor>();
        e->answer = answers.at(std::min<std::size_t>(static_cast<std::size_t>(asked++), answers.size() - 1));
        return e;
    }
    album_art_extractor_instance_v2::ptr open_stub(abort_callback&) override { return {}; }
};

using Tags = std::map<std::string, std::string>;
struct Handle : metadb_handle {
    playable_location_impl location;
    metadb_info_container::ptr info;
    const playable_location& get_location() const override { return location; }
    bool get_info_ref(metadb_info_container::ptr& out) const override { out = info; return info.is_valid(); }

    // Not asked for.
    bool format_title(titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override { return false; }
    void metadb_lock() override {}
    void metadb_unlock() override {}
    t_filestats get_filestats() const override { return filestats_invalid; }
    bool is_info_loaded() const override { return info.is_valid(); }
    bool get_info(file_info&) const override { return false; }
    bool get_info_locked(const file_info*&) const override { return false; }
    bool is_info_loaded_async() const override { return false; }
    bool get_info_async(file_info&) const override { return false; }
    bool get_info_async_locked(const file_info*&) const override { return false; }
    void format_title_from_external_info(const file_info&, titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override {}
    bool format_title_nonlocking(titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override { return false; }
    void format_title_from_external_info_nonlocking(const file_info&, titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override {}
    bool get_browse_info(file_info&, t_filetimestamp&) const override { return false; }
    bool get_browse_info_locked(const file_info*&, t_filetimestamp&) const override { return false; }
    bool get_async_info_ref(metadb_info_container::ptr&) const override { return false; }
    void get_browse_info_ref(metadb_info_container::ptr&, metadb_info_container::ptr&) const override {}
    metadb_info_container::ptr get_info_ref() const override { return info; }
    metadb_info_container::ptr get_async_info_ref() const override { return {}; }
};

struct Database : metadb {
    std::map<std::pair<std::string, unsigned>, service_ptr_t<service_impl_t<Handle>>> all;
    void database_lock() override {}
    void database_unlock() override {}
    void handle_create(metadb_handle_ptr& out, const playable_location& at) override { out = at_(at.get_path(), at.get_subsong()); }
    service_ptr_t<service_impl_t<Handle>> at_(const std::string& path, unsigned subsong) {
        auto& one = all[{path, subsong}];
        if (one.is_empty()) {
            one = new service_impl_t<Handle>();
            one->location = make_playable_location(path.c_str(), subsong);
        }
        return one;
    }
    void knows(const std::string& path, unsigned subsong, const Tags& tags, const Tags& technical = {}) {
        file_info_impl info;
        for (const auto& [name, value] : tags) info.meta_set(name.c_str(), value.c_str());
        for (const auto& [name, value] : technical) info.info_set(name.c_str(), value.c_str());
        info.set_length(60);
        const service_ptr_t<service_impl_t<metadb_info_container_const_impl>> known = new service_impl_t<metadb_info_container_const_impl>();
        known->m_info = info;
        at_(path, subsong)->info = known;
    }
};

struct Refreshes : metadb_io {
    std::vector<Strings> calls;
    void dispatch_refresh(metadb_handle_list_cref tracks) override {
        Strings names;
        for (t_size i = 0; i < tracks.get_count(); ++i) names.push_back(std::string(pfc::string_filename_ext(tracks[i]->get_path())) + "#" + std::to_string(tracks[i]->get_subsong_index()));
        std::ranges::sort(names);
        calls.push_back(names);
    }

    // Not asked for.
    bool is_busy() override { return false; }
    bool is_updating_disabled() override { return false; }
    bool is_file_updating_blocked() override { return false; }
    void highlight_running_process() override {}
    t_load_info_state load_info_multi(metadb_handle_list_cref, t_load_info_type, fb2k::hwnd_t, bool) override { return load_info_success; }
    t_update_info_state update_info_multi(metadb_handle_list_cref, const pfc::list_base_const_t<file_info*>&, fb2k::hwnd_t, bool) override { return update_info_success; }
    t_update_info_state rewrite_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { return update_info_success; }
    t_update_info_state remove_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { return update_info_success; }
    void hint_multi(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info*>&, const pfc::list_base_const_t<t_filestats>&, const bit_array&) override {}
    void hint_multi_async(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info*>&, const pfc::list_base_const_t<t_filestats>&, const bit_array&) override {}
    void hint_reader(service_ptr_t<class input_info_reader>, const char*, abort_callback&) override {}
    void path_to_handles_simple(const char*, metadb_handle_list_ref) override {}
};

// Two formats: FLAC, and cue sheets.
struct Formats : input_entry {
    bool is_our_content_type(const char*) override { return false; }
    bool is_our_path(const char*, const char* extension) override { return pfc::stricmp_ascii(extension, "flac") == 0 || pfc::stricmp_ascii(extension, "cue") == 0; }
    void open_for_decoding(service_ptr_t<input_decoder>&, service_ptr_t<file>, const char*, abort_callback&) override {}
    void open_for_info_read(service_ptr_t<input_info_reader>&, service_ptr_t<file>, const char*, abort_callback&) override {}
    void open_for_info_write(service_ptr_t<input_info_writer>&, service_ptr_t<file>, const char*, abort_callback&) override {}
    void get_extended_data(service_ptr_t<file>, const playable_location&, const GUID&, mem_block_container&, abort_callback&) override {}
    unsigned get_flags() override { return 0; }
};
struct Reader : input_info_reader {
    t_uint32 get_subsong_count() override { return 3; }
    t_uint32 get_subsong(t_uint32 index) override { return index + 1; }
    void get_info(t_uint32 subsong, file_info& info, abort_callback&) override { info.meta_set("TITLE", ("read " + std::to_string(subsong)).c_str()); }
    t_filestats get_file_stats(abort_callback&) override { return filestats_invalid; }
};
struct Inputs : input_manager_v2 {
    Strings opened;
    service_ptr open(const GUID&, file::ptr, const char*, bool, abort_callback&, GUID*) override { throw exception_io(); }
    service_ptr open_v2(const GUID&, file::ptr, const char* path, bool, event_logger::ptr, abort_callback&, GUID*) override {
        opened.emplace_back(pfc::string_filename_ext(path));
        if (std::string_view(path).find("broken") != std::string_view::npos) throw exception_io_unsupported_format();
        return new service_impl_t<Reader>();
    }
};

template <class T, class Api> T& service() {
    static const service_ptr_t<service_impl_t<T>> only = [] {
        const service_ptr_t<service_impl_t<T>> made = new service_impl_t<T>();
        host().services.emplace_back(Api::class_guid, made);
        return made;
    }();
    return *only;
}

struct World {
    World() {
        disk.there = {kSong, "file://C:\\Music\\Album"};
        disk.broken = false;
        art.answers = {{}};
        art.asked = 0;
        database.all.clear();
        refreshes.calls.clear();
        inputs.opened.clear();
        (void)service<Formats, input_entry>();
    }
    metadb_handle_ptr track(const std::string& path = kSong) { return database.at_(path, 0); }
    std::string state(const std::string& path = kSong) {
        switch (coverState(track(path), abort)) {
            case CoverState::Has: return "has";
            case CoverState::Missing: return "missing";
            case CoverState::Unreachable: return "unreachable";
        }
        return "?";
    }
    Disk& disk = service<Disk, filesystem>();
    Art& art = service<Art, album_art_manager_v2>();
    Database& database = service<Database, metadb>();
    Refreshes& refreshes = service<Refreshes, metadb_io>();
    Inputs& inputs = service<Inputs, input_manager>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(nullptr, path::Style::Windows);
    abort_callback_impl abort;
};

ManualExecutor& executor() {
    static auto* const one = new ManualExecutor;
    return *one;
}
const auto kNotFound = [] { throw exception_album_art_not_found(); };

}  // namespace

Executor& jl::album_art::hostExecutor() { return executor(); }
void jl::album_art::postFetch(Task fetch) { executor().post(Priority::Utility, std::move(fetch)); }

namespace {

// The files of World and the platform's part of the automatic covers. Set before the first use, which keeps them.
struct FakeWriter : WriteHost {
    bool hasTrash(const std::string&) override { return false; }
    Result<std::string> moveToTrash(const std::string&) override { return Error{ErrorKind::Failed}; }
    bool writable(const std::string&) override { return true; }
    bool tagsTakePictures(const std::string&) override { return true; }
    EmbedReport embed(const std::string&, RemoteType, ByteView, WriteGate::Turn&) override { return {}; }
};
struct FakePrompts : Prompts {
    std::string asked;
    void ask(Prompt p, std::function<void(int)>) override { asked = p.message; }
};
struct FakeLog : Log {
    void line(std::string_view) override {}
};
std::shared_ptr<MemoryFiles> coverFiles = std::make_shared<MemoryFiles>(nullptr, path::Style::Windows);
std::shared_ptr<SettingsStore> coverSettings = makeMemorySettings();
std::shared_ptr<FakePrompts> coverPrompts = std::make_shared<FakePrompts>();

}  // namespace

CoverPlatform jl::album_art::coverPlatform() {
    const std::shared_ptr<Executor> shared(std::shared_ptr<void>(), &executor());
    const std::shared_ptr<Clock> clock(std::shared_ptr<void>(), &executor().clock());
    const auto log = std::make_shared<FakeLog>();
    return {.finder = std::make_shared<CoverFinder>([] { return ArtworkSources{}; }, std::make_shared<PictureLoader>(std::make_shared<FakeHttp>(), shared, nullptr), nullptr, shared, clock, log),
            .sources = [] { return std::set<std::string>{}; }, .online = [] { return true; }, .writer = std::make_shared<FakeWriter>(), .files = coverFiles, .settings = coverSettings,
            .clock = clock, .calendar = std::make_shared<FixedCalendar>(), .prompts = coverPrompts, .log = log, .folder = "C:\\profile"};
}
