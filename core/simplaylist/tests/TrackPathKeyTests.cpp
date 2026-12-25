//
//  TrackPathKeyTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/TrackPathKey.h: a path's composed and decomposed forms give one key; the subsong keeps two tracks of one
//  file apart; ASCII is recognised; a path that isn't UTF-8 keys as its bytes; null.
//

#include "simplaylist/TrackPathKey.h"
#include "TestHarness.h"

#include <string>

using namespace jl::simplaylist;

int main() {
    // "Sufi Music of Türkie" as the Media Library has it from an SMB share (u + U+0308) and as a playlist has it (U+00FC).
    const char *decomposed = "file:///M/Hakan Polat/Sufi Music of Tu\xCC\x88rkie (vol. 5)/01 Segah Taksim.mp3";
    const char *composed = "file:///M/Hakan Polat/Sufi Music of T\xC3\xBCrkie (vol. 5)/01 Segah Taksim.mp3";

    g_context = "ascii";
    CHECK(isAsciiPath("file:///M/Artist/01 Track.flac"), "an ASCII path");
    CHECK(!isAsciiPath(decomposed), "a decomposed path");
    CHECK(!isAsciiPath(composed), "a composed path");
    CHECK(isAsciiPath(""), "the empty path");
    CHECK(isAsciiPath(nullptr), "null");

    g_context = "key";
    CHECK(nfcPathKey(decomposed, 0) == nfcPathKey(composed, 0), "both forms give one key");
    CHECK(nfcPathKey(decomposed, 0) == std::string(composed) + "\n0", "the key is the composed form");
    CHECK(nfcPathKey(composed, 0) != nfcPathKey(composed, 1), "a subsong keeps two tracks of one file apart");
    CHECK(nfcPathKey(composed, 0) != nfcPathKey("file:///M/Hakan Polat/Sufi Music of Turkie (vol. 5)/01 Segah Taksim.mp3", 0),
          "a plain u is another file");
    CHECK(nfcPathKey("file:///M/Bj\xC3\xB6rk", 3) == std::string("file:///M/Bj\xC3\xB6rk\n3"), "a composed path as it is");

    g_context = "edge";
    const std::string invalid = std::string("file:///M/A\xFF") + "B";
    CHECK(nfcPathKey(invalid.c_str(), 0) == invalid + "\n0", "invalid UTF-8 keys as its bytes");
    CHECK(nfcPathKey("\xA9 X", 0) == "\xEF\xBF\xBD X\n0", "a copyright sign from Latin-1 reads as U+FFFD");
    CHECK(nfcPathKey("A\xA9", 0) == "A\xEF\xBF\xBD\n0", "at the end too");
    CHECK(nfcPathKey("\xA9\xFF", 0) == "\xA9\xFF\n0", "not beside what's invalid anyway");
    CHECK(nfcPathKey("\xEF\xBB\xBFX", 0) == "X\n0", "a byte order mark in front goes");
    CHECK(nfcPathKey("\xEF\xBB\xBF\xEF\xBB\xBFX", 0) == "\xEF\xBB\xBFX\n0", "one of two");
    CHECK(nfcPathKey(nullptr, 2) == std::string("\n2"), "null keys as the subsong alone");

    TEST_MAIN_END();
}
