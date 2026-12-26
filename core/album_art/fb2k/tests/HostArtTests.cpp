#include "album_art/HostGate.h"
#include "album_art/fb2k/AlbumFolder.h"
#include "album_art/fb2k/ArtFetch.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/ArtworkGuid.h"
#include "album_art/fb2k/HostAlbum.h"
#include "album_art/fb2k/HostArt.h"
#include "album_art/fb2k/HostCover.h"
#include "album_art/fb2k/HostExecutor.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "fb2k/tests/FakeHost.h"

#include <SDK/album_art_helpers.h>
#include <SDK/metadb_info_container_impl.h>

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

TEST(coverStates) {
    host();
    World w;
    w.art.answers = {{{}, {"file://" + kFolder + "cover.jpg"}}};
    CHECK_EQ(w.state(), "has");
    CHECK_EQ(w.art.asked, 1);
    w.art.answers = {{{}, {kSong}}};                               // in its tags
    CHECK_EQ(w.state(), "has");
    w.art.answers = {{{}, {"file://C:\\stub.png"}}};
    CHECK_EQ(w.state(), "missing");
    w.art.answers = {{{}, {}}};
    CHECK_EQ(w.state(), "missing");
    w.art.answers = {{[] { throw exception_io(); }, {}}};
    CHECK_EQ(w.state(), "unreachable");
    w.art.answers = {{{}, {}, true}};                              // where it is from, isn't known
    CHECK_EQ(w.state(), "unreachable");
}

TEST(askedTwiceBeforeItIsMissing) {
    host();
    World w;
    w.art.answers = {{kNotFound, {}}};
    CHECK_EQ(w.state(), "missing");
    CHECK_EQ(w.art.asked, 2);
    w.art.asked = 0;
    w.art.answers = {{kNotFound, {}}, {{}, {"file://" + kFolder + "cover.jpg"}}};
    CHECK_EQ(w.state(), "has");
    w.disk.there.clear();
    w.art.answers = {{kNotFound, {}}};
    CHECK_EQ(w.state(), "unreachable");
    w.disk.broken = true;
    CHECK_EQ(w.state(), "unreachable");
}

TEST(anAbortIsNoAnswer) {
    host();
    World w;
    w.abort.abort();
    bool aborted = false;
    try {
        (void)coverState(w.track(), w.abort);
    } catch (const exception_aborted&) {
        aborted = true;
    }
    CHECK(aborted);
}

TEST(drives) {
    host();
    World w;
    CHECK(driveThere(w.track(), w.abort));
    w.disk.there = {"file://C:\\Music\\Album"};                    // the file was deleted
    CHECK(driveThere(w.track(), w.abort));
    w.disk.there.clear();
    CHECK(!driveThere(w.track(), w.abort));
    w.disk.broken = true;
    CHECK(!driveThere(w.track(), w.abort));
    CHECK(driveThere(w.track("http://radio.example/x"), w.abort));
}

TEST(theFolderOfATrack) {
    host();
    World w;
    for (const char* name : {"01.flac", "02.flac", "03 broken.flac", "disc.cue", "cover.jpg", "More\\04.flac"}) w.files->addFile(kFolder + name, "x");
    w.database.knows(kSong, 0, {{"ALBUM", "Record"}, {"TRACKNUMBER", "1/2"}});
    FolderFacts facts = readFolder(w.track(), *w.files, w.abort);
    CHECK(facts.listed && !facts.fromCueSheet && !facts.tooMany);
    CHECK_EQ(facts.files.size(), 3u);
    if (facts.files.size() != 3) return;
    CHECK_EQ(facts.files[0].location, kSong);
    CHECK_EQ(facts.files[0].info.album, "Record");
    CHECK_EQ(facts.files[0].number, 1);
    CHECK_EQ(facts.files[0].tracks, 1u);
    CHECK_EQ(facts.files[0].seconds, 60.0);
    CHECK_EQ(facts.files[1].info.title, "read 1");
    CHECK_EQ(facts.files[1].tracks, 3u);
    CHECK(facts.files[1].readable && !facts.files[2].readable);
    CHECK_EQ(w.inputs.opened, (Strings{"02.flac", "03 broken.flac"}));   // the database has the first

    w.database.knows(kSong, 0, {}, {{"cue_embedded", "yes"}});
    CHECK(readFolder(w.track(), *w.files, w.abort).fromCueSheet);
    CHECK(readFolder(w.track("file://" + kFolder + "disc.cue"), *w.files, w.abort).fromCueSheet);
    CHECK(!readFolder(w.track("http://radio.example/x"), *w.files, w.abort).listed);
    CHECK(!readFolder(w.track("file://C:\\Gone\\01.flac"), *w.files, w.abort).listed);
}

TEST(aFolderWithTooMany) {
    host();
    World w;
    for (int n = 0; n < 200; ++n) w.files->addFile(kFolder + std::to_string(1000 + n) + ".flac", "x");
    CHECK_EQ(readFolder(w.track(), *w.files, w.abort).files.size(), 200u);
    w.files->addFile(kFolder + "one more.flac", "x");
    w.inputs.opened.clear();
    const FolderFacts facts = readFolder(w.track(), *w.files, w.abort);
    CHECK(facts.tooMany && facts.files.empty());
    CHECK(w.inputs.opened.empty());
}

