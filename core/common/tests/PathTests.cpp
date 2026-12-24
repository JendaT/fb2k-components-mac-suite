#include <random>
#include "common/Path.h"
#include "common/tests/Check.h"

namespace path = jl::path;
using enum path::Style;

namespace {
std::string listed(std::string_view p, path::Style s) {
    std::string out;
    for (const std::string_view c : path::components(p, s)) out.append(out.empty() ? "" : "|").append(c);
    return out;
}
bool within(std::string_view p, std::string_view folder) { return path::isWithin(p, folder, Windows); }
}

TEST(posixRoot) {
    CHECK_EQ(path::root("/a/b", Posix), "/");
    CHECK_EQ(path::root("//a", Posix), "/");
    CHECK_EQ(path::root("a/b", Posix), "");
    CHECK_EQ(path::root("", Posix), "");
    CHECK_EQ(path::root("C:\\a", Posix), "");
    CHECK(path::isAbsolute("/", Posix));
    CHECK(!path::isAbsolute("~/a", Posix));
}

TEST(windowsRoot) {
    CHECK_EQ(path::root("C:\\Music\\a", Windows), "C:\\");
    CHECK_EQ(path::root("c:/Music", Windows), "c:\\");
    CHECK_EQ(path::root("C:\\", Windows), "C:\\");
    CHECK_EQ(path::root("\\\\nas\\music\\a", Windows), "\\\\nas\\music\\");
    CHECK_EQ(path::root("\\\\nas\\music", Windows), "\\\\nas\\music\\");
    CHECK_EQ(path::root("//nas/music/a", Windows), "\\\\nas\\music\\");
    CHECK_EQ(path::root("\\\\nas", Windows), "\\\\nas\\");
    CHECK_EQ(path::root("\\\\?\\C:\\a", Windows), "\\\\?\\C:\\");
    CHECK_EQ(path::root("\\\\?\\UNC\\nas\\music\\a", Windows), "\\\\?\\UNC\\nas\\music\\");
    CHECK_EQ(path::root("\\\\?\\Volume{1-2}\\a", Windows), "\\\\?\\Volume{1-2}\\");
    CHECK_EQ(path::root("\\\\?\\C:/a\\b", Windows), "\\\\?\\C:/a\\");
    CHECK_EQ(path::root("\\\\.\\PhysicalDrive0", Windows), "\\\\.\\PhysicalDrive0\\");
    for (const char* p : {"C:", "C:a", "\\a", "/a", "a\\b", "1:\\a", "\\\\", "", "\xC3\xA9:\\a"}) {
        CHECK_EQ(path::root(p, Windows), "");
        CHECK(!path::isAbsolute(p, Windows));
    }
}

TEST(posixNormalize) {
    CHECK_EQ(path::normalize("/a/./b//../c/", Posix), "/a/c");
    CHECK_EQ(path::normalize("/../a", Posix), "/a");
    CHECK_EQ(path::normalize("/a/..", Posix), "/");
    CHECK_EQ(path::normalize("a/..", Posix), ".");
    CHECK_EQ(path::normalize("a/../../b", Posix), "../b");
    CHECK_EQ(path::normalize("../../a", Posix), "../../a");
    CHECK_EQ(path::normalize("", Posix), "");
    CHECK_EQ(path::normalize("/a\\..\\b", Posix), "/a\\..\\b");
    CHECK_EQ(path::normalize("/a\xFF/./b", Posix), "/a\xFF/b");
}

