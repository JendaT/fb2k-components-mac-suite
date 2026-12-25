#include "common/LinkPaths.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::link_paths;

namespace {
const NameRules& rules = nameRules();
const std::vector<Mount> kMounts = {
    {"/", "/dev/disk1", "apfs", true, 1000},
    {"/Volumes/music", "//user@nas.local/music", "smbfs", false, 500},
    {"/Volumes/music-1", "//user:pw@100.1.2.3/M%75sic/", "smbfs", false, 500},     // the same share by another address
    {"/Volumes/other", "//user@elsewhere/music", "smbfs", false, 700},              // the same name, another size
    {"/Volumes/usb", "/dev/disk5", "exfat", true, 500},
};
struct Links : LinkReader {
    std::map<std::string, std::string> links;
    std::vector<std::string> asked;
    bool isLink(const std::string& path) override { asked.push_back(path); return links.count(path) > 0; }
    std::string read(const std::string& path) override { return links[path]; }
};
}

TEST(settings) {
    CHECK_EQ(ownEnabledKey("foo_plorg."), "foo_plorg.link_paths.enabled");
    CHECK_EQ(ownSyncKey("foo_plorg."), "foo_plorg.link_paths.sync");
    CHECK(effectiveEnabled(true, true, false) && !effectiveEnabled(false, true, false));
    CHECK_EQ(normalizeFolderSetting("  ~/Music/./NAS//x/../music/ \n", "/Users/me"), "/Users/me/Music/NAS/music");
    for (const char* bad : {"", " ", "/", "~you/x", "Music", "/.."}) CHECK_EQ(normalizeFolderSetting(bad, "/Users/me"), "");
    CHECK_EQ(resolveLinkTarget("/Users/me/link", "../../Volumes/music"), "/Volumes/music");
}

TEST(names) {
    CHECK(detail::sameComponent("Caf\xC3\xA9", "Cafe\xCC\x81", rules));
    CHECK(!detail::sameComponent("Caf\xC3\xA9", "caf\xC3\xA9", rules));
    CHECK(!detail::sameComponent("\xFF", "\xFE", rules));                           // not UTF-8: by their bytes
    CHECK(rules.sameShare("/M\xC3\x9CSIC", "/mu\xCC\x88sic"));
    CHECK(rules.sameShare("/A\xFF", "/a\xFF") && !rules.sameShare("/a\xFF", "/a\xFE"));
    CHECK_EQ(detail::sharePart("host:/export/music/"), "/export/music");
    CHECK_EQ(detail::sharePart("https://host/dav/%20x%zz"), "/dav/ x%zz");
    CHECK_EQ(detail::sharePart("//host"), "");
}

TEST(aliasesOfAShare) {
    CHECK(aliases("/Volumes/music/Sub", kMounts, rules) == std::vector<std::string>({"/Volumes/music/Sub", "/Volumes/music-1/Sub"}));
    CHECK(aliases("/Volumes/usb/x", kMounts, rules) == std::vector<std::string>({"/Volumes/usb/x"}));
    CHECK(aliases("Volumes", kMounts, rules).empty());
}

TEST(theLink) {
    Links disk;
    disk.links = {{"/Users/me/NAS", "/Volumes/music"}, {"/Users/me/twice", "NAS"}, {"/Users/me/gone", "/Volumes/away"}};
    const auto state = [&](const char* folder) { return linkTarget(folder, kMounts, disk).state; };
    CHECK(state("") == LinkState::NotSet && state("/Volumes/music/x") == LinkState::NotOnThisMac);
    CHECK(disk.asked.empty());                                                       // a share is never asked
    CHECK(state("/Users/me/none") == LinkState::NotALink && state("/Users/me/twice") == LinkState::NotALink);
    CHECK_EQ(linkTarget("/Users/me/gone", kMounts, disk).target, "/Volumes/away");
    disk.asked.clear();
    const Link link = currentLink("/Users/me/NAS/", kMounts, disk, rules);
    CHECK_EQ(link.folder, "/Users/me/NAS");
    CHECK_EQ(link.roots.size(), 2);
    CHECK_EQ(disk.asked.size(), 1);
    CHECK_EQ(texts::status({LinkState::PointsTo, "/Volumes/music"}), "Points to /Volumes/music.");
    CHECK_EQ(texts::status({}), "Not set.");
}

TEST(translation) {
    const std::vector<std::string> roots = {"/Volumes/Mus\xC3\xA9", "/Volumes/music-1"};
    const auto to = [&](const std::string& path) { return translatePOSIX(path, "/L", roots, rules); };
    CHECK_EQ(to("/Volumes/Muse\xCC\x81/A/e\xCC\x81.flac"), "/L/A/e\xCC\x81.flac");    // the rest byte for byte
    CHECK_EQ(to("/Volumes/music-1"), "/L");
    CHECK_EQ(to("/Volumes/music-10/a"), "/Volumes/music-10/a");
    const auto location = [&](const std::string& at) { return translateLocation(at, "", "/L", roots, rules); };
    CHECK_EQ(location("file:///Volumes/music-1/a%20b.flac"), "/L/a%20b.flac");
    CHECK_EQ(location("tidal://track/1"), "tidal://track/1");
}

TEST(volumeRoots) {
    VolumeRoots known;
    const Link link{"/L", {"/Volumes/music"}};
    std::string wanted;
    const std::string at = "mac-volume://ID/A/b.flac";
    CHECK_EQ(known.translate(at, link, rules, wanted), at);
    CHECK_EQ(wanted, "ID");
    const std::optional<VolumeRoots::Generation> first = known.begin("ID");
    CHECK(first && !known.begin("ID") && !known.begin("") && !known.begin("a/b"));
    known.translate(at, link, rules, wanted);
    CHECK_EQ(wanted, "");                                                            // being looked up
    known.finish("ID", *first, "/Volumes/music/");
    CHECK_EQ(known.translate(at, link, rules, wanted), "/L/A/b.flac");
    CHECK_EQ(known.translate(at, {}, rules, wanted), at);

    CHECK(known.reset() == std::vector<std::string>({"ID"}));
    const std::optional<VolumeRoots::Generation> second = known.begin("ID");
    CHECK(!known.isCurrent(*first) && known.isCurrent(*second));
    known.finish("ID", *first, "/late");                                             // an answer from before the reset
    known.finish("ID", *second, "mac-volume://ID/");
    CHECK_EQ(known.translate(at, link, rules, wanted), at);
    CHECK_EQ(wanted, "");                                                            // failed: not asked again
    known.reset();
    known.close();
    CHECK(!known.begin("ID"));
}
