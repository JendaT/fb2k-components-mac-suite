//
//  IntakePathTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakePath (file:// strip, lexical normalization, NFC,
//  the ASCII folder of a non-ASCII path).
//
//  All paths are synthetic.
//

#include "intake/IntakePath.h"
#include "intake/tests/Suite.h"

#include <string>
#include <string_view>

using jl::intake::PathStatus;

// Normalizes through the copying overload and compares with `want`.
static void checkNormal(const char *input, const char *want) {
    std::string out;
    const PathStatus status = jl::intake::normalizePath(input, out, kPosix);
    CHECK(status == PathStatus::Ok && out == want,
          (std::string("normalize(\"") + input + "\"): got " + jl::intake::pathStatusName(status) + " \"" + out +
           "\", expected \"" + want + "\"").c_str());
}

static void checkStatus(const char *input, PathStatus want) {
    std::string out = "stale";
    const PathStatus status = jl::intake::normalizePath(input, out, kPosix);
    CHECK(status == want && out.empty(),
          (std::string("normalize(\"") + input + "\"): got " + jl::intake::pathStatusName(status) + " (out \"" + out +
           "\"), expected " + jl::intake::pathStatusName(want) + " with empty out").c_str());
}

TEST(suite) {
    // --- already normal: returned as is ---
    g_context = "identity";
    checkNormal("/", "/");
    checkNormal("/income/dump/Fixture Artist - Test Album/01.flac",
                "/income/dump/Fixture Artist - Test Album/01.flac");
    checkNormal("/a/.hidden/b", "/a/.hidden/b");
    checkNormal("/a/..b/c", "/a/..b/c");
    checkNormal("/a/.../b", "/a/.../b");
    checkNormal("/a/b.", "/a/b.");

    // --- lexical normalization table ---
    g_context = "lexical";
    checkNormal("/a/b/", "/a/b");
    checkNormal("/a//b", "/a/b");
    checkNormal("//a/b", "/a/b");
    checkNormal("///", "/");
    checkNormal("/a/./b", "/a/b");
    checkNormal("/a/b/.", "/a/b");
    checkNormal("/./a", "/a");
    checkNormal("/a/../b", "/b");
    checkNormal("/a/b/..", "/a");
    checkNormal("/a/b/../../..", "/");
    checkNormal("/..", "/");
    checkNormal("/../a", "/a");
    checkNormal("/a/./../b//c/", "/b/c");

    // --- no filesystem access: nothing resolved against the disk ---
    g_context = "no-filesystem";
    // /private/tmp exists and /tmp links to it; a realpath or
    // stringByStandardizingPath would rewrite one into the other.
    checkNormal("/private/tmp", "/private/tmp");
    checkNormal("/tmp/intake-fixture", "/tmp/intake-fixture");
    checkNormal("/private/var/../tmp", "/private/tmp");

    // --- file:// strip ---
    g_context = "file-url";
    checkNormal("file:///a/b", "/a/b");
    checkNormal("FILE:///a/b/", "/a/b");
    checkNormal("file:///a/./b//c", "/a/b/c");
    checkNormal("file:///", "/");
    checkNormal("file:///Fixture Artist - Test Album/01 Track.flac",
                "/Fixture Artist - Test Album/01 Track.flac");
    checkStatus("file://", PathStatus::Empty);
    checkStatus("file://fixture-host/a/b", PathStatus::UnhandledScheme);

    // --- other schemes are reported, never guessed at ---
    g_context = "schemes";
    checkStatus("mac-volume://0A1B2C3D/income/a.flac", PathStatus::UnhandledScheme);
    checkStatus("http://example.invalid/a.mp3", PathStatus::UnhandledScheme);
    checkStatus("tidal://track/1", PathStatus::UnhandledScheme);
    // A native path may contain "://" anywhere after its leading '/'.
    checkNormal("/a/mac-volume://b", "/a/mac-volume:/b");

    // --- empty and relative input ---
    g_context = "empty-relative";
    checkStatus("", PathStatus::Empty);
    checkStatus("a/b", PathStatus::Relative);
    checkStatus("./a", PathStatus::Relative);
    checkStatus("~/Music/a.flac", PathStatus::Relative);
    checkStatus("file:/a/b", PathStatus::Relative);
    checkStatus("1http://x/y", PathStatus::Relative);  // not a valid scheme

    // --- NFC ---
    g_context = "nfc";
    // "Café": NFD (e + U+0301) becomes NFC (U+00E9); NFC stays.
    checkNormal("/income/Cafe\xCC\x81 Album", "/income/Caf\xC3\xA9 Album");
    checkNormal("/income/Caf\xC3\xA9 Album", "/income/Caf\xC3\xA9 Album");
    checkNormal("file:///x/../income/Cafe\xCC\x81/", "/income/Caf\xC3\xA9");
    // Hangul: conjoining jamo (NFD) compose to one syllable.
    checkNormal("/\xE1\x84\x92\xE1\x85\xA1", "/\xED\x95\x98");
    // Old Hangul letters that make no syllable: as written, all of it.
    checkNormal("/\u1113\u116Ae\u0301", "/\u1113\u116Ae\u0301");
    // Invalid UTF-8 cannot be normalized, but the bytes survive.
    checkNormal("/a/\xFF/../b\xFF", "/a/b\xFF");
    // Except A9 where a character should begin: it counts as U+FFFD, and the rest composes.
    checkNormal("/a/e\xCC\x81\xA9z", "/a/\xC3\xA9\uFFFDz");
    checkNormal("/a/\u00E9\u4A69\xA9", "/a/\u00E9\u4A69\uFFFD");
    checkNormal("/a/e\xCC\x81\xA9\xFF", "/a/e\xCC\x81\xA9\xFF");
    checkNormal("/a/e\xCC\x81\xE2\xA9", "/a/e\xCC\x81\xE2\xA9");
    checkNormal("/a/\xA9\u1113\u116Ae\u0301", "/a/\xA9\u1113\u116Ae\u0301");
    // All marks are kept, also in a run of more than 64.
    for (const int count : {31, 32, 33}) {
        std::string in = "/e", want = "/\u00EB\u0301";
        for (int i = 0; i < count; i++) in += "\u0344";
        for (int i = 1; i < count; i++) want += "\u0308\u0301";
        checkNormal(in.c_str(), want.c_str());
    }

    // --- ASCII fast path: no copy, buffer untouched ---
    g_context = "fast-path";
    {
        std::string buffer;
        std::string_view out;
        const std::string input = "/income/dump/Fixture Artist - Test Album/01.flac";
        CHECK(jl::intake::normalizePath(input, buffer, out, kPosix) == PathStatus::Ok, "fast path ok");
        CHECK(out.data() == input.data() && out.size() == input.size(),
              "normal ASCII input is returned as a view of itself");
        CHECK(buffer.empty() && buffer.capacity() < input.size(),
              "buffer was not written on the fast path");

        const std::string url = "file:///income/a.flac";
        CHECK(jl::intake::normalizePath(url, buffer, out, kPosix) == PathStatus::Ok, "file url ok");
        CHECK(out.data() == url.data() + 7 && out == "/income/a.flac",
              "file:// strip alone is still zero-copy");

        const std::string messy = "/income//a/./b/";
        CHECK(jl::intake::normalizePath(messy, buffer, out, kPosix) == PathStatus::Ok, "slow path ok");
        CHECK(out.data() == buffer.data() && out == "/income/a/b",
              "non-normal input lands in the caller's buffer");

        // A failed call leaves out empty.
        out = input;
        CHECK(jl::intake::normalizePath("relative", buffer, out, kPosix) == PathStatus::Relative &&
                  out.empty(),
              "out is cleared on failure");
    }

    // --- input viewing the caller's own buffer (normalize in place) ---
    g_context = "aliasing";
    {
        std::string buf = "/x/../y";
        std::string_view out;
        CHECK(jl::intake::normalizePath(buf, buf, out, kPosix) == PathStatus::Ok && out == "/y",
              "input viewing buffer: lexical result is correct");
        CHECK(out.data() == buf.data(), "result lands in the buffer");

        buf = "file:///a//Cafe\xCC\x81/";
        CHECK(jl::intake::normalizePath(buf, buf, out, kPosix) == PathStatus::Ok &&
                  out == "/a/Caf\xC3\xA9",
              "input viewing buffer: file:// strip, lexical and NFC");

        buf = "/income/dump/../Fixture Artist - Test Album/./01.flac";
        const std::string_view tail = std::string_view(buf).substr(7);  // "/dump/../..."
        CHECK(jl::intake::normalizePath(tail, buf, out, kPosix) == PathStatus::Ok &&
                  out == "/Fixture Artist - Test Album/01.flac",
              "input viewing the middle of buffer");

        std::string same = "/a//b/";
        CHECK(jl::intake::normalizePath(same, same, kPosix) == PathStatus::Ok && same == "/a/b",
              "copying overload with input == out (slow path)");
        same = "file:///a/b";
        CHECK(jl::intake::normalizePath(same, same, kPosix) == PathStatus::Ok && same == "/a/b",
              "copying overload with input == out (zero-copy path)");
    }

    // --- idempotence: a second pass returns the same bytes ---
    // Callers may normalize, rewrite (mount alias, B3), and let the
    // index normalize again.
    g_context = "idempotent";
    {
        const char *inputs[] = {
            "/a/./../b//c/", "file:///x/../income/Cafe\xCC\x81/", "/\xE1\x84\x92\xE1\x85\xA1",
            "/a/\xFF/../b\xFF", "/smbfs:fixture-share/income/Fixture Artist - Test Album",
        };
        int stable = 0;
        for (const char *in : inputs) {
            std::string once, twice;
            if (jl::intake::normalizePath(in, once, kPosix) == PathStatus::Ok &&
                jl::intake::normalizePath(once, twice, kPosix) == PathStatus::Ok && once == twice) {
                stable++;
            }
        }
        CHECK_EQ(stable, 5, "normalize(normalize(x)) == normalize(x)");
    }
    // The exception: three Tibetan vowel signs after another mark need two passes.
    checkNormal("/\u0721\u0303\u0F73", "/\u0721\u0303\u0F71\u0F72");
    checkNormal("/\u0721\u0303\u0F71\u0F72", "/\u0721\u0F71\u0F72\u0303");
    checkNormal("/\u0721\u0303\u0F75", "/\u0721\u0303\u0F71\u0F74");
    checkNormal("/\u0721\u0303\u0F71\u0F74", "/\u0721\u0F71\u0F74\u0303");
    checkNormal("/\u0721\u0303\u0F81", "/\u0721\u0303\u0F71\u0F80");
    checkNormal("/\u0721\u0303\u0F71\u0F80", "/\u0721\u0F71\u0F80\u0303");

    // --- mount-alias keys (PLAN.md B3): must start with '/' ---
    g_context = "alias-key";
    checkNormal("/smbfs:fixture-share/income/Fixture Artist - Test Album",
                "/smbfs:fixture-share/income/Fixture Artist - Test Album");
    checkNormal("/smbfs:fixture-share/income//A/", "/smbfs:fixture-share/income/A");
    checkStatus("smbfs:fixture-share/income/A", PathStatus::Relative);

    // --- the ASCII folder of a non-ASCII path (asciiFolderOf) ---
    g_context = "ascii-folder";
    {
        auto folder = [](const char *input) {
            std::string_view head = "stale";
            if (!jl::intake::asciiFolderOf(input, head)) return std::string(head.empty() ? "-" : "stale!");
            return std::string(head);
        };
        CHECK(folder("/income/Artist/Cafe\xCC\x81 Album/01.flac") == "/income/Artist",
              "NFD name: the folder before its segment");
        CHECK(folder("/income/Artist/Caf\xC3\xA9 Album/01.flac") == "/income/Artist", "NFC name: the same");
        CHECK(folder("/income/Artist/Album/01 Cafe\xCC\x81.flac") == "/income/Artist/Album",
              "a non-ASCII file name");
        CHECK(folder("FILE:///income/Cafe\xCC\x81/a.flac") == "/income", "file://, any case: the native part");
        CHECK(folder("/a/./b//Cafe\xCC\x81") == "/a/./b/", "the head is raw, not normalized");
        CHECK(folder("/a/Cafe\xCC\x81/./x//y") == "/a", "'.' and empty segments after it are harmless");
        CHECK(folder("/a/Cafe\xCC\x81/..b/x") == "/a", "a \"..b\" segment is a name");
        CHECK(folder("/a/b/Cafe\xCC\x81/../../c") == "-", "a \"..\" after the head could pop into it");
        CHECK(folder("/a/b/Cafe\xCC\x81/..") == "-", "a trailing \"..\" too");
        CHECK(folder("/Cafe\xCC\x81/a.flac") == "-", "non-ASCII in the first segment: no folder");
        CHECK(folder("/income/Artist/01.flac") == "-", "an ASCII path");
        CHECK(folder("relative/Cafe\xCC\x81") == "-", "a relative path");
        CHECK(folder("mac-volume://X/Cafe\xCC\x81") == "-", "another scheme");
        CHECK(folder("file://host/a/Cafe\xCC\x81") == "-", "file:// with a host");
        CHECK(folder("") == "-", "empty");
        CHECK(folder("/a/\xFF/b") == "/a", "invalid UTF-8 counts as non-ASCII");

        // The promise: normalize(input) lies strictly under normalize(head).
        const char *inputs[] = {
            "/income/Artist/Cafe\xCC\x81 Album/01.flac", "file:///x/../income/Cafe\xCC\x81/",
            "/a/./b//Cafe\xCC\x81/./x", "/a/b/../c/\xE1\x84\x92\xE1\x85\xA1/d", "//a/\xFF/../b",
            "/a/..//Cafe\xCC\x81",
        };
        int under = 0;
        int tried = 0;
        for (const char *in : inputs) {
            std::string_view head;
            if (!jl::intake::asciiFolderOf(in, head)) continue;
            tried++;
            std::string full, folderKey;
            if (jl::intake::normalizePath(in, full, kPosix) != PathStatus::Ok ||
                jl::intake::normalizePath(head, folderKey, kPosix) != PathStatus::Ok) {
                continue;
            }
            const std::string prefix = folderKey == "/" ? "/" : folderKey + "/";
            if (full.size() > prefix.size() && full.compare(0, prefix.size(), prefix) == 0) under++;
        }
        CHECK_EQ(tried, 5, "five of the inputs have a folder (\"//a/\\xFF/../b\" has a \"..\")");
        CHECK_EQ(under, tried, "each normalized input lies strictly under its normalized folder");
    }

    // --- status names ---
    g_context = "names";
    CHECK(std::string(jl::intake::pathStatusName(PathStatus::Ok)) == "Ok", "Ok name");
    CHECK(std::string(jl::intake::pathStatusName(PathStatus::UnhandledScheme)) == "UnhandledScheme",
          "UnhandledScheme name");
}

