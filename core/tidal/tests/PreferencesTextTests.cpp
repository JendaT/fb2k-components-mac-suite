#include "tidal/PreferencesText.h"
#include "common/tests/Check.h"

using namespace jl::tidal;

TEST(qualities) {
    CHECK_EQ(prefs::qualityIndex(Quality::HiResLossless), std::size_t(0));
    CHECK_EQ(prefs::qualityIndex(Quality::Lossless), std::size_t(1));
    CHECK_EQ(prefs::qualityIndex(Quality::High), std::size_t(2));
    CHECK_EQ(prefs::qualityIndex(Quality::Low), std::size_t(3));
    CHECK_EQ(prefs::qualityIndex(static_cast<Quality>(17)), std::size_t(0));
}

TEST(statusLines) {
    CHECK_EQ(prefs::kStatusLines.size(), std::size_t(3));
    CHECK_EQ(std::string(prefs::kStatusLines[SignInDisplayHidden]), "Show nothing");
    CHECK_EQ(std::string(prefs::kStatusLines[SignInDisplayEmail]), "Show email");
    CHECK_EQ(std::string(prefs::kStatusLines[SignInDisplayUsername]), "Show username");
}
