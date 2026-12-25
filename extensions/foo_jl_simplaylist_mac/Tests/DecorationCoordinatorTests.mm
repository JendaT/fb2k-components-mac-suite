//
//  DecorationCoordinatorTests.mm
//  foo_simplaylist_mac
//
//  Row decorations from providers of the test's own, asked on the coordinator's queue: what is asked once, whose answer wins,
//  which answers are too late, and a quit in the middle of one.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Integration/DecorationCoordinator.mm src/Core/DecorationStore.mm src/Integration/HostServices.mm ../../core/simplaylist/fb2k/RowDecorators.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp
// TEST_FRAMEWORKS: AppKit
//

#import "../src/Integration/DecorationCoordinator.h"
#include "../src/Core/ShutdownGate.h"
#include "../../../shared/jl_decorator_api.h"
#include "fb2k/SdkServices.h"
#import "TestHarness.h"

#include <condition_variable>
#include <mutex>

namespace {

std::mutex g_mutex;
std::vector<std::string> g_console;
void say(const std::string &line) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_console.push_back(line);
}
std::vector<std::string> said() {
    std::lock_guard<std::mutex> lock(g_mutex);
    return std::exchange(g_console, {});
}

}  // namespace
void fake_host::called(const char *) {}
void fake_host::console(const std::string &line) { say(line); }
JL_BEGIN
namespace fb2kx {
std::shared_ptr<SettingsStore> makeSettingsStore() { return nullptr; }
void setForeignCatch(ForeignCatch) {}
bool guarded(const char *where, const std::function<void()> &f) noexcept {
    try {
        f();
        return true;
    } catch (...) {
        say(where);
        return false;
    }
}
}  // namespace fb2kx
JL_END

namespace {

using Lines = std::vector<std::string>;
constexpr auto kLong = std::chrono::seconds(20);

// Its answers for a track are by the track's path. It can be held inside a call.
struct Provider final : jl_row_decorator_provider {
    std::map<std::string, jl_row_decoration> rows;
    std::optional<jl_group_decoration> group;
    int drop = 0;  // answers it leaves out
    bool throws = false;
    std::atomic<int> batches{0}, groups{0}, tracks{0}, members{0};
    jl_decoration_invalidate_callback *callback = nullptr;
    std::mutex mutex;
    std::condition_variable changed;
    bool held = false;

    void hold(bool on) {
        std::lock_guard<std::mutex> lock(mutex);
        held = on;
        changed.notify_all();
    }
    void waitWhileHeld() {
        std::unique_lock<std::mutex> lock(mutex);
        changed.wait_for(lock, kLong, [&] { return !held; });
    }

    void decorate(metadb_handle_list_cref items, pfc::list_t<jl_row_decoration> &out) override {
        batches++;
        tracks += (int)items.get_count();
        waitWhileHeld();
        if (throws) throw std::runtime_error("row");
        for (size_t i = 0; i + (size_t)drop < items.get_count(); i++) {
            const auto found = rows.find(items[i]->get_path());
            out.add_item(found == rows.end() ? jl_row_decoration() : found->second);
        }
    }
    bool decorate_group(const jl_group_key &key, metadb_handle_list_cref items, jl_group_decoration &out) override {
        groups++;
        members = (int)items.get_count();
        waitWhileHeld();
        if (throws) throw std::runtime_error("group");
        if (!group || key.first_member != items[0]) return false;
        out = *group;
        return true;
    }
    void context_actions(metadb_handle_list_cref, pfc::list_t<jl_context_action> &out) override {
        jl_context_action nameless, off;
        off.title = "Off";
        off.action_id = 7;
        off.enabled = false;
        out.add_item(nameless);
        out.add_item(off);
    }
    void execute_context_action(uint32_t, metadb_handle_list_cref) override {}
    void register_invalidate_callback(jl_decoration_invalidate_callback *cb) override { callback = cb; }
    void unregister_invalidate_callback(jl_decoration_invalidate_callback *) override { callback = nullptr; }
};

jl_row_decoration tint(uint32_t colour, bool pending = false) {
    jl_row_decoration row;
    row.bg_tint = colour;
    row.pending = pending;
    return row;
}

bool waitFor(const std::function<bool()> &done, std::chrono::duration<double> limit = kLong) {
    const auto end = std::chrono::steady_clock::now() + limit;
    while (!done()) {
        if (std::chrono::steady_clock::now() > end) return false;
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
        }
    }
    return true;
}
void settle() {
    waitFor([] { return false; }, std::chrono::duration<double>(0.1));
}

struct Panel {
    std::shared_ptr<Provider> first = std::make_shared<Provider>(), second = std::make_shared<Provider>();
    int redraws = 0;
    DecorationCoordinator *coordinator = nil;

