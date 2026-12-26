//
//  FoobarLinksTests.cpp
//  foo_plorg
//
//  foobar2000's tracks for playlist links, and what its callbacks bring to LinkEngine.
//

#include "plorg/fb2k/FoobarLinks.h"

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "fb2k/SdkServices.h"
#include "plorg/PlorgSettings.h"
#include "plorg/TraktorSync.h"
#include "plorg/fb2k/FoobarPlaylists.h"
#include "plorg/fb2k/tests/FakeFoobar.h"
#include "plorg/tests/FakeDisk.h"

#include <SDK/metadb_info_container_impl.h>

#include <memory>
#include <stdexcept>
#include <string>

using namespace jl::plorg;

namespace {

const jl::Uuid kFirst = *jl::Uuid::parse("00112233-4455-6677-8899-AABBCCDDEEFF");

struct NoFile final : TreeFile {
    std::string path() override { return ""; }
    std::optional<std::string> load() override { return "tree:\n  - playlist: \"A\"\n"; }
    void save(const std::string &) override {}
};

// Its playlist always holds what foobar2000's does. Notes what it is asked to read.
struct Remote final : LinkRemote {
    explicit Remote(std::string &log) : log(log) {}
    std::string &log;
    std::string kind() const override { return "traktor"; }
    std::string displayName() const override { return "Traktor"; }
    bool allowsDuplicates() const override { return true; }
    void start(Events) override {}
    void stop() override {}
    void settingsChanged() override {}
    WhyNot whyNotWritable() override { return std::nullopt; }
    std::string statusText() override { return ""; }
    void refreshStatus(std::function<void()> done) override { done(); }
    void loadTree(std::function<void(std::shared_ptr<const RemoteNode>, const WhyNot &)>) override {}
    std::string newRemoteId() override { return ""; }
    WhyNot whyNotName(const std::string &) override { return std::nullopt; }
    void suggestRules(LinkReadJobPtr, std::function<void(const std::vector<FolderRule> &, const WhyNot &)>) override {}
    void read(LinkReadJobPtr job, std::function<void(LinkReadResultPtr)> done) override {
        const auto result = std::make_shared<LinkReadResult>();
        log += "read, library " + std::to_string(job->libraryGeneration);
        for (const LinkReadRequest &request : job->requests) {
            LinkRead &read = result->links[request.link.linkId];
            read.state = LinkRead::State::Read;
            read.remoteNatives = read.hubIds = read.remoteIds = request.hub;
            for (const auto &item : request.link.baseHub) log += ' ' + item.native;
        }
        log += '\n';
        done(result);
    }
    void write(std::vector<LinkWrite>, std::shared_ptr<LinkSession>, std::function<bool()>, std::function<void(LinkWriteResultPtr)> done) override {
        done(std::make_shared<LinkWriteResult>());
    }
};

struct Setup {
    Manager &manager = service<Manager, playlist_manager>();
    Database &database = service<Database, metadb>();
    Library &library = service<Library, library_manager>();
    TagReader &tags = service<TagReader, metadb_io>();
    std::shared_ptr<jl::SettingsStore> settings = jl::fb2kx::makeSettingsStore();
    std::shared_ptr<jl::Log> log = jl::fb2kx::makeConsoleLog("[Plorg]");
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>();
    std::shared_ptr<LinkHub> hub = makeLinkHub(executor);
    std::shared_ptr<OrganizerHost> playlists = makeFoobarPlaylists();
    std::string asked;
    PlaylistTree tree{{playlists, std::make_shared<NoFile>(), settings, log, executor}};
    LinkEngine engine{{.tree = tree, .playlists = playlists, .ids = makePlaylistIds(), .hub = hub, .makeRemote = [this] { return std::make_shared<Remote>(asked); },
                       .settings = settings, .files = files, .disk = std::make_shared<plorg_tests::FakeDisk>(*files), .log = log, .executor = executor, .clock = clock}};

    Setup() {
        manager.withIds = true;
        manager.refuses = false;
        manager.undo.clear();
        manager.all = {{"A", {"file://C:\\one.mp3", "file://C:\\two.mp3", "file://C:\\three.mp3"}, {false, false, false}, jl::fb2kx::toGuid(kFirst)}};
        library.tracks = {"file://C:\\one.mp3"};
        library.initialized = true;
        tags.asked.clear();
        links = &engine;
        FakeConsole::lines.clear();
    }
    ~Setup() {
        engine.stop();
        links = nullptr;
    }
};

library_callback_v2 &callback() { return static_cast<library_callback_v2 &>(registered<library_callback>()); }

} // namespace

