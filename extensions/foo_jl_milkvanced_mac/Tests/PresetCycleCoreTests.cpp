#include "TestHarness.h"
#include "../src/Core/PresetCycleCore.h"
#include <vector>
#include <string>

int main() {
    g_context = "sort";
    CHECK(milk::sortPresetPaths({"b.milk","A.MILK","x.txt","c.prjm"}) == std::vector<std::string>({"A.MILK","b.milk","c.prjm"}), "filter+sort");

    g_context = "cycle";
    milk::PresetCycle c({"a","b","c"}, 1);
    CHECK(c.current() == 0, "start 0");
    CHECK(c.next() == 1, "next");
    CHECK(c.previous() == 0, "prev");
    CHECK(c.previous() == 2, "prev wraps");
    for (int i = 0; i < 50; i++) { int before = c.current(); CHECK(c.random() != before, "random no repeat"); }

    g_context = "auto";
    c.setLocked(true); CHECK(!c.shouldAutoAdvance(25, 20), "locked");
    c.setLocked(false); CHECK(c.shouldAutoAdvance(20, 20), "at interval");
    CHECK(!c.shouldAutoAdvance(19.9, 20), "before interval");
    CHECK(!c.shouldAutoAdvance(100, 0), "interval 0");

    g_context = "failed";
    milk::PresetCycle f({"a","b","c"}, 1);
    CHECK(f.skipFailed(0) == 1, "skip 0");
    CHECK(f.skipFailed(1) == 2, "skip 1");
    CHECK(f.skipFailed(2) == -1, "all failed");
    CHECK(f.next() == -1, "next all failed");
    CHECK(f.random() == -1, "random all failed");

    milk::PresetCycle g({"a","b","c"}, 1);
    CHECK(g.skipFailed(2) == 0, "non-current failure marks, wraps to 0");
    for (int i = 0; i < 20; i++) CHECK(g.next() != 2, "next never lands on failed");

    g_context = "empty";
    milk::PresetCycle e({}, 1);
    CHECK(e.empty(), "empty");
    CHECK(e.current() == -1, "cur -1");
    CHECK(e.next() == -1, "next -1");
    CHECK(e.previous() == -1, "prev -1");
    CHECK(e.random() == -1, "random -1");

    g_context = "indexOf";
    CHECK(c.indexOf("b") == 1, "found");
    CHECK(c.indexOf("zz") == -1, "absent");

    g_context = "shuffle";
    milk::PresetCycle s({"a","b","c"}, 7);
    s.setShuffle(true);
    for (int i = 0; i < 50; i++) { int before = s.current(); CHECK(s.next() != before, "shuffle next no repeat"); }
    milk::PresetCycle h({"a","b","c","d"}, 3);
    h.setShuffle(true);
    int p0 = h.current(); int p1 = h.next(); int p2 = h.next();
    CHECK(h.previous() == p1, "shuffle prev history 1");
    CHECK(h.previous() == p0, "shuffle prev history 2");
    (void)p2;

    g_context = "setCurrent";
    milk::PresetCycle r({"a","b","c"}, 1);
    CHECK(r.setCurrent(2) && r.current() == 2, "jump");
    CHECK(r.pathAt(2) == "c" && r.pathAt(9).empty(), "pathAt");
    CHECK(!r.setCurrent(3) && !r.setCurrent(-1) && r.current() == 2, "out of range keeps current");
    r.skipFailed(1);
    CHECK(!r.setCurrent(1), "failed not selectable");
    CHECK(r.setCurrent(0) && r.next() == 2, "next from jumped index skips failed");
    TEST_MAIN_END();
}