    explicit Panel(size_t tracks = 6) {
        fake_host::state().playlists.clear();
        fake_host::Playlist list;
        for (size_t i = 0; i < tracks; i++) {
            list.items.push_back(std::make_shared<metadb_handle>(fake_host::Track{"t" + std::to_string(i), 0, 0, {}}));
        }
        list.selected.assign(tracks, false);
        fake_host::state().playlists.push_back(list);
        fake_host::services<jl_row_decorator_provider> = {first, second};
        coordinator = [DecorationCoordinator coordinatorWithInvalidationHandler:^{ redraws++; }];
        said();
    }
    ~Panel() { [coordinator shutdown]; }
    void draw(NSUInteger from, NSUInteger count) {
        [coordinator prepareTrackIndices:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(from, count)] inPlaylist:0];
    }
    void drawGroup(NSInteger group, NSRange tracks) {
        [coordinator prepareGroup:group header:@"H" indexRange:tracks inPlaylist:0];
    }
    uint32_t tintAt(NSInteger row) { return [coordinator.store decorationForIndex:row].tintRGBA; }
    bool answered(NSInteger row) {
        uintptr_t key = 0;
        return [coordinator.store getHandleKey:&key forIndex:row] && [coordinator.store hasEntryForHandleKey:key];
    }
    metadb_handle_list tracks(std::vector<size_t> places) {
        metadb_handle_list list;
        for (size_t place : places) list.add_item(fake_host::state().playlists[0].items[place]);
        return list;
    }
};

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "nobody to ask";
            CHECK(![DecorationCoordinator coordinatorWithInvalidationHandler:^{}], "no coordinator");
        }
        {
            g_context = "rows";
            Panel panel;
            panel.first->rows = {{"t0", tint(1)}, {"t1", tint(9, true)}, {"t5", tint(3)}};
            panel.first->rows["t2"].icon_color = 5;
            panel.second->rows = {{"t0", tint(2)}, {"t1", tint(2)}, {"t2", tint(2)}};
            panel.second->rows["t3"].tooltip = "tip";
            panel.second->rows["t3"].icon = jl_icon_check;
            panel.second->rows["t3"].icon_color = 6;
            panel.second->rows["t3"].strikethrough = true;
            panel.draw(0, 5);
            panel.draw(0, 5);
            CHECK(waitFor([&] { return panel.redraws > 0; }), "an answer redraws");
            CHECK(panel.tintAt(0) == 1 && panel.tintAt(1) == 2 && panel.tintAt(2) == 2, "the first with something to show");
            RowDecoration *third = [panel.coordinator.store decorationForIndex:3];
            CHECK([third.tooltip isEqual:@"tip"] && third.iconId == jl_icon_check && third.iconRGBA == 6 && third.strikethrough, "all of it");
            CHECK(panel.answered(4) && panel.tintAt(4) == 0, "none is an answer too");
            panel.draw(0, 9);
            CHECK(waitFor([&] { return panel.redraws > 1; }), "the rest");
            CHECK(panel.tintAt(5) == 3 && panel.first->batches == 2 && panel.first->tracks == 6, "each track asked about once");
        }
        {
            g_context = "providers that fail";
            Panel panel;
            panel.first->throws = true;
            panel.second->drop = 1;
            panel.second->rows = {{"t0", tint(2)}};
            panel.draw(0, 2);
            CHECK(waitFor([&] { return panel.redraws > 0; }), "an answer still");
            CHECK(panel.answered(0) && panel.tintAt(0) == 0, "with nothing in it");
            CHECK((said() == Lines{"[SimPlaylist] decorator provider threw in decorate(): row",
                                   "[SimPlaylist] decorator provider returned 1 decorations for 2 items; batch skipped"}), "said");
            panel.second->group.emplace().badge_text = "2";
            panel.drawGroup(0, NSMakeRange(0, 3));
            CHECK(waitFor([&] { return [panel.coordinator.store isGroupResolved:0]; }), "a group");
            CHECK([[panel.coordinator.store groupDecorationForGroupIndex:0].badgeText isEqual:@"2"], "from the next one");
            CHECK((said() == Lines{"[SimPlaylist] decorator provider threw in decorate_group(): group"}), "said too");
        }
        {
            g_context = "changes while it's asked";
            Panel panel;
            panel.first->rows = {{"t0", tint(1)}, {"t1", tint(1)}};
            const std::vector<std::pair<const char *, std::function<void()>>> changes{
                {"tags", [&] { [panel.coordinator handleMetadbChanged:panel.tracks({4})]; }},
                {"other content", [&] { [panel.coordinator noteIndexMappingChanged]; }},
                {"other groups", [&] { [panel.coordinator noteGroupsChanged]; }},
                {"the provider's state", [&] {
                     const int before = panel.redraws;
                     panel.first->callback->on_decorations_invalidated(metadb_handle_list());
                     CHECK(panel.redraws == before && waitFor([&] { return panel.redraws > before; }), "on main, later");
                 }}};
            for (const auto &[what, change] : changes) {
                g_context = what;
                [panel.coordinator noteIndexMappingChanged];
                panel.first->hold(true);
                const int asked = panel.first->batches;
                panel.draw(0, 2);
                CHECK(waitFor([&] { return panel.first->batches > asked; }), "asked");
                change();
                panel.draw(0, 2);
                const int before = panel.redraws;
                panel.first->hold(false);
                CHECK(waitFor([&] { return panel.redraws > before; }), "a late answer redraws");
                settle();
                CHECK(!panel.answered(0) && panel.first->batches == asked + 1, "and is dropped; not asked again meanwhile");
                panel.draw(0, 2);
                CHECK(waitFor([&] { return panel.answered(0); }) && panel.tintAt(0) == 1, "asked again at the next draw");
            }
            g_context = "changed tags";
            [panel.coordinator handleMetadbChanged:panel.tracks({1})];
            CHECK(panel.answered(0) && !panel.answered(1), "that track alone is asked again");
        }
        {
            g_context = "groups";
            Panel panel(200);
            panel.first->group.emplace().badge_text = "new";
            panel.first->group->badge_color = 4;
            panel.first->hold(true);
            panel.drawGroup(3, NSMakeRange(10, 150));
            panel.drawGroup(3, NSMakeRange(10, 150));
            CHECK(waitFor([&] { return panel.first->groups == 1; }), "asked once");
            CHECK_EQ(panel.first->members, 64, "with so many of its tracks");
            [panel.coordinator noteGroupsChanged];
            panel.drawGroup(3, NSMakeRange(10, 5));
            panel.first->hold(false);
            CHECK(waitFor([&] { return [panel.coordinator.store isGroupResolved:3]; }), "another group has that number: asked at once");
            CHECK(panel.first->groups == 2 && panel.first->members == 5, "with its own tracks");
            CHECK([panel.coordinator.store groupDecorationForGroupIndex:3].badgeRGBA == 4, "its answer");
            panel.first->group.reset();
            panel.drawGroup(4, NSMakeRange(0, 5));
            CHECK(waitFor([&] { return [panel.coordinator.store isGroupResolved:4]; }), "none is an answer");
            panel.drawGroup(5, NSMakeRange(200, 5));
            settle();
            CHECK(panel.first->groups == 3 && ![panel.coordinator.store isGroupResolved:5], "a group past the end isn't asked about");
        }
        {
            g_context = "a huge playlist";
            Panel panel(20003);
            panel.first->rows = {{"t0", tint(1)}, {"t20002", tint(2)}};
            panel.draw(0, 20001);
            CHECK(waitFor([&] { return panel.answered(0); }), "so many are kept");
            const int before = panel.redraws;
            panel.draw(20001, 2);
            CHECK(panel.redraws == before + 1 && !panel.answered(0), "past that it starts over, and says so");
            CHECK(waitFor([&] { return panel.tintAt(20002) == 2; }), "with what is asked now");
        }
        {
            g_context = "a menu";
            Panel panel;
            NSMenu *menu = [[NSMenu alloc] init];
            CHECK(![panel.coordinator appendContextActionsToMenu:menu forHandles:metadb_handle_list()], "nothing for no tracks");
            CHECK([panel.coordinator appendContextActionsToMenu:menu forHandles:panel.tracks({0})], "added");
            CHECK(menu.numberOfItems == 3 && menu.itemArray[0].isSeparatorItem && [menu.itemArray[1].title isEqual:@"Off"] &&
                      !menu.itemArray[1].enabled, "after a separator, those with a title");
        }
        {
            g_context = "a quit";
            Panel panel;
            panel.first->rows = {{"t0", tint(1)}};
            panel.first->hold(true);
            panel.draw(0, 1);
            CHECK(waitFor([&] { return panel.first->batches == 1; }), "one in the provider");
            panel.draw(1, 1);
            auto &gate = simplaylist::hostShutdownGate();
            gate.beginShutdown();
            panel.first->hold(false);
            CHECK_EQ(gate.waitForDrain(std::chrono::seconds(15)), 0, "both batches are out");
            CHECK(panel.first->batches == 1 && panel.second->batches == 0, "nobody else is asked");
            const int before = panel.redraws;
            panel.draw(2, 1);
            panel.drawGroup(0, NSMakeRange(0, 1));
            panel.first->callback->on_decorations_invalidated(metadb_handle_list());
            settle();
            CHECK(panel.redraws == before && !panel.answered(0) && panel.first->batches == 1 && panel.first->groups == 0, "and nothing comes after");
        }
        fake_host::state().playlists.clear();
    }
    TEST_MAIN_END();
}
