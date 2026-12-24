//
//  RoleListMemoTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/RoleListMemo.h (W18b): an entry says a role playlist holds its origin's list only for that playlist, that list
//  (generation, count and order hash) and no mark since; past two playlists the oldest goes. markedSince here is
//  GroupCacheStore's rule: a mark counts when its sequence is greater than the entry's. Pure C++, compiled standalone; run
//  by Scripts/build.sh.
//

#include "simplaylist/RoleListMemo.h"
#include "TestHarness.h"

#include <cstdint>
#include <map>
#include <string>
#include <vector>

using namespace jl::simplaylist;

namespace {

PlaylistRef refOf(uint8_t n) {
    PlaylistRef ref;
    ref.bytes[0] = n;
    ref.bytes[15] = 0x5A;
    return ref;
}

// The store's marks: each playlist's last mark sequence, as GroupCacheStore keeps them, and the sequences it was asked
// about.
struct Marks {
    std::map<uint8_t, uint64_t> last;
    std::vector<uint64_t> asked;

    bool operator()(const PlaylistRef &ref, uint64_t sequence) {
        asked.push_back(sequence);
        const auto mark = last.find(ref.bytes[0]);
        return mark != last.end() && mark->second > sequence;
    }
};

const RoleList kShown{77, 200000, 0x1234};

}  // namespace

int main() {
    g_context = "an entry";
    {
        RoleListMemo memo;
        Marks marks;
        CHECK(!memo.holds(refOf(1), kShown, marks), "none: not known");
        CHECK(marks.asked.empty(), "and no mark read for a playlist with no entry");
        memo.note(refOf(1), kShown, 40);
        CHECK(memo.holds(refOf(1), kShown, marks), "the list noted, no mark since: held");
        CHECK(marks.asked == std::vector<uint64_t>{40}, "the store asked about the entry's own sequence");
    }
    {
        RoleListMemo memo;
        Marks marks;
        memo.note(refOf(1), kShown, 40);
        marks.last[1] = 41;
        CHECK(!memo.holds(refOf(1), kShown, marks), "an item event since (an undo, an edit): not known");
    }
    {
        RoleListMemo memo;
        Marks marks;
        marks.last[1] = 40;
        memo.note(refOf(1), kShown, 40);
        CHECK(memo.holds(refOf(1), kShown, marks), "a mark at the entry's own sequence (the Show's add, before it): held");
    }
    {
        RoleListMemo memo;
        Marks marks;
        memo.note(refOf(1), kShown, 40);
        marks.last[2] = 90;
        CHECK(memo.holds(refOf(1), kShown, marks), "a mark on another playlist: still held");
    }

    g_context = "another list";
    {
        RoleListMemo memo;
        Marks marks;
        memo.note(refOf(1), kShown, 40);
        CHECK(!memo.holds(refOf(1), RoleList{78, 200000, 0x1234}, marks), "another Show's generation: not known");
        CHECK(!memo.holds(refOf(1), RoleList{77, 199999, 0x1234}, marks), "another count: not known");
        CHECK(!memo.holds(refOf(1), RoleList{77, 200000, 0x4321}, marks), "another order: not known");
        CHECK(!memo.holds(refOf(2), kShown, marks), "another playlist: not known");
        CHECK(memo.holds(refOf(1), kShown, marks), "and the entry kept");
    }

    g_context = "two playlists";
    {
        RoleListMemo memo;
        Marks marks;
        const RoleList other{9, 10, 0x99};
        memo.note(refOf(1), kShown, 40);
        memo.note(refOf(2), other, 41);
        CHECK(memo.size() == 2, "both kept");
        CHECK(memo.holds(refOf(1), kShown, marks) && memo.holds(refOf(2), other, marks), "each held");
        memo.note(refOf(3), other, 42);
        CHECK(memo.size() == 2, "a third: still two");
        CHECK(!memo.holds(refOf(1), kShown, marks), "the oldest dropped");
        CHECK(memo.holds(refOf(2), other, marks) && memo.holds(refOf(3), other, marks), "the two newest kept");
    }
    {
        RoleListMemo memo;
        Marks marks;
        memo.note(refOf(1), kShown, 40);
        memo.note(refOf(2), kShown, 41);
        memo.note(refOf(1), kShown, 42);
        memo.note(refOf(3), kShown, 43);
        CHECK(memo.holds(refOf(1), kShown, marks), "a playlist noted again is the newest: kept");
        CHECK(!memo.holds(refOf(2), kShown, marks), "and the other dropped");
    }

    g_context = "noted again";
    {
        RoleListMemo memo;
        Marks marks;
        memo.note(refOf(1), kShown, 40);
        const RoleList next{78, 50000, 0x77};
        memo.note(refOf(1), next, 45);
        CHECK(memo.size() == 1, "one entry a playlist");
        CHECK(!memo.holds(refOf(1), kShown, marks), "the old list replaced");
        marks.last[1] = 44;
        CHECK(memo.holds(refOf(1), next, marks), "the new one held, as of its own sequence");
        CHECK(marks.asked.back() == 45, "asked about 45");
    }

    g_context = "forget";
    {
        RoleListMemo memo;
        Marks marks;
        memo.note(refOf(1), kShown, 40);
        memo.note(refOf(2), kShown, 41);
        memo.forget(refOf(1));
        CHECK(memo.size() == 1, "one left");
        CHECK(!memo.holds(refOf(1), kShown, marks), "the forgotten one not known");
        CHECK(memo.holds(refOf(2), kShown, marks), "the other kept");
        memo.forget(refOf(9));
        CHECK(memo.size() == 1, "forgetting one with no entry changes nothing");
    }

    TEST_MAIN_END();
}
