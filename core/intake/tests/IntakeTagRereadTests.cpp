//
//  IntakeTagRereadTests.cpp
//  foo_jl_intake
//
//  Which playlist entries a tag write changed (Core/IntakeTagReread.h, tag
//  plan Part 1 step 6): the release folder lexically cleaned, the
//  applied files each once, bad relative paths dropped, every file of the
//  release by folder; keys built like the view's (NFC, then the mount
//  alias table), so an entry matches in NFD, under a second mount of the
//  share and through a share link, and nothing outside the release does;
//  a file's paths through the share links.
//

#include "intake/IntakeMountAliases.h"
#include "intake/IntakePath.h"
#include "intake/IntakeTagReread.h"
#include "intake/IntakeWatchSet.h"
#include "intake/tests/Suite.h"

#include <memory>
#include <string>
#include <vector>

using namespace jl::intake;

namespace {

// "Été" in NFC and NFD.
const std::string kNfc = "\xC3\x89t\xC3\xA9";
const std::string kNfd = "E\xCC\x81te\xCC\x81";

TagKeyFunction keyWith(std::shared_ptr<const MountAliases> aliases) {
    return [aliases](std::string_view path, std::string &key) {
        std::string normal;
        if (normalizePath(path, normal, kPosix) != PathStatus::Ok) return false;
        key = aliases->rewritten(normal);
        return true;
    };
}

std::vector<MountEntry> mounts() {
    return {MountEntry{"/", "/dev/disk3s1", "apfs"}, MountEntry{"/Volumes/music", "//h/music", "smbfs", false},
            MountEntry{"/Volumes/music-1", "//h/music", "smbfs", false}};
}

} // namespace

static void testRelativePaths() {
    g_context = "relative paths";
    CHECK(tagRelativePathUsable("01 One.wav") && tagRelativePathUsable("CD1/01 One.wav"), "plain paths");
    CHECK(!tagRelativePathUsable("") && !tagRelativePathUsable("/abs.wav") && !tagRelativePathUsable("../x.wav") &&
              !tagRelativePathUsable("CD1/../x.wav") && !tagRelativePathUsable("./x.wav") &&
              !tagRelativePathUsable("a//b.wav") && !tagRelativePathUsable("dir/"),
          "absolute, dot segments, empty segments refused");
    constexpr auto kPosix = jl::path::Style::Posix, kWindows = jl::path::Style::Windows;
    CHECK(tagRelativePathUsable("CD1/01 One.wav", kWindows) && tagRelativePathUsable("CD1\\01 One.wav", kWindows),
          "Windows: both separators");
    for (const char *p : {"C:x.wav", "C:\\x.wav", "\\\\nas\\music\\x.wav", "\\x.wav", "..\\x.wav", "CD1\\..\\x.wav",
                          "a.wav:stream", "dir\\"}) {
        CHECK(!tagRelativePathUsable(p, kWindows), "Windows: a drive, a share, a stream or a way out");
        CHECK(tagRelativePathUsable(p, kPosix), "the same is a plain name elsewhere");
    }
}

