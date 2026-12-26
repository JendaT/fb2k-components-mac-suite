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
        library.tracks = {"file:///nas/2", "file:///nas/4"};
        io.refreshed.clear();
    }
    Manager &manager = service<Manager, playlist_manager>();
    Playback &playback = service<Playback, playback_control>();
    Library &library = service<Library, library_manager>();
    TagReader &io = service<TagReader, metadb_io>();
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
    CHECK(f.io.refreshed == (std::vector<Strings>{{"file:///nas/1", "file:///nas/2", "file:///nas/4", "file:///nas/5"}}));
    CHECK_EQ(f.passes.size(), 1u);
    CHECK_EQ(f.passes[0].collected, 8u);
    CHECK_EQ(f.passes[0].unique, 5u);
    CHECK_EQ(f.passes[0].changed, 4u);

    // Only one is another now.
    published = snapshot(MirrorState::Ready, "/nas", {"1", "4"});
    f.refresh.schedule();
    f.executor->runAll();
    CHECK(f.io.refreshed.back() == Strings{"file:///nas/4"});

    // The same values: no pass at all.
    published = snapshot(MirrorState::Ready, "/nas", {"1", "4"});
    f.refresh.schedule();
    f.executor->runAll();
    CHECK_EQ(f.io.refreshed.size(), 2u);
    CHECK_EQ(f.passes.size(), 2u);

    // Another folder: the rows of the old one are emptied.
    published = snapshot(MirrorState::Ready, "/other", {"3"});
    f.refresh.schedule();
    f.executor->runAll();
    CHECK(f.io.refreshed.back() == (Strings{"file:///nas/1", "file:///nas/2", "file:///nas/4", "file:///nas/5", "file:///other/3"}));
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
    CHECK(f.io.refreshed.empty());
    f.executor->runAll();
    // One more pass for both, from what the first one was for.
    CHECK(f.io.refreshed == (std::vector<Strings>{{"file:///nas/1", "file:///nas/2", "file:///nas/4"}, {"file:///nas/2"}}));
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
    CHECK(f.io.refreshed.empty());
    CHECK(f.passes.empty());
}

TEST(tracksUnderTheShare) {
    Fixture f;
    CHECK_EQ(playlistTracksUnderShare(), 0u);
    published = snapshot(MirrorState::NotConnected, "/nas");
    CHECK_EQ(playlistTracksUnderShare(), 4u);
}
