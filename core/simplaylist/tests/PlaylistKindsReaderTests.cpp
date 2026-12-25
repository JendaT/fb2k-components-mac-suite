//
//  PlaylistKindsReaderTests.cpp
//  foo_simplaylist_mac
//
//  The reader of the playlists' kinds over a host of the test's own: when it reads the key and how often, who hears of a
//  change and when, what a panel's kind asks for, and that nothing runs once it has stopped.
//

#include "simplaylist/PlaylistKindsReader.h"
#include "TestHarness.h"
#include "common/tests/Fakes.h"

#include <map>
#include <string>
#include <vector>

using namespace jl::simplaylist;

namespace {

const PlaylistRef kA = *PlaylistRef::parse("11111111-2222-3333-4444-555555555555");
const PlaylistRef kB = *PlaylistRef::parse("AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE");
const PlaylistRef kBrowser = *PlaylistRef::parse("01234567-89AB-CDEF-0123-456789ABCDEF");

struct FakeHost : PlaylistKindsHost {
    std::vector<std::string> log;
    std::string marks;
    bool on = false, onNow = false, radio = false;
    std::map<PanelRole, PlaylistRef> owners;
    std::function<void()> notify;

    void watch(std::function<void()> changed) override { log.push_back("watch"), notify = std::move(changed); }
    void unwatch() override { log.push_back("unwatch"), notify = nullptr; }
    std::string readMarks() override { return log.push_back("read"), marks; }
    void writeMarks(const std::string &written) override { log.push_back("write"), marks = written; }
    bool browsingOn() override { return on; }
    bool browsingOnNow() override { return onNow; }
    std::optional<PlaylistRef> owner(PanelRole role) override {
        log.push_back(role == PanelRole::Browser ? "owner browser" : "owner now playing");
        const auto found = owners.find(role);
        return found == owners.end() ? std::nullopt : std::optional<PlaylistRef>(found->second);
    }
    bool browserHoldsRadio() override { return log.push_back("radio?"), radio; }
    int64_t kindStyle(PlaylistKind) override { return log.push_back("style"), 2; }
    void marksChanged() override { log.push_back("marks changed"); }
    void browserKindChanged() override { log.push_back("browser kind changed"); }
    void noteRead(size_t linked) override { log.push_back("linked " + std::to_string(linked)); }

    std::string took() {
        std::string all;
        for (const std::string &line : log) all += (all.empty() ? "" : ", ") + line;
        log.clear();
        return all;
    }
};

struct Rig {
    jl::ManualExecutor executor;
    FakeHost host;
    PlaylistKindsReader reader{executor, host};

