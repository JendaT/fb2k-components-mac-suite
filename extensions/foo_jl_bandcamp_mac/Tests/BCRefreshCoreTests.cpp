#include "TestHarness.h"
#include "../src/Core/BCRefreshCore.h"

using namespace bcrefresh;

int main() {
    g_context = "outcome";
    Outcome a = outcomeForFinish(0, 5);
    CHECK(a.recordSuccess && !a.showError, "nothing skipped");
    a = outcomeForFinish(0, 0);
    CHECK(a.recordSuccess && !a.showError, "empty collection is fine");
    Outcome b = outcomeForFinish(2, 5);
    CHECK(!b.recordSuccess && !b.showError, "some skipped, albums shown: retry later, no error");
    Outcome c = outcomeForFinish(3, 0);
    CHECK(!c.recordSuccess && c.showError, "all skipped, none shown: error");
    TEST_MAIN_END();
}
