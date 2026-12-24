//
//  IntakeLogTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakeLog (level gating, unfiltered lines, backend swap,
//  no-op default).
//  Compiled standalone under ASan+UBSan.
//

#include "intake/IntakeLog.h"
#include "intake/tests/Suite.h"

#include <string>
#include <vector>

using jl::intake::LogLevel;

namespace {

struct Entry {
    LogLevel level;
    std::string message;
};

std::vector<Entry> g_first;
std::vector<Entry> g_second;

void firstBackend(LogLevel level, const char *message) {
    g_first.push_back({level, message});
}

void secondBackend(LogLevel level, const char *message) {
    g_second.push_back({level, message});
}

void logOneOfEach() {
    jl::intake::logError("e");
    jl::intake::logInfo("i");
    jl::intake::logDebug(std::string("d"));
}

} // namespace

TEST(suite) {
    // --- compiled-in default: tests build without DEBUG, so Release's Info ---
    g_context = "default-level";
    CHECK(jl::intake::logLevel() == LogLevel::Info, "default threshold is Info without DEBUG");
    CHECK(!jl::intake::isLogEnabled(LogLevel::Debug), "Debug is off by default without DEBUG");

    // --- default backend is a no-op: logging before install must not crash ---
    g_context = "no-backend";
    jl::intake::setLogLevel(LogLevel::Debug);
    logOneOfEach();
    jl::intake::logMessage(LogLevel::Error, nullptr);
    CHECK(true, "logging with no backend installed does not crash");

    // --- prefix and delivery ---
    g_context = "delivery";
    jl::intake::setLogBackend(firstBackend);
    jl::intake::setLogLevel(LogLevel::Debug);
    jl::intake::logInfo("loaded 3 roots");
    CHECK_EQ(g_first.size(), 1, "one message delivered");
    CHECK(!g_first.empty() && g_first[0].message == "[intake] loaded 3 roots",
          "message carries the [intake] prefix");
    CHECK(!g_first.empty() && g_first[0].level == LogLevel::Info, "level is passed through");
    jl::intake::logMessage(LogLevel::Error, nullptr);
    CHECK(g_first.size() == 2 && g_first[1].message == "[intake] ",
          "null message logs as an empty one");

    // --- level gating ---
    g_context = "gating";
    g_first.clear();
    jl::intake::setLogLevel(LogLevel::Debug);
    logOneOfEach();
    CHECK_EQ(g_first.size(), 3, "Debug threshold passes all three levels");

    g_first.clear();
    jl::intake::setLogLevel(LogLevel::Info);
    logOneOfEach();
    CHECK_EQ(g_first.size(), 2, "Info threshold drops Debug");
    CHECK(g_first.size() == 2 && g_first[0].message == "[intake] e" &&
              g_first[1].message == "[intake] i",
          "Info threshold keeps Error and Info in order");

    g_first.clear();
    jl::intake::setLogLevel(LogLevel::Error);
    logOneOfEach();
    CHECK(g_first.size() == 1 && g_first[0].level == LogLevel::Error,
          "Error threshold keeps only Error");

    CHECK(jl::intake::isLogEnabled(LogLevel::Error), "Error is always enabled");
    CHECK(!jl::intake::isLogEnabled(LogLevel::Info), "Info disabled at Error threshold");

    // --- unfiltered: delivered whatever the threshold (decor_stats) ---
    g_context = "unfiltered";
    g_first.clear();
    jl::intake::setLogLevel(LogLevel::Error);
    jl::intake::logUnfiltered(LogLevel::Info, std::string("decor_stats: batch 1"));
    jl::intake::logUnfiltered(LogLevel::Debug, nullptr);
    CHECK(g_first.size() == 2 && g_first[0].message == "[intake] decor_stats: batch 1" &&
              g_first[0].level == LogLevel::Info,
          "an Info line passes the Error threshold, prefixed, its level kept");
    CHECK(g_first.size() == 2 && g_first[1].message == "[intake] " && g_first[1].level == LogLevel::Debug,
          "a null message is an empty one");

    // --- integer levels from the preference are clamped ---
    g_context = "clamp";
    jl::intake::setLogLevel(7);
    CHECK(jl::intake::logLevel() == LogLevel::Debug, "level above 2 clamps to Debug");
    jl::intake::setLogLevel(-3);
    CHECK(jl::intake::logLevel() == LogLevel::Error, "level below 0 clamps to Error");
    jl::intake::setLogLevel(1);
    CHECK(jl::intake::logLevel() == LogLevel::Info, "level 1 is Info");

    // --- backend swap ---
    g_context = "swap";
    g_first.clear();
    g_second.clear();
    jl::intake::setLogLevel(LogLevel::Debug);
    jl::intake::setLogBackend(secondBackend);
    jl::intake::logInfo("after swap");
    CHECK(g_first.empty(), "old backend receives nothing after the swap");
    CHECK(g_second.size() == 1 && g_second[0].message == "[intake] after swap",
          "new backend receives the message");

    // --- removing the backend restores the no-op ---
    g_context = "remove";
    jl::intake::setLogBackend(nullptr);
    logOneOfEach();
    CHECK(g_first.empty() && g_second.size() == 1, "no backend receives anything after removal");
}
