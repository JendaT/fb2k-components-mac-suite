//
//  TidalLog.h
//
//  Logging funnel with a pluggable backend. No foobar2000
//  SDK dependency, so modules that log (ManifestParser, URLUtils, StreamCache)
//  compile standalone for unit tests. The default backend is a no-op;
//  fb2k/TidalHost.cpp installs foobar2000's console when it starts.
//

#pragma once

#include "common/Base.h"
#include <atomic>
#include <string>

JL_COMPONENT_BEGIN(tidal)

enum class LogLevel { Debug, Info, Error };

// Backend receives the fully "[Tidal] "-prefixed message.
using LogBackend = void (*)(LogLevel level, const char* message);

// Pass nullptr to restore the no-op backend. Any thread may log meanwhile.
void setLogBackend(LogBackend backend);

// Cached debug-logging flag (avoids a configStore lookup on every logDebug).
// TidalConfig::refreshDebugLoggingCache() syncs it from the stored pref.
std::atomic<bool>& debugLoggingCacheRef();

inline bool isDebugLoggingCached() {
    return debugLoggingCacheRef().load(std::memory_order_relaxed);
}

void logMessage(LogLevel level, const char* message);

// Debug logging helper (dropped unless debug logging is enabled)
inline void logDebug(const char* message) {
    if (isDebugLoggingCached()) {
        logMessage(LogLevel::Debug, message);
    }
}

inline void logDebug(const std::string& message) {
    logDebug(message.c_str());
}

// Always log (not conditional on debug mode)
inline void logInfo(const char* message) {
    logMessage(LogLevel::Info, message);
}

inline void logError(const char* message) {
    logMessage(LogLevel::Error, message);
}

JL_COMPONENT_END
