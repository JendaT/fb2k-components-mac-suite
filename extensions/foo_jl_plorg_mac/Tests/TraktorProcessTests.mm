//
//  TraktorProcessTests.mm
//  foo_plorg_mac
//

#include "../src/Core/TraktorProcess.h"

#include <cstdio>

using namespace plorg_link;

static int g_failures = 0;
static int g_checks = 0;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL %s\n", what);                                           \
        }                                                                        \
    } while (0)

int main() {
    CHECK(isTraktorExecutable("/Applications/Traktor Pro 4/Traktor Pro 4.app/Contents/MacOS/Traktor Pro 4"), "Traktor");
    CHECK(isTraktorExecutable("/Applications/Traktor Pro 3.app/Contents/MacOS/Traktor Pro 3"), "an older one");
    CHECK(!isTraktorExecutable("/Applications/Traktor Pro 4/Traktor Pro 4.app/Contents/MacOS/crashpad_handler"), "its crash reporter");
    CHECK(!isTraktorExecutable("/Applications/Other.app/Contents/MacOS/Traktor"), "another application");
    CHECK(!isTraktorExecutable("/usr/bin/vim"), "a tool");
    CHECK(!isTraktorExecutable(""), "nothing");
    printf("TraktorProcess tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;
}
