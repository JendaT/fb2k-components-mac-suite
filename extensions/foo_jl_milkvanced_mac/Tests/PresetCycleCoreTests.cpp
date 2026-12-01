#include "TestHarness.h"
#include "../src/Core/PresetCycleCore.h"
#include <algorithm>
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

    // Similar mode: P/<Category>/<Style>/<preset>.
    // 0-2 A/x, 3-4 A/y, 5-6 B/z (sorted order).
    const std::vector<std::string> pack = {
        "P/A/x/1.milk","P/A/x/2.milk","P/A/x/3.milk",
        "P/A/y/1.milk","P/A/y/2.milk",
        "P/B/z/1.milk","P/B/z/2.milk"};
    auto folderOfIdx = [](int i) { return i <= 2 ? 0 : (i <= 4 ? 1 : 2); };

    g_context = "similar-grouping";
    {
        milk::PresetCycle q(pack, 1);
        CHECK(q.folderCount() == 3, "three folders");
        CHECK(q.folderOf(0) == 0 && q.folderOf(4) == 1 && q.folderOf(6) == 2, "folder ids");
    }

    g_context = "similar-shuffle";
    for (uint32_t seed = 1; seed <= 40; seed++) {
        milk::PresetCycle q(pack, seed);
        q.setShuffle(true);
        q.setSimilar(true);
        q.setCurrent(0);
        std::vector<int> seq = {0};
        for (int i = 0; i < 6; i++) seq.push_back(q.next());
        std::vector<int> sorted = seq;
        std::sort(sorted.begin(), sorted.end());
        CHECK(sorted == std::vector<int>({0,1,2,3,4,5,6}), "no repeats within a run");
        CHECK(folderOfIdx(seq[1]) == 0 && folderOfIdx(seq[2]) == 0, "stays in folder until exhausted");
        CHECK(folderOfIdx(seq[3]) == 1 && folderOfIdx(seq[4]) == 1, "sibling folder before another category");
        CHECK(folderOfIdx(seq[5]) == 2 && folderOfIdx(seq[6]) == 2, "other category last");
        int after = q.next();
        CHECK(after >= 0 && after != seq[6], "continues after everything shown");
        CHECK(folderOfIdx(after) != 2, "new run moves on rather than repeating the folder");
    }

    g_context = "similar-random";
    {
        milk::PresetCycle q(pack, 5);
        q.setShuffle(true);
        q.setSimilar(true);
        q.setCurrent(3);
        int a = q.random();
        CHECK(a == 4, "R stays in folder");
        int b = q.random();
        CHECK(folderOfIdx(b) == 0, "then sibling folder");
    }

    g_context = "similar-sequential";
    {
        milk::PresetCycle q(pack, 1);
        q.setSimilar(true);
        q.setCurrent(1);
        std::vector<int> seq;
        for (int i = 0; i < 6; i++) seq.push_back(q.next());
        CHECK(seq == std::vector<int>({2,0,3,4,5,6}), "alphabetical within folder, then next folder");
    }

    g_context = "similar-failed";
    {
        milk::PresetCycle q(pack, 3);
        q.setShuffle(true);
        q.setSimilar(true);
        q.skipFailed(2);          // marks 2, moves to 3
        q.setCurrent(0);
        for (int i = 0; i < 30; i++) CHECK(q.next() != 2, "failed preset skipped");
    }

    g_context = "similar-single-folder";
    {
        milk::PresetCycle q({"P/s/a.milk","P/s/b.milk","P/s/c.milk"}, 9);
        q.setShuffle(true);
        q.setSimilar(true);
        std::vector<int> seq = {q.current()};
        seq.push_back(q.next());
        seq.push_back(q.next());
        std::vector<int> sorted = seq;
        std::sort(sorted.begin(), sorted.end());
        CHECK(sorted == std::vector<int>({0,1,2}), "single folder covers all without repeats");
        for (int i = 0; i < 20; i++) { int before = q.current(); CHECK(q.next() != before, "keeps going"); }
        milk::PresetCycle s2({"P/s/a.milk","P/s/b.milk","P/s/c.milk"}, 9);
        s2.setSimilar(true);
        CHECK(s2.next() == 1 && s2.next() == 2 && s2.next() == 0, "single folder sequential");
    }

    g_context = "similar-off";
    {
        milk::PresetCycle q(pack, 1);
        q.setSimilar(false);
        q.setCurrent(2);
        CHECK(q.next() == 3 && q.next() == 4 && q.previous() == 3, "old sequential behaviour");
        milk::PresetCycle a(pack, 11), b(pack, 11);
        a.setShuffle(true); b.setShuffle(true);
        b.setSimilar(true); b.setSimilar(false);
        bool same = true;
        for (int i = 0; i < 30; i++) same = same && (a.next() == b.next());
        CHECK(same, "similar off matches plain shuffle");
    }

    g_context = "similar-previous";
    {
        milk::PresetCycle q(pack, 4);
        q.setShuffle(true);
        q.setSimilar(true);
        int p0 = q.current(); int p1 = q.next(); int p2 = q.next();
        CHECK(q.previous() == p1, "prev history 1");
        CHECK(q.previous() == p0, "prev history 2");
        (void)p2;
        milk::PresetCycle s2(pack, 4);
        s2.setSimilar(true);
        s2.setCurrent(3);
        int n1 = s2.next(); int n2 = s2.next();
        CHECK(s2.previous() == n1, "sequential similar prev walks history");
        (void)n2;
    }
    TEST_MAIN_END();
}
