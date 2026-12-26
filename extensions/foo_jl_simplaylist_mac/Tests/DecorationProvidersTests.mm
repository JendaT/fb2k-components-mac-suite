//
//  DecorationProvidersTests.mm
//  foo_simplaylist_mac
//
//  Row decorations from providers of the test's own, asked on foobar2000's threads (core/simplaylist/fb2k/RowDecorators.h): what is asked once, whose answer wins,
//  which answers are too late, what its commands are run with, and a quit in the middle of one.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Integration/HostServices.mm ../../core/simplaylist/fb2k/RowDecorators.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp
// TEST_FRAMEWORKS: AppKit
//

#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/HostServices.h"
#include "../../../shared/jl_decorator_api.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/DecorationCache.h"
#include "simplaylist/fb2k/RowDecorators.h"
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
    std::vector<std::string> headers;  // the groups' it was asked about
    std::vector<jl_context_action> offers;
    std::vector<std::string> ran;
    enum class Throws { Nothing, Reason, Something } menu = Throws::Nothing;
    int registers = 0, unregisters = 0;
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
        headers.push_back(key.header_text.c_str());
        members = (int)items.get_count();
        groups++;
        waitWhileHeld();
        if (throws) throw std::runtime_error("group");
        if (!group || key.first_member != items[0]) return false;
        out = *group;
        return true;
    }
    void fail() const {
        if (menu == Throws::Reason) throw std::runtime_error("why");
        if (menu == Throws::Something) throw 5;
    }
    void context_actions(metadb_handle_list_cref, pfc::list_t<jl_context_action> &out) override {
        for (const jl_context_action &offer : offers) out.add_item(offer);
        fail();
    }
    void execute_context_action(uint32_t id, metadb_handle_list_cref items) override {
        std::string line = std::to_string(id) + " on";
        for (size_t i = 0; i < items.get_count(); i++) line += std::string(" ") + items[i]->get_path();
        ran.push_back(line);
        fail();
    }
    void register_invalidate_callback(jl_decoration_invalidate_callback *cb) override { registers++, callback = cb; }
    void unregister_invalidate_callback(jl_decoration_invalidate_callback *cb) override {
        if (cb == callback) unregisters++;
    }
};

jl_row_decoration tint(uint32_t colour, bool pending = false) {
    jl_row_decoration row;
    row.bg_tint = colour;
    row.pending = pending;
    return row;
}