TEST(tracks) {
    Setup s;
    const HubTracksPtr all = s.hub->tracks(0);
    CHECK_EQ(all->count(), 3u);
    CHECK_EQ(all->place(1).location, "file://C:\\two.mp3");
    CHECK_EQ(s.hub->library()->count(), 1u);

    const auto known = handleImpl(make_playable_location("tagged", 3));
    const service_ptr_t<service_impl_t<metadb_info_container_const_impl>> info = new service_impl_t<metadb_info_container_const_impl>();
    file_info_impl tags;
    tags.meta_add("Artist", "One");
    tags.meta_add("ARTIST", "Two");
    tags.meta_add("TITLE", "Song");
    tags.meta_add("ALBUM", "Album");
    tags.meta_add("ISRC", "I");
    tags.meta_add("TIDAL_TRACK_ID", "7");
    tags.set_length(12.5);
    info->m_info = tags;
    known->info = info;
    const auto two = s.hub->tracksAt({{"untagged", 0}, {"tagged", 3}});
    CHECK_EQ((*two)->place(1).subsong, 3u);
    CHECK(!(*two)->hasInfo(0));
    CHECK(!(*two)->info(0));
    CHECK((*two)->hasInfo(1));
    const TrackInfo read = *(*two)->info(1);
    CHECK(read.artists == Strings({"One", "Two"}));
    CHECK(read.titles == Strings{"Song"});
    CHECK(read.albums == Strings{"Album"});
    CHECK(read.isrcs == Strings{"I"});
    CHECK(read.tidalIds == Strings{"7"});
    CHECK_EQ(read.seconds, 12.5);

    s.hub->loadTags(**two, {});
    CHECK_EQ(s.tags.asked, "");
    s.hub->loadTags(**two, {0});
    CHECK_EQ(s.tags.asked, std::to_string(metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui | metadb_io_v2::op_flag_no_errors |
                                          metadb_io_v2::op_flag_silent) + " untagged");
}

TEST(changes) {
    Setup s;
    CHECK(s.hub->remove(0, {0, 2}));
    CHECK(s.manager.all[0].tracks == Strings{"file://C:\\two.mp3"});
    CHECK(s.hub->insert(0, 1, **s.hub->tracksAt({{"a", 0}, {"b", 2}})));
    CHECK(s.hub->reorder(0, {2, 0, 1}));
    CHECK(s.manager.all[0].tracks == Strings({"b#2", "file://C:\\two.mp3", "a"}));
    CHECK(s.manager.all[0].selected == std::vector<bool>({false, false, false}));
    s.hub->backUp(0);
    CHECK_EQ(s.manager.undo, "A");
    s.manager.refuses = true;
    CHECK(!s.hub->remove(0, {0}));
    CHECK(!s.hub->insert(0, 0, *s.hub->tracks(0)));
    CHECK(!s.hub->reorder(0, {0, 1, 2}));

    CHECK(!s.hub->locked(0));
    s.manager.all[0].lock = playlist_lock::filter_rename;
    CHECK(!s.hub->locked(0));
    s.manager.all[0].lock = playlist_lock::filter_reorder;
    CHECK(s.hub->locked(0));
}

TEST(nativePaths) {
    Setup s;
    CHECK_EQ(s.hub->nativePath("file://C:\\Music\\one.mp3"), "C:\\Music\\one.mp3");
    CHECK_EQ(s.hub->nativePath("tidal://track/9"), "");
}

// foobar2000 wants its tracks back on the main thread, and not at all once it quits.
TEST(tracksAreLetGoOnTheMainThread) {
    Setup s;
    const metadb_handle_ptr track = handle("file://C:\\one.mp3");
    const auto uses = [&] {
        track->service_add_ref();
        return track->service_release();
    };
    const auto before = uses();
    HubTracksPtr held = s.hub->library();
    CHECK_EQ(uses(), before + 1);
    held.reset();
    CHECK_EQ(uses(), before + 1);
    s.executor->runMain();
    CHECK_EQ(uses(), before);
    held = s.hub->library();
    s.hub->quit();
    held.reset();
    s.executor->runMain();
    CHECK_EQ(uses(), before + 1);
}

TEST(callbacks) {
    Setup s;
    s.library.initialized = false;
    s.settings->setBool(settings::kTraktorEnabled, true);
    s.engine.start("/links.json", "profile");
    RemoteNode there;
    there.name = "There";
    there.remoteId = "00000000000000000000000000000001";
    CHECK(!s.engine.link("A", there, LinkStart::Both));
    s.executor->runAll();
    CHECK_EQ(s.asked, "");  // the Media Library loads
    s.library.initialized = true;
    callback().on_library_initialized();
    CHECK_EQ(s.asked, "");  // not inside of the callback
    s.executor->runAll();
    CHECK_EQ(std::exchange(s.asked, ""), "read, library 2\n");
    CHECK_EQ(s.engine.links().at(0).sentence, "In sync.");

    callback().on_items_modified(metadb_handle_list());
    callback().on_items_added(metadb_handle_list());
    callback().on_items_removed(metadb_handle_list());
    s.executor->advance(jl::Millis(60000));
    s.executor->runAll();
    CHECK_EQ(s.asked, "");

    pfc::list_t<playlist_callback::t_on_items_replaced_entry> items;
    items.add_item({0, handle("file://C:\\one.mp3"), handle(make_playable_location("file://C:\\new.mp3", 2))});
    tellReplaced(s.engine, 7, items);
    tellReplaced(s.engine, 0, items);
    s.executor->advance(jl::Millis(31000));
    s.executor->runAll();
    CHECK_EQ(std::exchange(s.asked, ""), "read, library 5 " + hubNative("file://C:\\new.mp3", 2) + " file://C:\\two.mp3 file://C:\\three.mp3\n");
    CHECK(FakeConsole::lines.empty());
    s.settings->setBool(settings::kTraktorEnabled, false);
}
