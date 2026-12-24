#include "tidal/TidalLog.h"
#include "common/tests/Check.h"
#include <string>
#include <vector>

using namespace jl::tidal;

namespace {
std::vector<std::string> lines;
void keep(LogLevel level, const char* message) {
    lines.push_back(std::string(level == LogLevel::Error ? "E " : level == LogLevel::Info ? "I " : "D ") + message);
}
}

TEST(silentWithoutBackend) {
    logInfo("nobody listens");
    setLogBackend(keep);
    logInfo("one");
    setLogBackend(nullptr);
    logError("two");
    CHECK_EQ(lines.size(), 1);
    CHECK_EQ(lines[0], "I [Tidal] one");
}

TEST(debugOnlyWhenSwitchedOn) {
    lines.clear();
    setLogBackend(keep);
    debugLoggingCacheRef() = false;
    CHECK(!isDebugLoggingCached());
    logDebug("hidden");
    logError("shown");
    debugLoggingCacheRef() = true;
    CHECK(isDebugLoggingCached());
    logDebug(std::string("caf\u00e9"));
    CHECK_EQ(lines.size(), 2);
    CHECK_EQ(lines[0], "E [Tidal] shown");
    CHECK_EQ(lines[1], "D [Tidal] caf\u00e9");
    debugLoggingCacheRef() = false;
    setLogBackend(nullptr);
}
