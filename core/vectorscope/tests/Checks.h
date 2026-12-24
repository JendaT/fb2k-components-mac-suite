#pragma once
#include "common/tests/Check.h"

// Check.h with a sentence in each check, printed when it fails. The suites here were written that way, and the
// sentences say more than the expressions do.

#undef CHECK
#undef CHECK_EQ
#define CHECK(condition, what) jl::test::report(static_cast<bool>(condition), __FILE__, __LINE__, what)
#define CHECK_EQ(actual, expected, what) jl::test::equal((actual), (expected), what, __FILE__, __LINE__)
#define CHECK_FLOAT_EQ(actual, expected, what) jl::test::near_((actual), (expected), 0.001, what, __FILE__, __LINE__)