static void testTarget() {
    g_context = "target";
    auto aliases = MountAliases::build(mounts(), kPosix);
    const TagKeyFunction key = keyWith(aliases);
    const std::string dir = "/Volumes/music/music.hq/Fixture Artist/" + kNfc + " Album";
    TagRereadTarget t =
        tagRereadTarget(dir, {"01 One.wav", "02 Two.wav", "01 One.wav", "../escape.wav"}, false, key, kPosix);
    CHECK(t.usable() && t.dir == dir, "the CLI's folder as given");
    CHECK(t.files.size() == 2 && t.files[0] == t.dir + "/01 One.wav" && t.dropped == 1,
          "each file once, the escaping path dropped");
    CHECK_EQ(t.fileKeys.size(), 2, "two keys");

    auto matches = [&](const std::string &path) {
        std::string k;
        return key(path, k) && tagRereadMatches(t, k);
    };
    CHECK(matches("/Volumes/music/music.hq/Fixture Artist/" + kNfc + " Album/01 One.wav"), "the file itself");
    CHECK(matches("file:///Volumes/music/music.hq/Fixture Artist/" + kNfd + " Album/01 One.wav"), "file:// in NFD");
    CHECK(matches("/Volumes/music-1/music.hq/Fixture Artist/" + kNfc + " Album/02 Two.wav"),
          "under the share's second mount");
    CHECK(!matches("/Volumes/music/music.hq/Fixture Artist/" + kNfc + " Album/03 Three.wav"),
          "a file the write didn't name");
    CHECK(!matches("/Volumes/music/music.hq/Other/01 One.wav"), "another album");
    CHECK(!matches("/Volumes/music/music.hq/Fixture Artist/" + kNfc + " Album"), "the folder itself is no file");

    TagRereadTarget all = tagRereadTarget(dir, {"01 One.wav"}, true, key, kPosix);
    auto matchesAll = [&](const std::string &path) {
        std::string k;
        return key(path, k) && tagRereadMatches(all, k);
    };
    CHECK(all.usable() && all.files.size() == 1, "every file: the known files kept for the canonical forms");
    CHECK(matchesAll("/Volumes/music-1/music.hq/Fixture Artist/" + kNfd + " Album/CD2/09 Nine.flac"),
          "every file of the release, any mount, either form");
    CHECK(!matchesAll("/Volumes/music/music.hq/Fixture Artist/" + kNfc + " Album 2/01 One.wav"),
          "a sibling folder sharing the prefix is not under it");
    CHECK(!matchesAll("/Volumes/music/music.hq/Fixture Artist/" + kNfc + " Album"), "nor the folder itself");

    // A share link (B11): the link's path leads into the share.
    ShareLinkRead link;
    link.linkPath = "/Users/x/Music/nas";
    link.rawTarget = "/Volumes/music";
    link.status = ShareLinkStatus::Link;
    auto linked = MountAliases::build(mounts(), {link}, kPosix);
    const TagKeyFunction linkKey = keyWith(linked);
    TagRereadTarget viaLink = tagRereadTarget(dir, {"01 One.wav"}, false, linkKey, kPosix);
    std::string k;
    CHECK(linkKey("/Users/x/Music/nas/music.hq/Fixture Artist/" + kNfc + " Album/01 One.wav", k) &&
              tagRereadMatches(viaLink, k),
          "an entry spelled through the share link");

    TagRereadTarget plain = tagRereadTarget("/Volumes/music//B/../A/", {"x.wav"}, false, key, kPosix);
    CHECK(plain.usable() && plain.dir == "/Volumes/music/A" &&
              plain.files == std::vector<std::string>({"/Volumes/music/A/x.wav"}),
          "lexically cleaned");
    TagRereadTarget nfd = tagRereadTarget("/Volumes/music/" + kNfd, {"x.wav"}, false, key, kPosix);
    CHECK(nfd.dir == "/Volumes/music/" + kNfc, "and in NFC");
    TagRereadTarget onMac = tagRereadTarget("/Users/x/Music/library/A", {"x.wav"}, false, key, kPosix);
    CHECK(onMac.usable() && onMac.dir == "/Users/x/Music/library/A", "a library on this Mac");

    TagRereadTarget none = tagRereadTarget("", {"x.wav"}, false, key, kPosix);
    CHECK(!none.usable() && none.why == "intake named no release folder", "no release folder");
    TagRereadTarget relative = tagRereadTarget("music/A", {"x.wav"}, true, key, kPosix);
    CHECK(!relative.usable() && !relative.why.empty(), "a relative folder");
    TagRereadTarget empty = tagRereadTarget(dir, {}, false, key, kPosix);
    CHECK(!empty.usable(), "no applied file: nothing to re-read");
    CHECK(!tagRereadMatches(t, ""), "an empty key never matches");
}

static void testLinkPaths() {
    g_context = "link paths";
    const std::string file = "/Volumes/music/music.hq/Fixture Artist/" + kNfc + " Album/01 One.wav";
    const std::string rest = "/music.hq/Fixture Artist/" + kNfc + " Album/01 One.wav";
    auto linksOf = [](const std::vector<std::pair<std::string, std::string>> &pairs) {
        std::vector<ShareLinkRead> reads;
        for (const auto &p : pairs) {
            ShareLinkRead r;
            r.linkPath = p.first;
            r.rawTarget = p.second;
            r.status = ShareLinkStatus::Link;
            reads.push_back(r);
        }
        return MountAliases::build(mounts(), reads, kPosix)->links();
    };
    const std::string viaLink = "file:///Users/x/Music/nas" + rest;
    std::vector<std::string> p = tagLinkPaths(file, mounts(), linksOf({{"/Users/x/Music/nas", "/Volumes/music"}}), kPosix);
    CHECK(p.size() == 2 && p[0] == viaLink, "the file through the link");
    CHECK(p.size() == 2 &&
              p[1] == "file:///Users/x/Music/nas/music.hq/Fixture Artist/" + kNfd + " Album/01 One.wav",
          "and in the other Unicode form");
    p = tagLinkPaths(file, mounts(), linksOf({{"/Users/x/Music/nas", "/Volumes/music-1"}}), kPosix);
    CHECK(!p.empty() && p[0] == viaLink, "a link to the share's other mount");
    p = tagLinkPaths(file, mounts(), linksOf({{"/Users/x/Music/hq", "/Volumes/music/music.hq"}}), kPosix);
    CHECK(!p.empty() && p[0] == "file:///Users/x/Music/hq/Fixture Artist/" + kNfc + " Album/01 One.wav",
          "a link into a folder of the share");
    p = tagLinkPaths("/Volumes/music/A/x.wav", mounts(),
                     linksOf({{"/Users/x/Music/nas", "/Volumes/music"}, {"/Users/x/Music/two", "/Volumes/music"}}), kPosix);
    CHECK(p == std::vector<std::string>({"file:///Users/x/Music/nas/A/x.wav", "file:///Users/x/Music/two/A/x.wav"}),
          "two links, each once; an ASCII path has one form");
    CHECK(tagLinkPaths(file, mounts(), linksOf({{"/Users/x/Music/other", "/Users/x/Mirror"}}), kPosix).empty(),
          "a link that leads elsewhere: none");
    CHECK(tagLinkPaths(file, mounts(), {}, kPosix).empty(), "no links: none");
}

TEST(suite) {
    testRelativePaths();
    testTarget();
    testLinkPaths();
}
