//
//  RoleBandTextTests.cpp
//  foo_simplaylist_mac
//
//  What a bound panel's band says (Core/RoleBandText.h, p7-design D224): a guid panel's playlist by its name, kept to
//  one line with UTF-8 whole, and "Playlist not found" once it's gone, neither with a button; and each state's name on
//  the probe's line, which never carries the text. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/RoleBandText.h"
#include "TestHarness.h"

#include <cstdio>
#include <cstring>
#include <string>

using namespace simplaylist;

namespace {

#define CHECK_STR(actual, expected, what)                                                               \
    do {                                                                                                \
        g_checks++;                                                                                     \
        const std::string chk_a = (actual);                                                             \
        const std::string chk_e = (expected);                                                           \
        if (chk_a != chk_e) {                                                                           \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, chk_a.c_str(), chk_e.c_str()); \
        }                                                                                               \
    } while (0)

}  // namespace

int main() {
    g_context = "name";
    {
        const RoleBandText band = roleBandText(RoleBandState::Name, "Test Playlist");
        CHECK_STR(band.text, "Test Playlist", "the playlist's name, as it is");
        CHECK(band.button.empty(), "no button");
    }
    CHECK_STR(roleBandText(RoleBandState::Name, "").text, "", "an empty name stays empty");
    CHECK_STR(roleBandText(RoleBandState::Name, "Two\nLines").text, "Two Lines", "a line break becomes a space");
    CHECK_STR(roleBandText(RoleBandState::Name, "a\r\nb\tc").text, "a  b c", "each control character one space");
    CHECK_STR(roleBandText(RoleBandState::Name, std::string("x\x7Fy")).text, "x y", "DEL too");
    CHECK_STR(roleBandText(RoleBandState::Name, std::string("nul\0end", 7)).text, "nul end", "a NUL in the name too");
    // U+00E9 and U+266B as UTF-8: every byte of a multibyte sequence is 0x80 or above, so none is touched.
    const std::string accented = "Caf\xC3\xA9 \xE2\x99\xAB";
    CHECK_STR(roleBandText(RoleBandState::Name, accented).text, accented, "UTF-8 passes through whole");
    CHECK_EQ(roleBandText(RoleBandState::Name, accented).text.size(), accented.size(), "byte for byte");

    g_context = "not found";
    {
        const RoleBandText band = roleBandText(RoleBandState::NotFound, "Test Playlist");
        CHECK_STR(band.text, "Playlist not found", "D205's text, whatever name is passed");
        CHECK(band.button.empty(), "no button");
    }
    CHECK_STR(roleBandText(RoleBandState::NotFound, "").text, "Playlist not found", "with none");

    g_context = "probe names";
    CHECK_STR(roleBandStateName(RoleBandState::Name), "name", "name");
    CHECK_STR(roleBandStateName(RoleBandState::NotFound), "not_found", "not_found");
    // One token each on the "# panel" line: no space, no '='.
    for (RoleBandState state : {RoleBandState::Name, RoleBandState::NotFound}) {
        const char *name = roleBandStateName(state);
        CHECK(std::strchr(name, ' ') == nullptr && std::strchr(name, '=') == nullptr, "one token");
    }

    g_context = "bandLine";
    CHECK_STR(bandLine(""), "", "empty");
    CHECK_STR(bandLine("plain"), "plain", "nothing to change");
    CHECK_STR(bandLine("\x01\x1F "), "   ", "the control range's ends; a space stays a space");

    TEST_MAIN_END();
}
