//
//  MirrorFieldTests.cpp
//  foo_plorg
//
//  The field, and which tracks foobar2000 is told to refresh after a new snapshot.
//

#include "plorg/fb2k/MirrorField.h"

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "plorg/fb2k/tests/FakeFoobar.h"

#include <algorithm>
#include <atomic>
#include <cstring>
#include <memory>
#include <string>

using namespace jl::plorg;

namespace {

struct Library : library_manager {
    metadb_handle_list tracks;
    void get_all_items(pfc::list_base_t<metadb_handle_ptr> &out) override { out.add_items(tracks); }

    // Not asked for.
    bool is_item_in_library(const metadb_handle_ptr &) override { return false; }
    bool is_item_addable(const metadb_handle_ptr &) override { return false; }
    bool is_path_addable(const char *) override { return false; }
    bool get_relative_path(const metadb_handle_ptr &, pfc::string_base &) override { return false; }
    void enum_items(enum_callback &) override {}
    void add_items(const pfc::list_base_const_t<metadb_handle_ptr> &) override {}
    void remove_items(const pfc::list_base_const_t<metadb_handle_ptr> &) override {}
    void add_items_async(const pfc::list_base_const_t<metadb_handle_ptr> &) override {}
    void on_files_deleted_sorted(const pfc::list_base_const_t<const char *> &) override {}
    bool is_library_enabled() override { return true; }
    void show_preferences() override {}
    void rescan() override {}
    void check_dead_entries(const pfc::list_base_t<metadb_handle_ptr> &) override {}
};

struct Refreshes : metadb_io {
    std::vector<Strings> calls;
    void dispatch_refresh(metadb_handle_list_cref tracks) override {
        Strings paths;
        for (size_t i = 0; i < tracks.get_count(); i++) paths.push_back(tracks[i]->get_path());
        std::ranges::sort(paths);
        calls.push_back(paths);
    }

    // Not asked for.
    bool is_busy() override { return false; }
    bool is_updating_disabled() override { return false; }
    bool is_file_updating_blocked() override { return false; }
    void highlight_running_process() override {}
    t_load_info_state load_info_multi(metadb_handle_list_cref, t_load_info_type, fb2k::hwnd_t, bool) override { return load_info_success; }
    t_update_info_state update_info_multi(metadb_handle_list_cref, const pfc::list_base_const_t<file_info *> &, fb2k::hwnd_t, bool) override { return update_info_success; }
    t_update_info_state rewrite_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { return update_info_success; }
    t_update_info_state remove_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { return update_info_success; }
    void hint_multi(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info *> &, const pfc::list_base_const_t<t_filestats> &, const bit_array &) override {}
    void hint_multi_async(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info *> &, const pfc::list_base_const_t<t_filestats> &, const bit_array &) override {}
    void hint_reader(service_ptr_t<class input_info_reader>, const char *, abort_callback &) override {}
    void path_to_handles_simple(const char *, metadb_handle_list_ref) override {}
};

struct FieldText : titleformat_text_out {
    std::string text;
    void write(const GUID &, const char *data, t_size length) override { text.append(data, strnlen(data, length)); }
};

std::shared_ptr<MirrorSnapshot> snapshot(MirrorState state, const std::string &folder, const Strings &present = {}) {
    auto out = std::make_shared<MirrorSnapshot>();
    out->state = state;
    MirrorPrefix prefix;
    CHECK(makePrefix(folder, prefix, jl::path::Style::Posix));
    out->prefixes = {prefix};
    if (state == MirrorState::Ready) {
        std::vector<uint64_t> keys;
        for (const std::string &p : present) keys.push_back(keyForRelativePath(p.c_str(), p.size()));
        std::ranges::sort(keys);
        out->index = std::make_shared<const std::vector<uint64_t>>(keys);
    }
    return out;
}

struct Fixture {
    Fixture() {
        published = nullptr;
        manager.all = {{"A", {"file:///nas/1", "file:///nas/2", "file:///nas/1"}, {}}, {"B", {"file:///other/3", "file:///nas/2"}, {}}};
        playback.track = nullptr;
        library.tracks.remove_all();
        library.tracks.add_item(handle(std::string("file:///nas/2")));
        library.tracks.add_item(handle(std::string("file:///nas/4")));
        io.calls.clear();
    }
    Manager &manager = service<Manager, playlist_manager>();
    Playback &playback = service<Playback, playback_control>();
    Library &library = service<Library, library_manager>();
    Refreshes &io = service<Refreshes, metadb_io>();
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::vector<MirrorRefresh::Pass> passes;
    MirrorRefresh refresh{{.executor = executor, .clock = clock, .passed = [this](const MirrorRefresh::Pass &p) { passes.push_back(p); }}};
    const std::string lane = "com.foobar2000.plorg.mirror-refresh";
};

std::string field(const std::string &path) {
    FieldText out;
    metadb_handle_ptr track = handle(path);
    const bool there = registered<metadb_display_field_provider>().process_field(0, track.get_ptr(), &out);
    return there ? out.text : "-";
}

} // namespace

