#include "biography/BiographyText.h"
#include "common/tests/Check.h"
using namespace jl::biography;

TEST(emptyPanel) {
    CHECK_EQ(emptyMessage(""), "No track playing");
    CHECK(emptyMessage("Hakan Polat") != emptyMessage(""));
    CHECK_EQ(emptyMessage("Hakan Polat"), "No biography found for Hakan Polat");
    CHECK_EQ(emptyMessage("Şevval Sam"), "No biography found for Şevval Sam");
    CHECK_EQ(emptyMessage(" "), "No biography found for  ");
}

TEST(loadingPanel) {
    CHECK_EQ(loadingMessage(""), "Loading biography...");
    CHECK_EQ(loadingMessage("Ørjan 🦊"), "Loading biography for Ørjan 🦊...");
}

TEST(errorPanel) { CHECK_EQ(kNoBiographyTitle, "No biography available"); }
