#include "tidal/TidalSettings.h"
#include "common/tests/Check.h"
#include <string_view>

using namespace jl::tidal;

TEST(storedKeys) {
    CHECK_EQ(std::string_view(kConfigPrefix), "tidal.");
    CHECK_EQ(std::string_view(kPreferredQuality), "preferred_quality");
    CHECK_EQ(std::string_view(kDebugLogging), "debug_logging");
    CHECK_EQ(std::string_view(kCacheStreamUrls), "cache_stream_urls");
    CHECK_EQ(std::string_view(kDASHEnabled), "dash_enabled");
    CHECK_EQ(std::string_view(kLibraryRoot), "library_root");
    CHECK_EQ(std::string_view(kLastSaveFolder), "last_save_folder");
    CHECK_EQ(std::string_view(kIncomeFolder), "income_folder");
    CHECK_EQ(std::string_view(kSaveFlat), "save_flat");
    CHECK_EQ(std::string_view(kGenreMap), "genre_map");
    CHECK_EQ(std::string_view(kSignInDisplay), "signin_display");
    CHECK_EQ(std::string_view(kUseReplayGain), "use_replaygain");
    CHECK_EQ(std::string_view(kDownloadEnabled), "TI_download_on");
}

TEST(defaults) {
    CHECK_EQ(kDefaultPreferredQuality, 4);
    CHECK_EQ(kDefaultSignInDisplay, 1);
    CHECK(kDefaultCacheStreamUrls);
    CHECK(kDefaultDASHEnabled);
    CHECK(kDefaultUseReplayGain);
    CHECK(!kDefaultDownloadEnabled);
}

TEST(storedQuality) {
    const int asked[] = {0, 1, 2, 2, 4};
    for (int stored = 0; stored < 5; ++stored) CHECK_EQ(int(preferredQualityFromStored(stored)), asked[stored]);
    // A defect: a number that is no quality goes through.
    CHECK_EQ(int(preferredQualityFromStored(7)), 7);
    CHECK_EQ(int(preferredQualityFromStored(-1)), -1);
}

TEST(storedSignInDisplay) {
    for (int stored = 0; stored < 3; ++stored) CHECK_EQ(signInDisplayFromStored(stored), stored);
    CHECK_EQ(signInDisplayFromStored(3), 1);
    CHECK_EQ(signInDisplayFromStored(-1), 1);
}
