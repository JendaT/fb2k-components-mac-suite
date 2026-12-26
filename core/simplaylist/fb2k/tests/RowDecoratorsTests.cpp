//
//  RowDecoratorsTests.cpp
//  foo_simplaylist_mac
//
//  The decorator providers' answers and commands on foobar2000's SDK. Two providers and real
//  threads are the component's Tests/DecorationProvidersTests.mm.
//

#include "FakePlaylists.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "simplaylist/fb2k/RowDecorators.h"

#include <optional>

using namespace jl;
using namespace jl::simplaylist;

namespace {

using Lines = std::vector<std::string>;

struct Provider : jl_row_decorator_provider {
    inline static Lines log;
    inline static std::vector<jl_context_action> offers;
    inline static bool fails = false;
    inline static jl_decoration_invalidate_callback *callback = nullptr;

    static void say(const char *what, metadb_handle_list_cref tracks) {
        std::string line = what;
        for (size_t i = 0; i < tracks.get_count(); i++) line += std::string(" ") + strrchr(tracks[i]->get_path(), 't');
        log.push_back(line);
        if (fails) throw std::runtime_error("why");
    }
    void decorate(metadb_handle_list_cref tracks, pfc::list_t<jl_row_decoration> &out) override {
        say("rows", tracks);
        for (size_t i = 0; i < tracks.get_count(); i++) {
            jl_row_decoration row;
            row.bg_tint = 7;
            row.tooltip = "tip";
            out.add_item(row);
        }
    }
    bool decorate_group(const jl_group_key &key, metadb_handle_list_cref tracks, jl_group_decoration &out) override {
        say(key.header_text.c_str(), tracks);
        out.badge_text = "new";
        return true;
    }
    void context_actions(metadb_handle_list_cref, pfc::list_t<jl_context_action> &out) override {
        for (const jl_context_action &offer : offers) out.add_item(offer);
    }
    void execute_context_action(uint32_t id, metadb_handle_list_cref tracks) override {
        say(("run " + std::to_string(id)).c_str(), tracks);
    }
    void register_invalidate_callback(jl_decoration_invalidate_callback *cb) override { callback = cb; }
    void unregister_invalidate_callback(jl_decoration_invalidate_callback *cb) override {
        log.push_back(cb == callback ? "unregister" : "unregister another");
    }
};

struct Answers final : DecorationAnswers {
    DecorationCache<> cache;

    size_t entryCount() const override { return cache.entryCount(); }
    bool hasEntry(uintptr_t handle) const override { return cache.hasEntry(handle); }
    std::optional<uintptr_t> handle(int64_t index) const override { return cache.handle(index); }
    void bind(int64_t index, uintptr_t handle) override { cache.bind(index, handle); }
    void set(uintptr_t handle, const RowDecorationData &row) override { cache.set(handle, row); }
    bool isGroupResolved(int64_t group) const override { return cache.isGroupResolved(group); }
    void setGroup(int64_t group, const std::optional<GroupDecorationData> &decoration) override { cache.setGroup(group, decoration); }
    void clearBindings() override { cache.clearBindings(); }
    void clearGroups() override { cache.clearGroups(); }
    void invalidate(const uintptr_t *handles, size_t count) override { cache.invalidate(handles, count); }
    void invalidateAll() override { cache.invalidateAll(); }
};

struct Rig {
    ManualExecutor executor;
    ShutdownGate closing;
    QuitGateOf<ShutdownGate> gate{closing};
    Answers answers;
    int changed = 0;
    std::unique_ptr<RowDecorators> decorators;

    Rig() {
        hostWithPlaylist(4);
        static const bool added = [] {
            host().services.emplace_back(jl_row_decorator_provider::class_guid, new service_impl_t<Provider>());
            return true;
        }();
        (void)added;
        Provider::offers.clear();
        Provider::fails = false;
        decorators = RowDecorators::make({executor, gate, answers, [this] { changed++; }});
        Provider::log.clear();
        FakeConsole::lines.clear();
    }
    // A batch that still waits has a place in the gate, which goes before the executor.
    ~Rig() { executor.runAll(); }

