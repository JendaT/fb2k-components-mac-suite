//
//  TidalConfig.h
//
//  Configuration storage using fb2k::configStore (persists on macOS)
//

#pragma once

#include <SDK/foobar2000.h>
#include "tidal/TidalSettings.h"
#include "tidal/TidalLog.h"
#include <string>

JL_COMPONENT_BEGIN(tidal)

class TidalConfig {
public:
    // Get full configuration key with prefix
    static pfc::string8 getFullKey(const char* key);

    // Type-safe getters with defaults
    static bool getConfigBool(const char* key, bool defaultVal);
    static int getConfigInt(const char* key, int defaultVal);
    static std::string getConfigString(const char* key, const char* defaultVal);

    // Type-safe setters
    static void setConfigBool(const char* key, bool value);
    static void setConfigInt(const char* key, int value);
    static void setConfigString(const char* key, const std::string& value);

    // Convenience accessors

    // Preferred audio quality
    static Quality getPreferredQuality();
    static void setPreferredQuality(Quality quality);

    // Debug logging enabled
    static bool isDebugLoggingEnabled();
    static void setDebugLoggingEnabled(bool enabled);

    // Stream URL caching enabled
    static bool isCacheEnabled();
    static void setCacheEnabled(bool enabled);

    // Enable DASH segment streaming for LOSSLESS/HiRes (default on, see
    // kDefaultDASHEnabled). When enabled, the decoder downloads all DASH
    // segments for a track upfront, assembles them into an in-memory fMP4
    // file, and hands it to fb2k's MP4 decoder. Disable if playback breaks.
    static bool isDASHEnabled();
    static void setDASHEnabled(bool enabled);

    // Personal library export ("Save to library"). Empty root disables the
    // feature entirely (context menu hidden) — this is the gate for now.
    static std::string getLibraryRoot();
    static void setLibraryRoot(const std::string& path);

    // Where "Save to folder..." last saved, so the picker opens there.
    static std::string getLastSaveFolder();
    static void setLastSaveFolder(const std::string& path);

    // "Save to folder..." without album folders (the picker's checkbox).
    static bool isSaveFlat();
    static void setSaveFlat(bool flat);

    // Intake's income folder for "Save to intake folder". Empty hides that
    // command. Set in the preferences' download section.
    static std::string getIncomeFolder();
    static void setIncomeFolder(const std::string& path);

    // Persisted artist -> genre-collection choices, serialized JSON object.
    static std::string getGenreMapJSON();
    static void setGenreMapJSON(const std::string& json);

    // Publish Tidal's ReplayGain values on Tidal tracks (see
    // kDefaultUseReplayGain). foobar2000's own ReplayGain mode still decides
    // whether any gain is applied.
    static bool isReplayGainEnabled();
    static void setReplayGainEnabled(bool enabled);

    // What the browser status line shows when idle (see SignInDisplay).
    static int getSignInDisplay();
    static void setSignInDisplay(int mode);

    // Master gate for the library-download feature. Off by default and not
    // exposed in preferences; when off, the "Save to library" context menu and
    // the preferences Library section are both hidden regardless of the
    // configured root. Enable by writing "tidal.TI_download_on" in the fb2k
    // config store (docs/hidden-options.md).
    static bool isDownloadFeatureEnabled();
};

// Sync the TidalLog debug-flag cache from the stored pref.
// Call after changing the setting (and once at component init).
inline void refreshDebugLoggingCache() {
    debugLoggingCacheRef() = TidalConfig::isDebugLoggingEnabled();
}

JL_COMPONENT_END
