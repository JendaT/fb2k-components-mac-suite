//
//  TidalLog.cpp
//

#include "tidal/TidalLog.h"

JL_COMPONENT_BEGIN(tidal)

namespace {

void noopBackend(LogLevel, const char*) {}

std::atomic<LogBackend> g_backend{noopBackend};

} // anonymous namespace

void setLogBackend(LogBackend backend) {
    g_backend = backend ? backend : noopBackend;
}

std::atomic<bool>& debugLoggingCacheRef() {
#ifdef DEBUG
    static std::atomic<bool> s_cached{true};
#else
    static std::atomic<bool> s_cached{false};
#endif
    return s_cached;
}

void logMessage(LogLevel level, const char* message) {
    std::string msg = "[Tidal] ";
    msg += message;
    g_backend.load()(level, msg.c_str());
}

JL_COMPONENT_END
