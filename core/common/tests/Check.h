#pragma once
#include <atomic>
#include <cmath>
#include <concepts>
#include <cstdio>
#include <cstdlib>
#include <exception>
#include <string>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>
#include "common/Base.h"

// One test file is one program: this header has its main.
//
//   TEST(name) { CHECK(x); CHECK_EQ(actual, expected); CHECK_NEAR(actual, expected, tolerance); }
//
// One expression each: CHECK(x, "text") doesn't compile, since the comma would make it always pass. C strings are
// compared as text. Checks may run on any thread. A program that ends before all tests have run fails, whatever its exit code was.

JL_BEGIN
namespace test {
struct Case { const char* name; void (*body)(); };
inline std::vector<Case> cases;
inline std::atomic<const char*> current = "";
inline std::atomic<int> checks = 0, failures = 0;
inline std::atomic<bool> finished = false;
struct AtExit {
    ~AtExit() {
        if (finished) return;
        std::printf("TESTS FAILED: the program ended in [%s]\n", current.load());
        std::fflush(stdout);
        std::_Exit(1);
    }
};
inline AtExit atExit;
struct Add { Add(const char* name, void (*body)()) { cases.push_back({name, body}); } };

template <class T> concept Integer = std::integral<T> && !std::same_as<T, bool> && !std::same_as<T, char>
    && !std::same_as<T, char8_t> && !std::same_as<T, char16_t> && !std::same_as<T, char32_t>;

template <class T> std::string shown(const T& v) {
    if constexpr (std::same_as<T, bool>) return v ? "true" : "false";
    else if constexpr (std::is_enum_v<T>) return shown(static_cast<std::underlying_type_t<T>>(v));
    else if constexpr (std::signed_integral<T>) return std::to_string(static_cast<long long>(v));
    else if constexpr (std::integral<T>) return std::to_string(static_cast<unsigned long long>(v));
    else if constexpr (std::floating_point<T>) { char b[40]; std::snprintf(b, sizeof b, "%.17g", static_cast<double>(v)); return b; }
    else if constexpr (std::convertible_to<const T&, std::string_view>) return '"' + std::string(std::string_view(v)) + '"';
    else return "(a value that can't be printed)";
}

template <class T> const T& only(const T& v) { return v; }
template <class T> concept CString = std::is_convertible_v<const T&, const char*> && !std::is_null_pointer_v<T>;

inline void report(bool ok, const char* file, int line, const std::string& what) {
    ++checks;
    if (ok) return;
    ++failures;
    std::printf("FAIL %s:%d [%s] %s\n", file, line, current.load(), what.c_str());
    std::fflush(stdout);                                           // in case the next line crashes
}
template <class A, class B> void equal(const A& a, const B& b, const char* text, const char* file, int line) {
    bool ok;
    if constexpr (Integer<A> && Integer<B>) ok = std::cmp_equal(a, b);
    else if constexpr (CString<A> && CString<B>) ok = std::string_view(a) == std::string_view(b);
    else ok = a == b;
    report(ok, file, line, ok ? std::string() : std::string(text) + ": got " + shown(a) + ", expected " + shown(b));
}
inline void near_(double a, double b, double tolerance, const char* text, const char* file, int line) {
    const bool ok = std::fabs(a - b) <= tolerance || a == b;
    report(ok, file, line, ok ? std::string() : std::string(text) + ": got " + shown(a) + ", expected " + shown(b));
}
inline int runAll() {
    for (const Case& c : cases) {
        current = c.name;
        try { c.body(); }
        catch (const std::exception& e) { report(false, "", 0, std::string("threw ") + e.what()); }
        catch (...) { report(false, "", 0, "threw something that isn't a std::exception"); }
    }
    if (checks == 0) std::printf("no checks ran\n");
    const bool passed = failures == 0 && checks > 0;
    std::printf("TESTS %s: %d checks, %d failures\n", passed ? "PASSED" : "FAILED", checks.load(), failures.load());
    finished = true;
    return passed ? 0 : 1;
}
}
JL_END

#define CHECK(...) jl::test::report(static_cast<bool>(jl::test::only(__VA_ARGS__)), __FILE__, __LINE__, #__VA_ARGS__)
#define CHECK_EQ(a, ...) jl::test::equal((a), jl::test::only(__VA_ARGS__), #a, __FILE__, __LINE__)
#define CHECK_NEAR(a, b, tol) jl::test::near_((a), (b), (tol), #a, __FILE__, __LINE__)
#define TEST(name)                                                       \
    static void jlTest_##name();                                         \
    static const jl::test::Add jlAdd_##name(#name, jlTest_##name);       \
    static void jlTest_##name()

int main() { return jl::test::runAll(); }
