//
//  TidalSettings.h
//
//  Stored keys, defaults and the rules for stored values. All keys have the prefix.
//

#pragma once

#include "tidal/TidalConstants.h"

JL_COMPONENT_BEGIN(tidal)

// Configuration key prefix
inline constexpr const char* kConfigPrefix = "tidal.";

// Configuration keys
inline constexpr const char* kPreferredQuality = "preferred_quality";
inline constexpr const char* kDebugLogging = "debug_logging";
inline constexpr const char* kCacheStreamUrls = "cache_stream_urls";
inline constexpr const char* kDASHEnabled = "dash_enabled";
inline constexpr const char* kLibraryRoot = "library_root";
inline constexpr const char* kLastSaveFolder = "last_save_folder";
inline constexpr const char* kIncomeFolder = "income_folder";
inline constexpr const char* kSaveFlat = "save_flat";
inline constexpr const char* kGenreMap = "genre_map";
inline constexpr const char* kSignInDisplay = "signin_display";
inline constexpr const char* kUseReplayGain = "use_replaygain";
// Hidden gate for the personal library-download feature. Deliberately absent
// from the preferences UI: toggled by writing the config store directly, see
// docs/hidden-options.md of the Mac component. Full key: "tidal.TI_download_on".
inline constexpr const char* kDownloadEnabled = "TI_download_on";

// Default values
inline constexpr int kDefaultPreferredQuality = static_cast<int>(Quality::HiResLossless);
#ifdef DEBUG
inline constexpr bool kDefaultDebugLogging = true;
#else
inline constexpr bool kDefaultDebugLogging = false;
#endif
inline constexpr bool kDefaultCacheStreamUrls = true;
inline constexpr bool kDefaultDASHEnabled = true;
inline constexpr bool kDefaultDownloadEnabled = false;
// On: Tidal's ReplayGain is the right data for anyone whose library is tagged.
// The setting exists for libraries that are not, where applying it leaves
// Tidal tracks several dB quieter than everything around them.
inline constexpr bool kDefaultUseReplayGain = true;

// What the browser panel shows in its idle status line.
enum SignInDisplay {
    SignInDisplayHidden = 0,
    SignInDisplayEmail = 1,
    SignInDisplayUsername = 2,
};
inline constexpr int kDefaultSignInDisplay = SignInDisplayEmail;

/// The tier to ask for. A profile that still stores HI_RES (MQA) is migrated
/// to LOSSLESS, the same move Lyrion's TIDAL plugin makes: the tier no longer
/// exists, so requesting it just spends a round trip.
constexpr Quality preferredQualityFromStored(int stored) {
    const auto quality = static_cast<Quality>(stored);
    return quality == Quality::HiRes ? Quality::Lossless : quality;
}

constexpr int signInDisplayFromStored(int stored) {
    return stored < SignInDisplayHidden || stored > SignInDisplayUsername ? kDefaultSignInDisplay : stored;
}

JL_COMPONENT_END