TEST(windows) {
    using namespace jl::intake;
    g_context = "windows";
    std::string key;
    const auto keyOf = [&](std::string_view path) { return normalizePath(path, key, kWindows) == PathStatus::Ok ? key : "-"; };
    CHECK_EQ(keyOf("D:\\Music\\A"), "D:/Music/A", "a drive");
    CHECK_EQ(keyOf("file://d:/Music/./x/..//A/"), "D:/Music/A", "file://, dots and the case of the drive");
    CHECK_EQ(keyOf("\\\\nas\\music\\A"), "//nas/music/A", "a share");
    CHECK_EQ(keyOf("FILE://\\\\nas\\music\\A"), "//nas/music/A", "file:// before a share");
    CHECK_EQ(keyOf("D:\\Bjo\xCC\x88rk"), "D:/Bj\xC3\xB6rk", "NFC");
    CHECK_EQ(keyOf("D:\\"), "D:/", "a whole drive");
    CHECK_EQ(keyOf("\\\\nas\\music"), "//nas/music/", "a whole share");
    for (const std::string path : {"D:/Music/A", "//nas/music/A", "D:/", "//nas/music/"}) CHECK_EQ(keyOf(path), path, "a key is its own key");
    for (const std::string path : {"/Music", "Music", "D:Music", "\\Music"}) {
        CHECK(normalizePath(path, key, kWindows) == PathStatus::Relative && key.empty(), "no drive or share");
    }
    CHECK(normalizePath("http://x/y", key, kWindows) == PathStatus::UnhandledScheme, "another scheme");
    CHECK(normalizePath("file://", key, kWindows) == PathStatus::Empty && normalizePath("", key, kWindows) == PathStatus::Empty,
          "nothing");
    std::string buffer = "D:\\a\\..\\b";
    std::string_view view;
    CHECK(normalizePath(buffer, buffer, view, kWindows) == PathStatus::Ok && view == "D:/b", "in place");
    CHECK(pathOfKey("D:/Music/A", kWindows) == "D:\\Music\\A" && pathOfKey("/a/b", kPosix) == "/a/b", "a key as a path");
    CHECK(normalizePath("D:\\Music", key, kPosix) == PathStatus::Relative, "Posix knows no drive");

    CHECK(lastComponent("D:\\Music/A\\/", kWindows) == "A" && lastComponent("\\\\nas\\music", kWindows) == "music" &&
              lastComponent("D:\\", kWindows) == "D:" && lastComponent("A", kWindows) == "A" && lastComponent("", kWindows).empty(),
          "the last component");
    CHECK(lastComponent("/a/b//", kPosix) == "b" && lastComponent("/a\\b", kPosix) == "a\\b" && lastComponent("//", kPosix).empty() &&
              lastComponent("", kPosix).empty(),
          "from \"/\"");
}
