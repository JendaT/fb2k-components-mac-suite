#pragma once
#include "common/Path.h"
#include "common/tests/Check.h"

// These suites say for each check what it stands for. That text and g_context are in the line of a failed check.
inline std::string g_context;

// The tests run on both systems, so they name the style of their paths.
inline constexpr auto kPosix = jl::path::Style::Posix, kWindows = jl::path::Style::Windows;

JL_BEGIN
namespace test {
inline void said(bool ok, const char* file, int line, const char* what, const std::string& more = {}) {
    report(ok, file, line, ok ? std::string() : "[" + g_context + "] " + what + more);
}
template <class A, class B> void saidEqual(const A& a, const B& b, const char* file, int line, const char* what) {
    bool ok;
    if constexpr (Integer<A> && Integer<B>) ok = std::cmp_equal(a, b);
    else ok = a == b;
    said(ok, file, line, what, ok ? std::string() : ": got " + shown(a) + ", expected " + shown(b));
}
}
JL_END

#undef CHECK
#undef CHECK_EQ
#define CHECK(condition, what) jl::test::said(static_cast<bool>(condition), __FILE__, __LINE__, what)
#define CHECK_EQ(actual, expected, what) jl::test::saidEqual((actual), (expected), __FILE__, __LINE__, what)
#define CHECK_FLOAT_EQ(actual, expected, what) \
    jl::test::said(std::fabs((actual) - (expected)) <= 0.001, __FILE__, __LINE__, what)