TEST(fieldValues) {
    Fixture f;
    auto &provider = registered<metadb_display_field_provider>();
    CHECK_EQ(provider.get_field_count(), 1u);
    pfc::string8 name;
    provider.get_field_name(0, name);
    CHECK_EQ(name.c_str(), "plorg_mirror_status");
    CHECK_EQ(field("file:///nas/1"), "-");
    published = snapshot(MirrorState::Ready, "/nas", {"1"});
    CHECK_EQ(field("file:///nas/1"), mirrorValueText(MirrorValue::OnSSD));
    CHECK_EQ(field("file:///nas/2"), mirrorValueText(MirrorValue::NotOnSSD));
    CHECK_EQ(field("file:///other/3"), "-");
    FieldText out;
    CHECK(!provider.process_field(1, handle(std::string("file:///nas/1")).get_ptr(), &out));
    CHECK(!provider.process_field(0, nullptr, &out));
}

TEST(tracksWhoseValueChanged) {
    Fixture f;
    f.playback.track = handle(std::string("file:///nas/5"));
    published = snapshot(MirrorState::Ready, "/nas", {"1"});
    f.refresh.schedule();
    f.refresh.schedule();
    f.executor->runAll();
    CHECK(f.io.calls == (std::vector<Strings>{{"file:///nas/1", "file:///nas/2", "file:///nas/4", "file:///nas/5"}}));
    CHECK_EQ(f.passes.size(), 1u);
    CHECK_EQ(f.passes[0].collected, 8u);
    CHECK_EQ(f.passes[0].unique, 5u);
    CHECK_EQ(f.passes[0].changed, 4u);

    // Only one is another now.
    published = snapshot(MirrorState::Ready, "/nas", {"1", "4"});
    f.refresh.schedule();
    f.executor->runAll();
    CHECK(f.io.calls.back() == Strings{"file:///nas/4"});

    // The same values: no pass at all.
    published = snapshot(MirrorState::Ready, "/nas", {"1", "4"});
    f.refresh.schedule();
    f.executor->runAll();
    CHECK_EQ(f.io.calls.size(), 2u);
    CHECK_EQ(f.passes.size(), 2u);

    // Another folder: the rows of the old one are emptied.
    published = snapshot(MirrorState::Ready, "/other", {"3"});
    f.refresh.schedule();
    f.executor->runAll();
    CHECK(f.io.calls.back() == (Strings{"file:///nas/1", "file:///nas/2", "file:///nas/4", "file:///nas/5", "file:///other/3"}));
}

TEST(snapshotsDuringAPass) {
    Fixture f;
    published = snapshot(MirrorState::Ready, "/nas", {});
    f.refresh.schedule();
    f.executor->runMain();
    for (const char *present : {"1", "2"}) {
        published = snapshot(MirrorState::Ready, "/nas", {present});
        f.refresh.schedule();
        f.executor->runMain();
    }
    CHECK(f.io.calls.empty());
    f.executor->runAll();
    // One more pass for both, from what the first one was for.
    CHECK(f.io.calls == (std::vector<Strings>{{"file:///nas/1", "file:///nas/2", "file:///nas/4"}, {"file:///nas/2"}}));
}

TEST(nothingWhileQuitting) {
    Fixture f;
    published = snapshot(MirrorState::Ready, "/nas", {});
    f.refresh.schedule();
    f.executor->runMain();
    f.executor->runLane(f.lane);
    f.refresh.stop();
    f.executor->runAll();
    f.refresh.schedule();
    f.executor->runAll();
    CHECK(f.io.calls.empty());
    CHECK(f.passes.empty());
}

TEST(tracksUnderTheShare) {
    Fixture f;
    CHECK_EQ(playlistTracksUnderShare(), 0u);
    published = snapshot(MirrorState::NotConnected, "/nas");
    CHECK_EQ(playlistTracksUnderShare(), 4u);
}