TEST(windowsNormalize) {
    CHECK_EQ(path::normalize("C:/a/./b//../c/", Windows), "C:\\a\\c");
    CHECK_EQ(path::normalize("C:\\..\\..\\a", Windows), "C:\\a");
    CHECK_EQ(path::normalize("C:\\a\\..", Windows), "C:\\");
    CHECK_EQ(path::normalize("C:a\\..\\..\\b", Windows), "C:..\\b");
    CHECK_EQ(path::normalize("C:a\\..", Windows), "C:");
    CHECK_EQ(path::normalize("\\a\\..\\..\\b", Windows), "\\b");
    CHECK_EQ(path::normalize("\\\\nas\\music\\..\\..\\b", Windows), "\\\\nas\\music\\b");
    CHECK_EQ(path::normalize("//nas/music", Windows), "\\\\nas\\music\\");
    CHECK_EQ(path::normalize("a/..", Windows), ".");
    CHECK_EQ(path::normalize("\\\\?\\C:\\a\\..\\b/c", Windows), "\\\\?\\C:\\a\\..\\b/c");
    // A name that looks like a drive must not become one when it moves to the front.
    CHECK_EQ(path::normalize("a\\..\\C:\\x", Windows), ".\\C:\\x");
    CHECK_EQ(path::normalize("a/../c:/b", Windows), ".\\c:\\b");
    CHECK_EQ(path::normalize(".\\C:a", Windows), ".\\C:a");
    CHECK_EQ(path::normalize("..\\C:a", Windows), "..\\C:a");
    CHECK_EQ(path::normalize("C:.\\D:a", Windows), "C:D:a");
    CHECK_EQ(path::normalize("./C:a", Posix), "C:a");
}

TEST(normalizeKeepsThePlace) {
    static const char* const pieces[] = {"/", "\\", "\\", "//", "\\\\", ".", "..", "?", "a", "B", "C:", "d:", ":", "UNC", " ", "\xC3\xA9"};
    std::mt19937 random(20261224);
    for (int i = 0; i < 200000; ++i) {
        std::string p;
        for (auto n = 1 + random() % 9; n > 0; --n) p += pieces[random() % std::size(pieces)];
        for (const path::Style s : {Posix, Windows}) {
            const std::string once = path::normalize(p, s);
            const bool same = path::normalize(once, s) == once && path::root(once, s) == path::root(p, s)
                && path::isAbsolute(once, s) == path::isAbsolute(p, s) && path::isWithin(once, p, s) && path::isWithin(p, once, s);
            if (!same) CHECK_EQ(once, "the place of " + p);
        }
    }
    CHECK(true);
}

TEST(join) {
    CHECK_EQ(path::join("/a", "b", Posix), "/a/b");
    CHECK_EQ(path::join("/a/", "/b/", Posix), "/a/b");
    CHECK_EQ(path::join("/", "b", Posix), "/b");
    CHECK_EQ(path::join("", "b", Posix), "b");
    CHECK_EQ(path::join("", "/b", Posix), "/b");
    CHECK_EQ(path::join("/a", "", Posix), "/a");
    CHECK_EQ(path::join("a", "../b", Posix), "a/../b");
    CHECK_EQ(path::join("C:\\", "a/b", Windows), "C:\\a\\b");
    CHECK_EQ(path::join("C:\\a\\", "b", Windows), "C:\\a\\b");
    CHECK_EQ(path::join("C:\\a", "D:\\b", Windows), "C:\\a\\D:\\b");
    CHECK_EQ(path::join("C:", "b", Windows), "C:b");
    CHECK_EQ(path::join("\\\\nas\\music", "a", Windows), "\\\\nas\\music\\a");
    CHECK_EQ(path::join("\\\\?\\C:\\a", "b/c", Windows), "\\\\?\\C:\\a\\b\\c");
}

TEST(names) {
    CHECK_EQ(path::fileName("/a/b.c.d/", Posix), "b.c.d");
    CHECK_EQ(path::stem("/a/b.c.d/", Posix), "b.c");
    CHECK_EQ(path::extension("/a/b.c.d/", Posix), "d");
    CHECK_EQ(path::fileName("//", Posix), "/");
    CHECK_EQ(path::extension("/a.b/c", Posix), "");
    CHECK_EQ(path::extension("Mr. Blue", Posix), "");
    CHECK_EQ(path::stem("Mr. Blue", Posix), "Mr. Blue");
    CHECK_EQ(path::stem(".hidden", Posix), ".hidden");
    CHECK_EQ(path::extension("a.", Posix), "");
    CHECK_EQ(path::extension("a.\xE2\x80\xAEgpj", Posix), "");
    CHECK_EQ(path::extension("a.\xE2\x80", Posix), "\xE2\x80");
    CHECK_EQ(path::fileName("C:\\a/b.flac", Windows), "b.flac");
    CHECK_EQ(path::fileName("C:\\a\\b.flac", Posix), "C:\\a\\b.flac");
    CHECK_EQ(path::stem("C:b.flac", Windows), "b");
    CHECK_EQ(path::fileName("C:\\", Windows), "C:\\");
    CHECK_EQ(path::fileName("\\\\nas\\my.share", Windows), "\\\\nas\\my.share");
    CHECK_EQ(path::extension("\\\\nas\\my.share", Windows), "");
    CHECK_EQ(path::stem("\\\\nas\\my.share", Windows), "\\\\nas\\my.share");
    CHECK_EQ(path::extension("\\\\nas\\my.share\\a.mp3", Windows), "mp3");
}