jl_context_action command(const char *title, uint32_t id, bool enabled = true) {
    jl_context_action action;
    action.title = title;
    action.action_id = id;
    action.enabled = enabled;
    return action;
}
// What the providers offer for these tracks. The track menu puts them in (PanelTrackMenu.h, SimPlaylistPanelTests).
using Offered = std::vector<DecoratorAction>;
Offered offered(RowDecorators &asks, metadb_handle_list_cref tracks) { return asks.actions(tracks); }
void choose(RowDecorators &asks, const DecoratorAction &action) { asks.run(action.provider, action.id); }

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
    Answers answers;
    std::unique_ptr<RowDecorators> asks;

    explicit Panel(size_t tracks = 6) {
        fake_host::state().playlists.clear();
        fake_host::Playlist list;
        for (size_t i = 0; i < tracks; i++) {
            list.items.push_back(std::make_shared<metadb_handle>(fake_host::Track{"t" + std::to_string(i), 0, 0, {}}));
        }
        list.selected.assign(tracks, false);
        fake_host::state().playlists.push_back(list);
        fake_host::services<jl_row_decorator_provider> = {first, second};
        asks = RowDecorators::make({simplaylist::hostExecutor(), simplaylist::hostQuitGate(), answers, [this] { redraws++; }});
        said();
    }
    ~Panel() { asks->shutdown(); }
    void draw(NSUInteger from, NSUInteger count) {
        asks->prepareTracks({{from, from + count}}, 0);
    }
    void drawGroup(NSInteger group, NSRange tracks) {
        asks->prepareGroup(group, "H", {tracks.location, NSMaxRange(tracks)}, 0);
    }
    RowDecorationData rowAt(NSInteger row) {
        const RowDecorationData *known = answers.cache.row(row);
        return known ? *known : RowDecorationData();
    }
    GroupDecorationData groupAt(NSInteger group) {
        const GroupDecorationData *known = answers.cache.group(group);
        return known ? *known : GroupDecorationData();
    }
    uint32_t tintAt(NSInteger row) { return rowAt(row).tintRGBA; }
    bool answered(NSInteger row) {
        const std::optional<uintptr_t> key = answers.cache.handle(row);
        return key && answers.cache.hasEntry(*key);
    }
    // How many hold this track besides the playlist.
    long holders(size_t place) { return fake_host::state().playlists[0].items[place].use_count() - 1; }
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
            Answers answers;
            CHECK(!RowDecorators::make({simplaylist::hostExecutor(), simplaylist::hostQuitGate(), answers, [] {}}), "nothing to ask with");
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
            const RowDecorationData third = panel.rowAt(3);
            CHECK(third.tooltip == "tip" && third.iconId == jl_icon_check && third.iconRGBA == 6 && third.strikethrough, "all of it");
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
            CHECK(waitFor([&] { return panel.answers.cache.isGroupResolved(0); }), "a group");
            CHECK(panel.groupAt(0).badgeText == "2", "from the next one");
            CHECK((said() == Lines{"[SimPlaylist] decorator provider threw in decorate_group(): group"}), "said too");
        }
        {
            g_context = "changes while it's asked";
            Panel panel;
            panel.first->rows = {{"t0", tint(1)}, {"t1", tint(1)}};
            const std::vector<std::pair<const char *, std::function<void()>>> changes{
                {"tags", [&] { panel.asks->tagsChanged(panel.tracks({4})); }},
                {"other content", [&] { panel.asks->mappingChanged(); }},
                {"other groups", [&] { panel.asks->groupsChanged(); }},
                {"the provider's state", [&] {
                     const int before = panel.redraws;
                     panel.first->callback->on_decorations_invalidated(metadb_handle_list());
                     CHECK(panel.redraws == before && waitFor([&] { return panel.redraws > before; }), "on main, later");
                 }}};
            for (const auto &[what, change] : changes) {
                g_context = what;
                panel.asks->mappingChanged();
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
            panel.asks->tagsChanged(panel.tracks({1}));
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
            panel.asks->groupsChanged();
            panel.drawGroup(3, NSMakeRange(10, 5));
            panel.first->hold(false);
            CHECK(waitFor([&] { return panel.answers.cache.isGroupResolved(3); }), "another group has that number: asked at once");
            CHECK(panel.first->groups == 2 && panel.first->members == 5, "with its own tracks");
            CHECK(panel.groupAt(3).badgeRGBA == 4, "its answer");
            panel.first->group.reset();
            panel.drawGroup(4, NSMakeRange(0, 5));
            CHECK(waitFor([&] { return panel.answers.cache.isGroupResolved(4); }), "none is an answer");
            panel.drawGroup(5, NSMakeRange(200, 5));
            settle();
            CHECK(panel.first->groups == 3 && !panel.answers.cache.isGroupResolved(5), "a group past the end isn't asked about");
            CHECK((panel.first->headers == Lines{"H", "H", "H"}), "the header goes along");

            const std::vector<std::pair<const char *, std::function<void()>>> changes{
                {"everything changed", [&] { panel.first->callback->on_decorations_invalidated(metadb_handle_list()); }},
                {"a track changed", [&] { panel.first->callback->on_decorations_invalidated(panel.tracks({150})); }},
                {"tags changed", [&] { panel.asks->tagsChanged(panel.tracks({150})); }}};
            for (const auto &[what, change] : changes) {
                g_context = what;
                panel.drawGroup(4, NSMakeRange(0, 5));
                CHECK(waitFor([&] { return panel.answers.cache.isGroupResolved(4); }), "answered");
                change();
                CHECK(waitFor([&] { return !panel.answers.cache.isGroupResolved(4); }), "every group is asked about again");
            }
        }
        {
            g_context = "tracks held";
            Panel panel;
            panel.draw(0, 2);
            CHECK(waitFor([&] { return panel.answered(0) && panel.holders(0) == 1; }), "as long as their answers");
            panel.asks->mappingChanged();
            CHECK_EQ(panel.holders(0), 0, "and no longer");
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
            CHECK(waitFor([&] { return panel.holders(0) == 0; }) && panel.holders(20002) >= 1, "the others' tracks go");
        }
        {
            g_context = "a menu";
            Panel panel;
            panel.first->offers = panel.second->offers = {command("", 0), command("Off", 7, false)};
            CHECK(offered(*panel.asks, metadb_handle_list()).empty(), "nothing for no tracks");
            const Offered menu = offered(*panel.asks, panel.tracks({0}));
            CHECK(menu.size() == 2 && menu[0].title == "Off" && !menu[0].enabled, "those with a title");
        }
        {
            g_context = "titles";
            Panel panel;
            panel.first->offers = {command("bad\xFF", 1), command("\xEF\xBB\xBF", 2), command("\xED\xA0\x80", 3), command("\xC5\x98", 4)};
            const Offered menu = offered(*panel.asks, panel.tracks({0}));
            CHECK(menu.size() == 1 && menu[0].title == "\xC5\x98", "one that isn't UTF-8, or has nothing to read, is left out");
            panel.first->offers.pop_back();
            CHECK(offered(*panel.asks, panel.tracks({0})).empty(), "with none left there is nothing");
        }
        {
            g_context = "a command";
            Panel panel;
            using Throws = Provider::Throws;
            panel.first->offers = {command("One", 1)};
            panel.second->offers = {command("Two", 4000000000u), command("Three", 3)};
            const auto open = [&](std::vector<size_t> places) { return offered(*panel.asks, panel.tracks(places)); };
            Offered menu = open({0, 2});
            CHECK(menu.size() == 3 && menu[0].enabled, "each provider's");
            CHECK_EQ(panel.holders(2), 1, "the tracks are kept for it");
            choose(*panel.asks, menu[1]);
            CHECK(panel.first->ran.empty() && panel.second->ran == Lines{"4000000000 on t0 t2"}, "its own provider, id and tracks");
            CHECK_EQ(panel.holders(2), 0, "and let go");
            choose(*panel.asks, menu[0]);
            CHECK(panel.first->ran == Lines{"1 on"}, "one command a menu");
            open({1});
            CHECK_EQ(panel.holders(1), 1, "a menu nobody chose from keeps them");
            open({3});
            CHECK(panel.holders(1) == 0 && panel.holders(3) == 1, "until the next");
            open({});
            CHECK_EQ(panel.holders(3), 0, "one for no tracks too");
            CHECK(said().empty(), "nothing to say");

            menu = open({0});
            panel.second->menu = Throws::Reason;
            choose(*panel.asks, menu[1]);
            CHECK_EQ(panel.holders(0), 0, "let go though it threw");
            panel.second->menu = Throws::Something;
            choose(*panel.asks, menu[1]);
            CHECK((said() == Lines{"[SimPlaylist] decorator provider threw in execute_context_action(): why",
                                   "[SimPlaylist] decorator provider threw in execute_context_action()"}), "said");
            CHECK_EQ(open({0}).size(), 1, "without what one offered before it threw");
            panel.second->menu = Throws::Reason;
            CHECK_EQ(open({0}).size(), 1, "either way");
            CHECK((said() == Lines{"[SimPlaylist] decorator provider threw in context_actions()",
                                   "[SimPlaylist] decorator provider 1 threw in context_actions(): why"}), "said, with its number if it has a reason");
            menu = open({0});
            panel.asks->shutdown();
            choose(*panel.asks, menu[0]);
            CHECK_EQ(panel.first->ran.size(), 1, "none after the shutdown");
        }
        {
            g_context = "a shutdown";
            Panel panel;
            panel.first->rows = {{"t0", tint(1)}};
            panel.draw(0, 1);
            CHECK(waitFor([&] { return panel.answered(0); }), "answered");
            CHECK(panel.first->registers == 1 && panel.second->registers == 1 && panel.first->unregisters == 0, "each registered once");
            const int before = panel.redraws, asked = panel.first->batches;
            panel.first->callback->on_decorations_invalidated(metadb_handle_list());
            panel.asks->shutdown();
            CHECK(panel.first->registers == 1 && panel.first->unregisters == 1 && panel.second->unregisters == 1, "and gone");
            // Unregistering doesn't wait for a call that is on its way.
            panel.first->callback->on_decorations_invalidated(metadb_handle_list());
            panel.draw(1, 1);
            settle();
            CHECK(panel.redraws == before && panel.first->batches == asked, "nobody is asked or told any more");
            CHECK_EQ(panel.tintAt(0), 1, "and the answers stay, whatever was said last");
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
