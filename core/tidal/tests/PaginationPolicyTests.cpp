//
//  PaginationPolicyTests.cpp
//
//  Unit tests for the pagination decision logic: short-page completion,
//  full-page continuation, and the ceiling that turns oversized
//  collections into hard failures instead of silent truncation.
//

#include "tidal/PaginationPolicy.h"
#include "common/tests/Check.h"

using namespace jl::tidal;

TEST(shortPageCompletes) {
    CHECK(actionAfterPage(37, 237, 50, 10000) == PageAction::Done);  // short page completes the collection
    CHECK(actionAfterPage(0, 200, 200, 10000) == PageAction::Done);  // empty page completes the collection
    CHECK(actionAfterPage(49, 49, 50, 10000) == PageAction::Done);  // first page short -> single-page collection
}

TEST(fullPageContinues) {
    CHECK(actionAfterPage(50, 50, 50, 10000) == PageAction::Continue);  // full first page continues
    CHECK(actionAfterPage(200, 9800, 200, 10000) == PageAction::Continue);  // full page just under ceiling continues
    // Server returning more than asked still counts as a full page
    CHECK(actionAfterPage(60, 60, 50, 10000) == PageAction::Continue);  // over-full page continues
}

TEST(ceilingFailsHard) {
    // full page at ceiling fails (never truncate)
    CHECK(actionAfterPage(200, 10000, 200, 10000) == PageAction::FailCeiling);
    CHECK(actionAfterPage(200, 10200, 200, 10000) == PageAction::FailCeiling);  // full page past ceiling fails
    // Short page at the ceiling is still a complete collection
    // short page at ceiling is complete, not failed
    CHECK(actionAfterPage(100, 10000, 200, 10000) == PageAction::Done);
}

TEST(degenerateLimit) {
    CHECK(actionAfterPage(10, 10, 0, 10000) == PageAction::Done);  // limit 0 never pages
    CHECK(actionAfterPage(10, 10, -1, 10000) == PageAction::Done);  // negative limit never pages
}

TEST(statedTotal) {
    CHECK(actionAfterPage(3, 3, 5, 50, 10000) == PageAction::Continue);  // short page below the total continues
    CHECK(actionAfterPage(2, 5, 5, 50, 10000) == PageAction::Done);  // total reached
    CHECK(actionAfterPage(50, 50, 50, 50, 10000) == PageAction::Done);  // full page at the total is the last
    CHECK(actionAfterPage(0, 3, 5, 50, 10000) == PageAction::Done);  // an empty page ends it, below the total
    // a full page past the total: the total is wrong
    CHECK(actionAfterPage(50, 50, 0, 50, 10000) == PageAction::Continue);
    CHECK(actionAfterPage(3, 10000, 20000, 50, 10000) == PageAction::FailCeiling);  // the ceiling holds
    CHECK(actionAfterPage(3, 3, -1, 50, 10000) == PageAction::Done);  // no total: a short page is the last
}
