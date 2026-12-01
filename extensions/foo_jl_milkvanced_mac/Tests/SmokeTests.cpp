//
//  SmokeTests.cpp
//  foo_jl_milkvanced_mac
//
//  Placeholder so run_tests.sh discovers a test until the Core models land.
//

#include "TestHarness.h"

int main() {
    g_context = "smoke";
    CHECK(1 + 1 == 2, "harness runs");
    TEST_MAIN_END();
}
