#include "simplaylist/DragRules.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::simplaylist;

TEST(whenPromisesGo) {
    const double end = 1000;
    struct Row { const char* what; double now, lastRead, wait; };
    for (const Row& r : {Row{"no read: the grace, from the drag's end", end, 0, 5},
                         {"and then they go", end + 5, 0, 0},
                         {"a read before the end changes nothing", end, end - 2, 5},
                         {"a read after the end: the grace, from that read", end + 5, end + 3, 3},
                         {"and then they go", end + 8, end + 3, 0},
                         {"reads going on keep them", end + 110, end + 109, 4},
                         {"up to the limit", end + 119, end + 118, 1},
                         {"where they go, with a read just gone", end + 120, end + 119.9, 0},
                         {"and past it", end + 400, end + 399, -280}}) CHECK_NEAR(dragPromiseRetractWait(r.now, end, r.lastRead), r.wait, 1e-9);
}

TEST(whatGoesAsAUrl) {
    for (const char* yes : {"tidal://track/1", "soundcloud://sounds/1", "mixcloud://a/b/", "http://example.com/a", "https://example.com/a"}) CHECK(dragsAsUrl(yes));
    for (const char* no : {"file:///m/a.flac", "mac-volume://ab/b.cue", "ftp://example.com/a", "tidal://", "/m/a.flac", ""}) CHECK(!dragsAsUrl(no));
}