TEST(parentAndComponents) {
    CHECK_EQ(path::parent("/a//b/", Posix), "/a");
    CHECK_EQ(path::parent("/a", Posix), "/");
    CHECK_EQ(path::parent("/", Posix), "/");
    CHECK_EQ(path::parent("a", Posix), "");
    CHECK_EQ(path::parent("", Posix), "");
    CHECK_EQ(path::parent("C:/a/b", Windows), "C:\\a");
    CHECK_EQ(path::parent("C:\\a", Windows), "C:\\");
    CHECK_EQ(path::parent("C:\\", Windows), "C:\\");
    CHECK_EQ(path::parent("C:a", Windows), "C:");
    CHECK_EQ(path::parent("\\\\nas\\music\\a", Windows), "\\\\nas\\music\\");
    CHECK_EQ(listed("/a//b/", Posix), "/|a|b");
    CHECK_EQ(listed("a/../b", Posix), "a|..|b");
    CHECK_EQ(listed("", Posix), "");
    CHECK_EQ(listed("C:\\a/b\\", Windows), "C:\\|a|b");
    CHECK_EQ(listed("\\\\nas\\music\\a", Windows), "\\\\nas\\music\\|a");
    CHECK_EQ(listed("\\\\?\\C:\\a/b\\c", Windows), "\\\\?\\C:\\|a/b|c");
}

TEST(isWithin) {
    CHECK(path::isWithin("/a/b", "/a", Posix));
    CHECK(path::isWithin("/a", "/a/", Posix));
    CHECK(path::isWithin("/a", "/", Posix));
    CHECK(!path::isWithin("/ab", "/a", Posix));
    CHECK(!path::isWithin("/a", "/a/b", Posix));
    CHECK(!path::isWithin("/a/../b", "/a", Posix));
    CHECK(!path::isWithin("a/b", "/a", Posix));
    CHECK(!path::isWithin("/A/b", "/a", Posix));
    CHECK(path::isWithin("a", ".", Posix));
    CHECK(!path::isWithin("../a", ".", Posix));
    CHECK(path::isWithin("../a", "..", Posix));
    CHECK(!path::isWithin("../../a", "..", Posix));
    CHECK(path::isWithin("a", "..", Posix));
    CHECK(path::isWithin(".", "..", Posix));
    CHECK(path::isWithin("..", "../..", Posix));
    CHECK(path::isWithin("../a", "../..", Posix));
    CHECK(!path::isWithin("../..", "..", Posix));
    CHECK(!path::isWithin("a", "../a", Posix));
    CHECK(!path::isWithin("/a", "..", Posix));
    CHECK(!path::isWithin("", "/", Posix));
    CHECK(!path::isWithin("/a", "", Posix));
    CHECK(within("c:/Music/a", "C:\\Music\\"));
    CHECK(!within("C:\\music\\a", "C:\\Music"));
    CHECK(!within("D:\\Music", "C:\\Music"));
    CHECK(!within("C:\\Musical", "C:\\Music"));
    CHECK(within("\\\\NAS\\music\\a", "\\\\nas\\Music"));
    CHECK(!within("\\\\nas\\music2\\a", "\\\\nas\\music"));
    CHECK(!within("C:a", "C:\\"));
    CHECK(within("C:a", "C:.."));
    CHECK(!within("D:a", "C:.."));
    CHECK(!within("a", "C:.."));
    CHECK(!within("\\\\?\\C:\\a", "\\\\?\\C:\\.."));      // a name there
    CHECK(!within("\\\\?\\C:\\a\\..", "\\\\?\\C:\\a"));
}

