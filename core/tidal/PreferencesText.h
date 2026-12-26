//
//  PreferencesText.h
//
//  Texts and choices of the preferences page, from its top
//

#pragma once

#include "tidal/TidalSettings.h"
#include <array>

JL_COMPONENT_BEGIN(tidal)

namespace prefs {

inline constexpr char kTitle[] = "Tidal Integration";

// The account, whose changing texts are in AccountPanel.h.
inline constexpr char kAccount[] = "Account";
inline constexpr char kReconnect[] = "Reconnect";
inline constexpr char kBrowserHelp[] =
    "Sign in in the browser. When TIDAL shows a page that says it can't be found or similar, copy that page's address and paste it here.";
inline constexpr char kPastePlaceholder[] = "https://tidal.com/android/login/auth?code=...";
inline constexpr char kFinishBrowser[] = "Finish sign-in";
inline constexpr char kCancelBrowser[] = "Cancel";

inline constexpr char kQuality[] = "Audio Quality";
struct QualityChoice {
    Quality quality;
    const char *title;
};
// HI_RES (MQA) is deliberately absent: TIDAL retired MQA on 2024-07-24 and the
// official SDK marks the value deprecated.
inline constexpr std::array<QualityChoice, 4> kQualities{{{Quality::HiResLossless, "HiFi Plus (up to 24-bit/192kHz)"},
                                                          {Quality::Lossless, "Lossless (16-bit/44.1kHz FLAC)"},
                                                          {Quality::High, "High (320kbps AAC)"},
                                                          {Quality::Low, "Normal (96kbps AAC)"}}};
/// The first for a quality that isn't offered.
std::size_t qualityIndex(Quality quality);
inline constexpr char kQualityNote[] =
    "Actual quality depends on your Tidal subscription. DRM-protected HiFi content falls back to lower quality.";
inline constexpr char kReplayGain[] = "Use TIDAL ReplayGain";
inline constexpr char kReplayGainNote[] =
    "Turn off if your local files have no ReplayGain tags: with foobar2000's ReplayGain processing on, Tidal tracks would otherwise play "
    "quieter.";

inline constexpr char kAdvanced[] = "Advanced";
inline constexpr char kDebugLog[] = "Enable debug logging";
inline constexpr char kDash[] = "Download LOSSLESS via DASH segments";
inline constexpr char kStatusLine[] = "Browser status line:";
/// By SignInDisplay.
inline constexpr std::array kStatusLines{"Show nothing", "Show email", "Show username"};

// Only while downloads are on.
inline constexpr char kLibrary[] = "Library";
inline constexpr char kChoose[] = "Choose\xE2\x80\xA6";
inline constexpr char kClear[] = "Clear";
inline constexpr char kNoFolder[] = "Not configured";
inline constexpr char kLibraryNote[] =
    "Enables \"Save to library\" in the playlist context menu: selected tracks are downloaded into this folder using the music.hq layout. "
    "Leave unset to disable the feature.";
inline constexpr char kIntake[] = "Intake folder:";
inline constexpr char kIntakeNote[] =
    "Enables \"Save to intake folder\": tracks are saved here in album folders and their playlist entries switch to the saved files. Run "
    "intake scan to file them.";
inline constexpr char kPickLibrary[] = "Choose the music library root (e.g. music.hq)";
inline constexpr char kPickIntake[] = "Choose intake's income folder";

}

JL_COMPONENT_END
