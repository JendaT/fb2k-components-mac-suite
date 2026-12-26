//
//  ChangedTracksTests.cpp
//  foo_simplaylist_mac
//
//  A list of changed tracks (ChangedTracks.h) keeps no more than twice its distinct tracks plus a batch, however
//  often the same tracks change, loses none, and a short list is never sorted.
//

#include "simplaylist/ChangedTracks.h"
#include "TestHarness.h"

#include <algorithm>
#include <cstddef>
#include <set>
#include <vector>

using namespace jl::simplaylist;

namespace {

// metadb_handle_list's three calls over ints, and how often it was sorted.
struct List {
    std::vector<int> items;
    int sorts = 0;

    void add_items(const std::vector<int> &more) { items.insert(items.end(), more.begin(), more.end()); }
    size_t get_count() const { return items.size(); }
    void sort_by_pointer_remove_duplicates() {
        sorts++;
        std::sort(items.begin(), items.end());
        items.erase(std::unique(items.begin(), items.end()), items.end());
    }
};

std::vector<int> range(int from, int count) {
    std::vector<int> out;
    for (int i = 0; i < count; i++) out.push_back(from + i);
    return out;
}

}  // namespace

int main() {
    g_context = "a short list";
    {
        List list;
        size_t mark = kChangedDedupFloor;
        for (int pass = 0; pass < 4; pass++) noteChanged(list, mark, range(0, 1000));
        CHECK(list.sorts == 0, "under the floor: never sorted");
        CHECK(list.get_count() == 4000, "every add kept");
        CHECK(mark == kChangedDedupFloor, "the mark untouched");
        noteChanged(list, mark, range(0, 1000));
        CHECK(list.sorts == 1, "past the floor: sorted once");
        CHECK(list.get_count() == 1000, "the duplicates dropped");
        CHECK(mark == kChangedDedupFloor, "twice what is left is under the floor: the floor");
    }

    g_context = "the same tracks, pass after pass";
    {
        const int tracks = 100000;
        List list;
        size_t mark = kChangedDedupFloor;
        size_t most = 0;
        for (int pass = 0; pass < 20; pass++) {
            noteChanged(list, mark, range(0, tracks));
            most = std::max(most, list.get_count());
        }
        CHECK(most <= (size_t)tracks * 2, "never more than twice the distinct tracks");
        CHECK(list.sorts <= 11, "sorted at most every second pass");
        const std::set<int> distinct(list.items.begin(), list.items.end());
        CHECK(distinct.size() == (size_t)tracks, "no track lost");
    }

    g_context = "distinct tracks";
    {
        List list;
        size_t mark = kChangedDedupFloor;
        for (int batch = 0; batch < 64; batch++) noteChanged(list, mark, range(batch * 1000, 1000));
        CHECK(list.get_count() == 64000, "all kept");
        CHECK(list.sorts <= 5, "the mark doubles: a few sorts, not one a batch");
        CHECK(mark >= list.get_count(), "the mark ahead of the list");
    }

    g_context = "an emptied list";
    {
        List list;
        size_t mark = kChangedDedupFloor;
        noteChanged(list, mark, range(0, 10000));
        CHECK(mark == 20000, "twice the 10000 left");
        list.items.clear();
        mark = kChangedDedupFloor;
        noteChanged(list, mark, range(0, 10));
        CHECK(list.sorts == 1 && list.get_count() == 10, "starts over at the floor");
    }

    TEST_MAIN_END();
}
