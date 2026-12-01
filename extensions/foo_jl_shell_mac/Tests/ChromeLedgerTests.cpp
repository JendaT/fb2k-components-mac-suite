//
//  ChromeLedgerTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for Core/ChromeLedger: who asks a window for which
//  titlebar, when its originals are saved and restored, and the yield rule
//  (P13c). Built and run by Scripts/run_tests.sh, which gates
//  Scripts/build.sh.
//

#include "../src/Core/ChromeLedger.h"

#include <cstdio>

static int g_checks = 0;
static int g_failures = 0;

#define CHECK(cond)                                                              \
    do {                                                                         \
        ++g_checks;                                                              \
        if (!(cond)) {                                                           \
            ++g_failures;                                                        \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);          \
        }                                                                        \
    } while (0)

using namespace jlshell;

static void testEmpty() {
    ChromeLedger ledger;
    CHECK(ledger.empty());
    CHECK(!ledger.effective().has_value());
    CHECK(!ledger.requested().has_value());
    CHECK(!ledger.yielded());
    CHECK(!ledger.release(1));  // an unknown owner changes nothing
    CHECK(ledger.empty());
}

/// A then B, release A, release B: the originals are saved once (A's first
/// request) and restored once (B's release).
static void testTwoOwners() {
    ChromeLedger ledger;
    int saves = 0, restores = 0;
    if (ledger.request(1, Titlebar::FullBleed)) ++saves;
    CHECK(ledger.effective() == Titlebar::FullBleed);
    // A layout switch: the new shell requests before the old one releases.
    if (ledger.request(2, Titlebar::Compact)) ++saves;
    CHECK(ledger.effective() == Titlebar::Compact);
    CHECK(ledger.owners() == 2);
    if (ledger.release(1)) ++restores;
    CHECK(ledger.effective() == Titlebar::Compact);  // B's request stands
    if (ledger.release(2)) ++restores;
    CHECK(saves == 1);
    CHECK(restores == 1);
    CHECK(ledger.empty());
    CHECK(!ledger.effective().has_value());
    // Releasing again restores nothing more.
    CHECK(!ledger.release(2));
}

static void testLatestWins() {
    ChromeLedger ledger;
    ledger.request(1, Titlebar::Compact);
    ledger.request(2, Titlebar::FullBleed);
    CHECK(ledger.effective() == Titlebar::FullBleed);
    // Owner 1 asks again (a Preferences change): it is the latest now.
    CHECK(!ledger.request(1, Titlebar::Standard));  // not a first request
    CHECK(ledger.effective() == Titlebar::Standard);
    CHECK(ledger.owners() == 2);  // one request per owner
    // The latest leaves: the one before it counts again.
    CHECK(!ledger.release(1));
    CHECK(ledger.effective() == Titlebar::FullBleed);
    // The same owner re-requesting replaces its request.
    ledger.request(2, Titlebar::Compact);
    CHECK(ledger.owners() == 1);
    CHECK(ledger.effective() == Titlebar::Compact);
}

static void testYield() {
    ChromeLedger ledger;
    // Only under Compact.
    ledger.request(1, Titlebar::FullBleed);
    ledger.yieldCompact();
    CHECK(!ledger.yielded());
    CHECK(ledger.effective() == Titlebar::FullBleed);

    ledger.request(1, Titlebar::Compact);
    CHECK(ledger.effective() == Titlebar::Compact);
    ledger.yieldCompact();
    CHECK(ledger.yielded());
    CHECK(ledger.effective() == Titlebar::FullBleed);  // acts as Full-bleed
    CHECK(ledger.requested() == Titlebar::Compact);    // the stored choice stays Compact

    // Another owner's Full-bleed request doesn't re-arm it; it wins anyway.
    ledger.request(2, Titlebar::FullBleed);
    CHECK(ledger.yielded());
    ledger.release(2);
    CHECK(ledger.effective() == Titlebar::FullBleed);  // still yielded

    // A new request for Compact re-arms it (a Preferences change or a new shell).
    ledger.request(3, Titlebar::Compact);
    CHECK(!ledger.yielded());
    CHECK(ledger.effective() == Titlebar::Compact);

    // The last owner leaving forgets the yield.
    ledger.yieldCompact();
    CHECK(ledger.yielded());
    ledger.release(1);
    ledger.release(3);
    CHECK(!ledger.yielded());
    CHECK(ledger.request(4, Titlebar::FullBleed));  // a first request again
}

static void testClear() {
    ChromeLedger ledger;
    ledger.request(1, Titlebar::Compact);
    ledger.yieldCompact();
    ledger.clear();
    CHECK(ledger.empty() && !ledger.yielded() && !ledger.effective().has_value());
    // Owners that release after the window closed change nothing.
    CHECK(!ledger.release(1));
    CHECK(ledger.request(2, Titlebar::Compact));
}

int main() {
    testEmpty();
    testTwoOwners();
    testLatestWins();
    testYield();
    testClear();
    std::printf("ChromeLedger: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
