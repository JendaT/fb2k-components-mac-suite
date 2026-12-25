//
//  HostTextTests.cpp
//  foo_simplaylist_mac
//
//  What counts as text from the host. Stored path keys and group headers go by it.
//

#include "simplaylist/HostText.h"
#include "TestHarness.h"

#include <optional>
#include <string>

using namespace jl::simplaylist;

int main() {
    g_context = "ascii";
    CHECK(isAsciiText("") && isAsciiText("A\x7F") && !isAsciiText("A\x80"), "below 0x80");
    CHECK(readHostText("") == "", "nothing is a text");
    CHECK(readHostText("One Two") == "One Two", "as it is");

    g_context = "UTF-8";
    CHECK(readHostText("M\xC3\xA1j") == "M\xC3\xA1j", "as it is");
    CHECK(readHostText("\xC2\xA9 X") == "\xC2\xA9 X", "a copyright sign of two bytes stays");
    CHECK(!readHostText("A\xFF"), "no text");
    CHECK(!readHostText("A\xC3"), "a character cut off");

    g_context = "A9 where a character should begin";
    CHECK(readHostText("\xA9 X") == "\xEF\xBF\xBD X", "in front");
    CHECK(readHostText("A\xA9") == "A\xEF\xBF\xBD", "at the end");
    CHECK(readHostText("\xC3\x89\xA9") == "\xC3\x89\xEF\xBF\xBD", "after a whole character");
    CHECK(!readHostText("\xA9\xFF"), "beside what's invalid, no text");

    g_context = "byte order marks";
    CHECK(readHostText("\xEF\xBB\xBFX") == "X", "one in front goes");
    CHECK(readHostText("\xEF\xBB\xBF\xEF\xBB\xBFX") == "\xEF\xBB\xBFX", "of two the second stays");
    CHECK(readHostText("X\xEF\xBB\xBF") == "X\xEF\xBB\xBF", "one further on stays");
    TEST_MAIN_END();
}