TEST(theAlbumOfASearch) {
    host();
    World w;
    for (const char* name : {"01.flac", "02.flac"}) {
        w.files->addFile(kFolder + name, "x");
        w.database.knows("file://" + kFolder + name, 0, {{"ARTIST", "Band"}, {"ALBUM", "Record"}, {"TITLE", name}, {"TRACKNUMBER", std::string(name).substr(0, 2)}});
    }
    const auto reader = makeAlbumReader(w.files);
    std::vector<std::string> answers;
    const auto read = [&](const std::string& location) {
        TrackInfo track;
        track.location = location;
        reader->read(track, [&](std::optional<AlbumFacts> album) { answers.push_back(album ? album->artist + "/" + album->album + "/" + std::to_string(album->tracks.size()) : "none"); });
    };
    read(kSong);
    CHECK(answers.empty());
    executor().runAll();
    CHECK_EQ(answers, (Strings{"Band/Record/2"}));
    read("http://radio.example/x");
    executor().runAll();
    CHECK_EQ(answers.back(), "none");

    // Only the last one answers, and none after a stop, however far it is.
    read(kSong);
    read("http://radio.example/x");
    executor().runAll();
    CHECK_EQ(answers.size(), 3u);
    CHECK_EQ(answers.back(), "none");
    read(kSong);
    executor().runWorkers();
    reader->stop();
    executor().runAll();
    CHECK_EQ(answers.size(), 3u);

    w.database.knows("file://" + kFolder + "02.flac", 0, {{"ARTIST", "Band"}, {"ALBUM", "Another"}});
    read(kSong);
    executor().runAll();
    CHECK_EQ(answers.back(), "none");
}

namespace {
struct Panel final : ArtPanel {
    metadb_handle_ptr track;
    int refreshed = 0, drives = 0;
    void trackSourceChanged() override {}
    void playingTrackInfoChanged() override {}
    void tracksChanged(metadb_handle_list_cref) override {}
    void artChanged(metadb_handle_list_cref tracks) override { refreshed += metadb_handle_list_helper::bsearch_by_pointer(tracks, track) < tracks.get_count(); }
    void drivesChanged() override { ++drives; }
    void releaseTracksForQuit() override {}
};
}  // namespace

TEST(afterASave) {
    host();
    World w;
    for (const char* name : {"01.flac", "02.flac", "disc.cue", "new.flac"}) w.files->addFile(kFolder + name, "x");
    w.database.knows(kSong, 0, {});
    for (const unsigned n : {1u, 2u}) w.database.knows("file://" + kFolder + "02.flac", n, {});
    w.database.knows("file://" + kFolder + "disc.cue", 1, {});
    const auto own = std::make_shared<Panel>(), beside = std::make_shared<Panel>(), other = std::make_shared<Panel>();
    own->track = w.track();
    beside->track = w.database.at_("file://" + kFolder + "02.flac", 2);
    other->track = w.track("file://C:\\Music\\Other\\01.flac");
    for (const auto& panel : {own, beside, other}) ArtPanels::instance().add(panel);
    const auto art = makeArtHost(w.files);
    std::vector<std::vector<ShownInstead>> answers;
    const auto answered = [&](std::vector<ShownInstead> a) { answers.push_back(std::move(a)); };

    TrackInfo track;
    track.location = kSong;
    track.file = kFolder + "01.flac";
    art->artSaved(track, {}, answered);                            // only into its tags
    CHECK_EQ(answers.size(), 1u);
    CHECK_EQ(w.refreshes.calls, (std::vector<Strings>{{"01.flac#0"}}));

    w.art.answers = {{{}, {kSong}}, {{}, {"file://" + kFolder + "back.jpg"}}};
    art->artSaved(track, {{ArtworkType::Front, kFolder + "cover.jpg"}, {ArtworkType::Back, kFolder + "back.jpg"}}, answered);
    CHECK_EQ(own->refreshed, 2);
    CHECK_EQ(answers.size(), 1u);                                  // not on the main thread
    executor().runAll();
    CHECK_EQ(answers.size(), 2u);
    CHECK((answers.back() == std::vector<ShownInstead>{{ArtworkType::Front, ""}}));
    CHECK_EQ(w.refreshes.calls.back(), (Strings{"02.flac#1", "02.flac#2", "disc.cue#1"}));   // not the one it doesn't know
    CHECK_EQ(own->refreshed, 2);
    CHECK_EQ(beside->refreshed, 1);
    CHECK_EQ(other->refreshed, 0);
    CHECK(w.inputs.opened.empty());

    ArtPanels::instance().drivesChanged();
    CHECK_EQ(other->drives, 1);

    // The quit
    const std::size_t before = w.refreshes.calls.size();
    art->artSaved(track, {{ArtworkType::Front, kFolder + "cover.jpg"}}, answered);
    hostShutdownGate().beginShutdown();
    executor().runAll();
    art->artSaved(track, {}, answered);
    ArtPanels::instance().drivesChanged();
    CHECK_EQ(answers.size(), 2u);
    CHECK_EQ(w.refreshes.calls.size(), before + 1);
    CHECK_EQ(other->drives, 1);
}
