//
//  IntakeAtExitTests.cpp
//  foo_jl_intake
//
//  The empty tables that everybody shares have to outlive exit(): it runs while the loader's lane may still ask for them.
//

#include "intake/IntakeLibraryIndex.h"
#include "intake/IntakeMountAliases.h"
#include "intake/IntakeSnapshot.h"
#include "intake/IntakeVolumeTable.h"
#include "common/tests/Check.h"

#include <cstdlib>
#include <memory>

using namespace jl::intake;

namespace {

// Trivial, so they are still good in the handler.
std::weak_ptr<const void> *g_shared[4];

// Registered before the first use, so it runs after the destructors of whatever that use made, and before Check.h looks
// whether the tests came to their end.
void lookAgain() {
    for (const auto *shared : g_shared) {
        if (shared->expired()) jl::test::finished = false;
    }
}

} // anonymous namespace

TEST(theEmptyTablesOutliveExit) {
    CHECK_EQ(std::atexit(lookAgain), 0);
    int n = 0;
    for (const std::shared_ptr<const void> &shared : std::initializer_list<std::shared_ptr<const void>>{
             LibraryIndex::empty(), MountAliases::none(), IntakeSnapshot::empty(), VolumeTable::empty()}) {
        CHECK(shared != nullptr);
        g_shared[n++] = new std::weak_ptr<const void>(shared);
    }
}