    KindPin resolve(const PlaylistRef &ref) { return reader.resolve(KindRoleBind::None, ref, std::nullopt); }
};

void expect(int line, Rig &rig, const std::string &expected, const char *what) {
    const std::string got = rig.host.took();
    g_checks++;
    if (got != expected) FAIL_AT(__FILE__, line, "%s: got \"%s\"", what, got.c_str());
}
#define EXPECT(rig, expected, what) expect(__LINE__, rig, expected, what)

void testStart() {
    g_context = "start";
    Rig rig;
    rig.host.marks = kA.toString() + " linked:traktor\n";
    rig.reader.start();
    rig.reader.start();
    EXPECT(rig, "", "nothing inside on_init");
    rig.executor.runMain();
    EXPECT(rig, "watch, read, linked 1", "a hop later, once; the first read tells nobody");

    Rig early;
    early.host.marks = rig.host.marks;
    early.reader.start();
    CHECK(early.resolve(kA).kind == PlaylistKind::Linked, "a panel before the hop");
    EXPECT(early, "read, linked 1, style", "reads the key itself");
    early.executor.runMain();
    EXPECT(early, "watch, read, linked 1", "and the hop reads again");
}

void testChanges() {
    g_context = "changes";
    Rig rig;
    rig.reader.start();
    rig.executor.runMain();
    rig.host.took();
    rig.host.marks = kA.toString() + " linked:traktor\n";
    rig.host.notify();
    rig.host.notify();
    EXPECT(rig, "", "not inside the notify");
    rig.executor.runMain();
    EXPECT(rig, "read, linked 1, marks changed", "one read and one word for both");
    rig.host.marks += "# a comment\n";
    rig.reader.refresh();
    rig.reader.refresh();
    EXPECT(rig, "read, linked 1", "refresh reads at once, once a turn");
    rig.executor.runMain();
    EXPECT(rig, "", "the same playlists: nobody is told");
    rig.host.marks.clear();
    rig.reader.refresh();
    EXPECT(rig, "read, linked 0", "the next turn reads again, and tells nobody from inside");
    rig.host.marks = kB.toString() + " linked:traktor\n";
    rig.reader.changed();
    rig.executor.runMain();
    EXPECT(rig, "marks changed, read, linked 1, marks changed", "told, then the reread's own");
}

void testNotifyOffMain() {
    g_context = "a notify on another thread";
    Rig rig;
    rig.reader.start();
    rig.executor.runMain();
    rig.host.took();
    const auto heardBy = [&](bool worker) {
        if (worker) {
            rig.executor.post(jl::Priority::Default, rig.host.notify);
            rig.executor.runWorkers();
        } else {
            rig.host.notify();
        }
        rig.executor.postMain([&] { rig.host.log.push_back("next"); });
        rig.executor.runMain();
    };
    heardBy(false);
    EXPECT(rig, "read, linked 0, next", "on main the read is the next hop");
    heardBy(true);
    EXPECT(rig, "next, read, linked 0", "from elsewhere it asks once it is on main");
    rig.executor.post(jl::Priority::Default, rig.host.notify);
    rig.executor.runWorkers();
    rig.reader.stop();
    rig.executor.runMain();
    EXPECT(rig, "unwatch", "and not after a stop");
}

void testKinds() {
    g_context = "kinds";
    Rig rig;
    CHECK(rig.resolve(kA) == KindPin(), "no mark, Browsing off");
    EXPECT(rig, "read, linked 0", "asks for no owner and no style");
    rig.host.onNow = true;
    rig.host.owners[PanelRole::Browser] = kBrowser;
    const KindPin search = rig.resolve(kBrowser);
    CHECK(search.kind == PlaylistKind::Search && search.style == kDisplayStyleGrid, "the Browser");
    EXPECT(rig, "owner browser, radio?, style", "by its owner");
    rig.host.radio = true;
    CHECK(rig.resolve(kBrowser).kind == PlaylistKind::Radio, "with a radio in it");
    rig.host.took();
}

void testRadioMark() {
    g_context = "a saved radio's mark";
    Rig rig;
    rig.host.marks = kA.toString() + " linked:traktor\n";
    rig.reader.markSavedRadio(kB, "radio:tidal");
    EXPECT(rig, "read, write", "written");
    CHECK(rig.host.marks.find("linked:traktor") != std::string::npos, "the other marks stay");
    rig.reader.markSavedRadio(kB, "radio:tidal");
    EXPECT(rig, "read", "not twice");
    rig.executor.runMain();
    EXPECT(rig, "read, linked 1", "and read a hop later without a notify");
    CHECK(rig.resolve(kB).kind == PlaylistKind::Radio, "known");
}

void testBrowserKind() {
    g_context = "the Browser's kind";
    Rig rig;
    rig.reader.browserMayHaveChanged();
    rig.executor.runMain();
    EXPECT(rig, "", "nothing with Browsing off");
    CHECK(rig.reader.browserKind() == PlaylistKind::Search && rig.host.took().empty(), "Search, unasked");
    rig.host.on = true;
    rig.reader.browserMayHaveChanged();
    rig.reader.browserMayHaveChanged();
    EXPECT(rig, "", "nothing inside a playlist callback");
    rig.executor.runMain();
    EXPECT(rig, "radio?, browser kind changed", "the first answer is said, once");
    rig.reader.browserMayHaveChanged();
    rig.executor.runMain();
    EXPECT(rig, "radio?", "the same is not");
    rig.host.radio = true;
    rig.reader.browserMayHaveChanged();
    rig.executor.runMain();
    EXPECT(rig, "radio?, browser kind changed", "another is");
    rig.host.on = false;
    rig.reader.browserMayHaveChanged();
    rig.host.on = true;
    rig.reader.browserMayHaveChanged();
    rig.executor.runMain();
    EXPECT(rig, "radio?, browser kind changed", "said anew after Browsing was off");
    rig.reader.browserMayHaveChanged();
    rig.host.on = false;
    rig.executor.runMain();
    EXPECT(rig, "", "turned off before the hop");
}

void testStop() {
    g_context = "stop";
    Rig rig;
    rig.host.on = true;
    rig.reader.start();
    rig.executor.runMain();
    rig.host.marks = kA.toString() + " linked:traktor\n";
    rig.reader.refresh();
    rig.reader.changed();
    rig.reader.browserMayHaveChanged();
    rig.host.took();
    rig.reader.stop();
    rig.executor.runMain();
    EXPECT(rig, "unwatch", "the hops still queued do nothing");
    rig.reader.changed();
    rig.reader.refresh();
    rig.reader.markSavedRadio(kB, "radio:tidal");
    rig.reader.browserMayHaveChanged();
    rig.executor.runMain();
    EXPECT(rig, "", "nor does a later call");
    CHECK(rig.resolve(kA).kind == PlaylistKind::Linked, "what was read still answers");

    Rig late;
    late.reader.start();
    late.reader.stop();
    late.executor.runMain();
    EXPECT(late, "unwatch", "stopped before the start's hop");
}

}  // namespace

int main() {
    testStart();
    testChanges();
    testNotifyOffMain();
    testKinds();
    testRadioMark();
    testBrowserKind();
    testStop();
    TEST_MAIN_END();
}