    static metadb_handle_list tracks(std::vector<size_t> places) {
        metadb_handle_list list;
        for (size_t place : places) list.add_item(FakePlaylists::lists[0].items.at(place));
        return list;
    }
    static void offer(const char *title, uint32_t id) {
        jl_context_action action;
        action.title = title;
        action.action_id = id;
        Provider::offers.push_back(action);
    }
};

Lines said() { return std::exchange(Provider::log, {}); }

}  // namespace

TEST(answers) {
    Rig rig;
    rig.decorators->prepareTracks({{0, 2}, {3, 9}}, 0);
    rig.decorators->prepareTracks({{0, 2}}, 0);
    rig.decorators->prepareGroup(5, "Header", {1, 3}, 0);
    CHECK(said().empty());
    rig.executor.runAll();
    CHECK((said() == Lines{"rows t0 t1 t3", "Header t1 t2"}));
    CHECK_EQ(rig.changed, 2);
    CHECK(rig.answers.cache.row(3) && rig.answers.cache.row(3)->tintRGBA == 7 && rig.answers.cache.row(3)->tooltip == "tip");
    CHECK(!rig.answers.cache.row(2));
    CHECK(rig.answers.cache.group(5) && rig.answers.cache.group(5)->badgeText == "new");

    Provider::callback->on_decorations_invalidated(Rig::tracks({0}));
    CHECK(rig.answers.cache.row(0) != nullptr);
    rig.executor.runAll();
    CHECK(!rig.answers.cache.row(0) && rig.answers.cache.row(1) && !rig.answers.isGroupResolved(5));
    Provider::callback->on_decorations_invalidated(metadb_handle_list());
    rig.executor.runAll();
    CHECK(!rig.answers.cache.row(1));
}

TEST(commands) {
    Rig rig;
    Rig::offer("", 1);
    Rig::offer("bad\xFF", 2);
    Rig::offer("\xEF\xBB\xBF", 3);
    Rig::offer("One", 4);
    CHECK(rig.decorators->actions(metadb_handle_list()).empty());
    const std::vector<DecoratorAction> actions = rig.decorators->actions(Rig::tracks({2, 0}));
    CHECK_EQ(actions.size(), 1);
    CHECK(actions.at(0).title == "One" && actions.at(0).provider == 0 && actions.at(0).id == 4 && actions.at(0).enabled);
    rig.decorators->run(1, 4);
    CHECK(said().empty());
    rig.decorators->run(0, 4);
    rig.decorators->run(0, 4);
    CHECK((said() == Lines{"run 4 t2 t0", "run 4"}));
    Provider::fails = true;
    rig.decorators->run(0, 4);
    CHECK((FakeConsole::lines == Lines{"[SimPlaylist] decorator provider threw in execute_context_action(): why"}));
}

TEST(noTrackAfterShutdown) {
    Rig rig;
    Rig::offer("One", 4);
    rig.decorators->prepareTracks({{0, 2}}, 0);
    rig.executor.runAll();
    CHECK_EQ(rig.decorators->actions(Rig::tracks({0, 1})).size(), 1);   // a menu that was cancelled
    FakePlaylists::lists.clear();
    CHECK(FakeTrack::alive > 0);
    rig.decorators->shutdown();
    CHECK_EQ(FakeTrack::alive, 0);
}

TEST(shutdown) {
    {
        Rig rig;
        rig.decorators->prepareTracks({{0, 1}}, 0);
        rig.executor.runAll();
        rig.decorators->prepareTracks({{1, 2}}, 0);
        Provider::callback->on_decorations_invalidated(metadb_handle_list());
        said();
        const int changed = rig.changed;
        rig.decorators->shutdown();
        CHECK((said() == Lines{"unregister"}));
        Provider::callback->on_decorations_invalidated(metadb_handle_list());
        rig.decorators.reset();
        rig.executor.runAll();
        CHECK_EQ(rig.changed, changed);
        CHECK(rig.answers.cache.row(0) && !rig.answers.cache.row(1));
    }
    FakePlaylists::lists.clear();
    CHECK_EQ(FakeTrack::alive, 0);
}