TEST(safeFileName) {
    const path::NameRules mac, windows{'_', 255, true};
    CHECK_EQ(path::safeFileName("AC/DC: \"Live\"?\t", mac), "AC_DC: \"Live\"?_");
    CHECK_EQ(path::safeFileName("a\x7F" "b", mac), "a_b");
    CHECK_EQ(path::safeFileName("a\\b.", mac), "a\\b.");
    CHECK_EQ(path::safeFileName("", mac), "_");
    CHECK_EQ(path::safeFileName(".", mac), "_");
    CHECK_EQ(path::safeFileName("..", mac), "_");
    CHECK_EQ(path::safeFileName("/", {'.', 255, false}), "_");
    CHECK_EQ(path::safeFileName("a/b", {'/', 255, false}), "a_b");
    CHECK_EQ(path::safeFileName("a:b", {'\xC3', 255, true}), "a_b");
    CHECK_EQ(path::safeFileName("a/b", {'-', 255, false}), "a-b");
    CHECK_EQ(path::safeFileName("a\\b:c*d?e\"f<g>h|i", windows), "a_b_c_d_e_f_g_h_i");
    CHECK_EQ(path::safeFileName("R.E.M. . ", windows), "R.E.M");
    CHECK_EQ(path::safeFileName(" ..", windows), "_");
    for (const char* name : {"CON", "con.txt", "Nul .tar.gz", "COM0", "lpt9.x", "COM\xC2\xB2", "CONOUT$", "aux"})
        CHECK_EQ(path::safeFileName(name, windows), std::string("_") + name);
    for (const char* name : {"CONCERT", "COM", "COM10", "LPTx", "a.con", "CON", "aux"})
        CHECK_EQ(path::safeFileName(name, mac), name);
    for (const char* name : {"CONCERT", "COM", "COM10", "LPTx", "a.con"}) CHECK_EQ(path::safeFileName(name, windows), name);
}

TEST(safeFileNameLength) {
    CHECK_EQ(path::safeFileName(std::string(300, 'a'), {}), std::string(255, 'a'));
    CHECK_EQ(path::safeFileName("ab\xC3\xA9" "c", {'_', 3, false}), "ab");
    CHECK_EQ(path::safeFileName("ab\xC3\xA9" "c", {'_', 4, false}), "ab\xC3\xA9");
    CHECK_EQ(path::safeFileName("a\xF0\x9F\x8E\xB5", {'_', 4, false}), "a");
    CHECK_EQ(path::safeFileName("ab. cd", {'_', 4, true}), "ab");
    CHECK_EQ(path::safeFileName("concert", {'_', 3, true}), "_co");
    CHECK_EQ(path::safeFileName("CON.a", {'_', 5, true}), "_CON");
    CHECK_EQ(path::safeFileName("abc", {'_', 0, false}), "a");
    CHECK_EQ(path::safeFileName("\x80\x80\x80\x80\x80\x80\x80", {'_', 5, false}), "\x80\x80\x80\x80\x80");
}

TEST(fb2kLocations) {
    CHECK_EQ(path::fromFb2k("file:///a/b%20c#1").value_or("none"), "/a/b%20c#1");
    CHECK_EQ(path::fromFb2k("FILE://C:\\a").value_or("none"), "C:\\a");
    CHECK_EQ(path::fromFb2k("file://\\\\nas\\music\\a").value_or("none"), "\\\\nas\\music\\a");
    for (const char* other : {"", "file://", "file:/a", "/a", "mac-volume://1/a", "http://a/b", "unpack://zip|3|file:///a|b"})
        CHECK(!path::fromFb2k(other));
    CHECK_EQ(path::toFb2k("/a/b c"), "file:///a/b c");
    CHECK_EQ(path::toFb2k("C:\\a"), "file://C:\\a");
}
