#include "HostTextCases.h"
#include "album_art/HostText.h"
#include "common/tests/Check.h"

TEST(asFoundationReadIt) {
    for (const auto& [bytes, expected] : kHostTexts) CHECK(jl::album_art::hostText(bytes) == expected);
}
