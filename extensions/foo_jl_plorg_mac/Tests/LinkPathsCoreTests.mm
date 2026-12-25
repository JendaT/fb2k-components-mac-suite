//
//  LinkPathsCoreTests.mm
//  foo_plorg_mac
//
//  Unit tests for shared/jl_link_paths_core.h ("Store share tracks through the link"): keys, texts, the option, the
//  lexical folder helpers (with the cases ported from MirrorIndex), share aliases, translation and the link on disk.
//  Compiled standalone (Foundation only); gating phase of Scripts/build.sh. The disk tests use a temporary tree under
//  $TMPDIR, and every mount is made up, so no real volume or share is touched.
//

#import <Foundation/Foundation.h>
#include "../../../shared/jl_link_paths_core.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

using namespace jl_link_paths;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                   \
        }                                                                        \
    } while (0)

#define CHECK_STR(got, want, what)                                               \
    do {                                                                         \
        g_checks++;                                                              \
        std::string _g = (got), _w = (want);                                     \
        if (_g != _w) {                                                          \
            g_failures++;                                                        \
            printf("FAIL [%s] %s: got \"%s\", expected \"%s\"\n",                \
                   g_context.c_str(), what, _g.c_str(), _w.c_str());             \
        }                                                                        \
    } while (0)

#define CHECK_LIST(got, want, what)                                              \
    do {                                                                         \
        g_checks++;                                                              \
        std::vector<std::string> _g = (got), _w = (want);                        \
        if (_g != _w) {                                                          \
            g_failures++;                                                        \
            printf("FAIL [%s] %s: got %s, expected %s\n", g_context.c_str(),     \
                   what, joined(_g).c_str(), joined(_w).c_str());                \
        }                                                                        \
    } while (0)

static std::string joined(const std::vector<std::string> &list) {
    std::string out = "[";
    for (size_t i = 0; i < list.size(); i++) {
        if (i) out += ", ";
        out += "\"" + list[i] + "\"";
    }
    return out + "]";
}

static bool sameText(NSString *got, NSString *want) {
    return [got isEqualToString:want];
}

static const std::string kHome = "/Users/test";
static const std::string kShare = "/Users/test/Music/NAS/music";
static const std::string kLink = kShare;  // the link folder in the translation tests

// Composed and decomposed forms.
static const std::string kBjorkNFC = "Bj\xC3\xB6rk";   // o with diaeresis, one code point
static const std::string kBjorkNFD = "Bjo\xCC\x88rk";  // o + combining diaeresis
static const std::string kCafeNFC = "Caf\xC3\xA9";
static const std::string kCafeNFD = "Cafe\xCC\x81";

static Mount mount(const std::string &point, const std::string &source, const std::string &fsType,
                   uint64_t capacity = 0) {
    Mount m;
    m.point = point;
    m.source = source;
    m.fsType = fsType;
    m.capacity = capacity;
    return m;
}

static const uint64_t kCap = 4000000000000ULL;   // made-up share size
static const Mount kRoot = mount("/", "/dev/disk3s1s1", "apfs", 994662584320ULL);
static const Mount kData = mount("/System/Volumes/Data", "/dev/disk3s5", "apfs", 994662584320ULL);
static const Mount kHomeMount = mount("/Volumes/music", "//user@nas._smb._tcp.local/music", "smbfs", kCap);
static const Mount kAwayMount = mount("/Volumes/music-1", "//user@192.0.2.10/music", "smbfs", kCap);

// --- temp tree helpers (POSIX, so names keep their exact bytes) --------------------------------------------------------

static bool makeDir(const std::string &path) {
    return mkdir(path.c_str(), 0755) == 0;
}

static bool makeLink(const std::string &text, const std::string &at) {
    return symlink(text.c_str(), at.c_str()) == 0;
}

static void removeTree(const std::string &path) {
    NSString *p = [NSString stringWithUTF8String:path.c_str()];
    if (p) [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
}

static std::string makeTempDir() {
    const char *tmp = getenv("TMPDIR");
    std::string base = (tmp && tmp[0]) ? tmp : "/tmp";
    while (base.size() > 1 && base.back() == '/') base.pop_back();
    std::string tmpl = base + "/jl_link_paths_tests.XXXXXX";
    std::vector<char> buf(tmpl.begin(), tmpl.end());
    buf.push_back('\0');
    if (!mkdtemp(buf.data())) return "";
    return std::string(buf.data());
}

int main(void) {
    @autoreleasepool {

    // --- Version, keys, texts ---
    {
        g_context = "keys";
        CHECK(kLinkPathsVersion == 1, "version 1");
        CHECK_STR(kSharedEnabledKey, "jl.link_paths.enabled", "shared option key");
        CHECK_STR(kSharedFolderKey, "jl.link_paths.folder", "shared folder key");
        CHECK_STR(ownEnabledKey("foo_plorg."), "foo_plorg.link_paths.enabled", "own option key");
        CHECK_STR(ownSyncKey("foo_plorg."), "foo_plorg.link_paths.sync", "own sync key");
        CHECK(!kDefaultEnabled, "option off by default");
        CHECK(kDefaultSync, "sync on by default");
        CHECK(sameText(kChangedNotification, @"JLLinkPathsChangedNotification"), "notification name");

        g_context = "texts";
        CHECK(sameText(kCardTitle, @"Adding files"), "card title");
        CHECK(sameText(kOptionTitle, @"Store share tracks through the link"), "option");
        CHECK(sameText(kOptionHint,
                       @"Tracks you add from a network share's own folder (/Volumes/...) are saved through the link "
                       @"folder instead, so their paths stay the same however the share is mounted. Off: foobar2000 "
                       @"saves them under the share's volume ID, which changes when the share is mounted another way."),
              "option hint");
        CHECK(sameText(kFolderHeading, @"Link folder"), "folder heading");
        CHECK(sameText(kFolderPlaceholder, @"e.g. ~/Music/NAS/music"), "folder placeholder");
        CHECK(sameText(kSyncTitle, @"Sync with other JL components"), "sync");
        CHECK(sameText(kSyncHint, @"Turning the option on or off here does the same in the other JL components that "
                                  @"have this ticked."),
              "sync hint");
    }

    // --- The option ---
    {
        g_context = "effective";
        CHECK(effectiveEnabled(true, true, false), "sync on: shared on wins over own off");
        CHECK(!effectiveEnabled(true, false, true), "sync on: shared off wins over own on");
        CHECK(effectiveEnabled(true, true, true), "sync on: both on");
        CHECK(!effectiveEnabled(true, false, false), "sync on: both off");
        CHECK(effectiveEnabled(false, false, true), "sync off: own on wins over shared off");
        CHECK(!effectiveEnabled(false, true, false), "sync off: own off wins over shared on");
        CHECK(effectiveEnabled(false, true, true), "sync off: both on");
        CHECK(!effectiveEnabled(false, false, false), "sync off: both off");
    }

    // --- Folder settings (MirrorIndex cases) ---
    {
        g_context = "folder setting";
        CHECK_STR(normalizeFolderSetting("~/Music/NAS/music", kHome), kShare, "tilde expanded");
        CHECK_STR(normalizeFolderSetting("~", kHome), kHome, "bare tilde is home");
        CHECK_STR(normalizeFolderSetting("~other/x", kHome), "", "~user refused");
        CHECK_STR(normalizeFolderSetting("/Volumes/music/", kHome), "/Volumes/music", "trailing slash stripped");
        CHECK_STR(normalizeFolderSetting("/a//b/./c/../d", kHome), "/a/b/d", "lexical . and ..");
        CHECK_STR(normalizeFolderSetting("  /x/y \n", kHome), "/x/y", "surrounding whitespace trimmed");
        CHECK_STR(normalizeFolderSetting("relative/path", kHome), "", "relative refused");
        CHECK_STR(normalizeFolderSetting("/", kHome), "", "root refused");
        CHECK_STR(normalizeFolderSetting("", kHome), "", "empty is not set");
        // More.
        CHECK_STR(normalizeFolderSetting("~/", kHome), kHome, "tilde slash is home");
        CHECK_STR(normalizeFolderSetting("~/Music", ""), "", "no home: tilde refused");
        CHECK_STR(normalizeFolderSetting("~/Music/../Music/NAS/music/", kHome), kShare, "tilde, .. and trailing slash");
        CHECK_STR(normalizeFolderSetting("/Volumes/" + kBjorkNFD, kHome), "/Volumes/" + kBjorkNFD, "NFD bytes kept");
    }

    // --- Lexical absolute ---
    {
        g_context = "lexical";
        CHECK_STR(lexicalAbsolute("/a/./b/../c"), "/a/c", ". and ..");
        CHECK_STR(lexicalAbsolute("//a///b//"), "/a/b", "extra slashes");
        CHECK_STR(lexicalAbsolute("/../a"), "/a", ".. above the root stays at the root");
        CHECK_STR(lexicalAbsolute("/a/.."), "", "resolves to the root");
        CHECK_STR(lexicalAbsolute("/"), "", "root refused");
        CHECK_STR(lexicalAbsolute("a/b"), "", "relative refused");
        CHECK_STR(lexicalAbsolute(""), "", "empty refused");
    }

    // --- Link target text (MirrorIndex cases) ---
    {
        g_context = "link target text";
        CHECK_STR(resolveLinkTarget(kShare, "/Volumes/music"), "/Volumes/music", "absolute target");
        CHECK_STR(resolveLinkTarget(kShare, "/Volumes/music/"), "/Volumes/music", "trailing slash");
        CHECK_STR(resolveLinkTarget(kShare, "../../../../Volumes/music"), "/Volumes/music", "relative target");
        CHECK_STR(resolveLinkTarget(kShare, ""), "", "empty target");
        // More.
        CHECK_STR(resolveLinkTarget("/a/b/link", "./x/../y"), "/a/b/y", "relative target with . and ..");
        CHECK_STR(resolveLinkTarget("/a/b/link", "sibling"), "/a/b/sibling", "bare relative target");
        CHECK_STR(resolveLinkTarget("link", "x"), "", "link path without a folder");
        CHECK_STR(resolveLinkTarget("/a/link", "/"), "", "target is the root");
    }

    // --- Containment and fs types (MirrorIndex cases) ---
    {
        g_context = "containment";
        CHECK(pathIsAtOrBelow("/Volumes/music/x", "/Volumes/music"), "below");
        CHECK(pathIsAtOrBelow("/Volumes/music", "/Volumes/music/"), "at");
        CHECK(!pathIsAtOrBelow("/Volumes/music-1/x", "/Volumes/music"), "sibling with common prefix");
        CHECK(pathIsAtOrBelow("/a", "/"), "root contains everything");
        CHECK(!pathIsAtOrBelow("/Volumes", "/Volumes/music"), "above");
        CHECK(!pathIsAtOrBelow("", "/"), "empty path");

        g_context = "fs types";
        CHECK(isNetworkFsType("smbfs") && isNetworkFsType("nfs") && isNetworkFsType("afpfs") &&
              isNetworkFsType("webdav"), "network types");
        CHECK(!isNetworkFsType("apfs") && !isNetworkFsType("exfat"), "local types");
        CHECK(isNetworkMount(kHomeMount) && !isNetworkMount(kRoot), "by type");
        Mount unflagged = mount("/net/x", "map -hosts", "autofs");
        unflagged.local = false;
        CHECK(isNetworkMount(unflagged), "not MNT_LOCAL counts as network");
        std::vector<Mount> mounts = {kRoot, kHomeMount};
        CHECK(isOnNetworkMount("/Volumes/music/a", mounts), "below a network mount");
        CHECK(!isOnNetworkMount("/Volumes/music-1/a", mounts), "sibling of a network mount");
        CHECK(!isOnNetworkMount("/Users/test", mounts), "local");
    }

    // --- Share part of a mount source ---
    {
        g_context = "share part";
        CHECK_STR(detail::sharePart("//user@nas.local/music"), "/music", "smb with user");
        CHECK_STR(detail::sharePart("//user:secret@nas.local/music/sub/"), "/music/sub", "user and password, path");
        CHECK_STR(detail::sharePart("//nas.local/music"), "/music", "no user");
        CHECK_STR(detail::sharePart("//guest@192.0.2.10/My%20Music"), "/My Music", "percent-decoded");
        CHECK_STR(detail::sharePart("//guest@192.0.2.10/a%2"), "/a%2", "short escape kept");
        CHECK_STR(detail::sharePart("//guest@192.0.2.10/a%zz"), "/a%zz", "bad escape kept");
        CHECK_STR(detail::sharePart("//user@nas._afpovertcp._tcp.local/music"), "/music", "afp");
        CHECK_STR(detail::sharePart("nas.local:/export/music"), "/export/music", "nfs");
        CHECK_STR(detail::sharePart("https://nas.local/dav/music/"), "/dav/music", "webdav");
        CHECK_STR(detail::sharePart("//nas.local"), "", "host only");
        CHECK_STR(detail::sharePart("//nas.local/"), "", "share is only a slash");
        CHECK_STR(detail::sharePart("nas.local:/"), "", "nfs root export");
        CHECK_STR(detail::sharePart("/dev/disk3s1"), "", "local device");
        CHECK_STR(detail::sharePart(""), "", "empty");
    }

    // --- Aliases ---
    {
        g_context = "aliases";
        const std::vector<Mount> both = {kRoot, kData, kHomeMount, kAwayMount};
        CHECK_LIST(aliases("/Volumes/music/music.hq", both), (std::vector<std::string>{"/Volumes/music/music.hq",
                                                                                       "/Volumes/music-1/music.hq"}),
                   "home and away mounts, different hosts: same subfolder");
        CHECK_LIST(aliases("/Volumes/music", both),
                   (std::vector<std::string>{"/Volumes/music", "/Volumes/music-1"}), "target at the mount point");
        CHECK_LIST(aliases("/Volumes/music-1/", both),
                   (std::vector<std::string>{"/Volumes/music-1", "/Volumes/music"}), "from the away mount");

        const std::vector<Mount> otherShare = {kRoot, kHomeMount,
                                               mount("/Volumes/video", "//user@nas._smb._tcp.local/video", "smbfs",
                                                     kCap)};
        CHECK_LIST(aliases("/Volumes/music", otherShare), (std::vector<std::string>{"/Volumes/music"}),
                   "another share on the same host is not an alias, even with the same capacity");

        const std::vector<Mount> otherServer = {kRoot, kHomeMount,
                                                mount("/Volumes/music-1", "//guest@192.0.2.20/music", "smbfs",
                                                      kCap + 4096)};
        CHECK_LIST(aliases("/Volumes/music", otherServer), (std::vector<std::string>{"/Volumes/music"}),
                   "same share name, other capacity: another server's share, not an alias");
        CHECK_LIST(aliases("/Volumes/music-1", otherServer), (std::vector<std::string>{"/Volumes/music-1"}),
                   "same share name, other capacity: not an alias either way round");

        const std::vector<Mount> unknownSize = {kRoot, mount("/Volumes/music", kHomeMount.source, "smbfs", 0),
                                                mount("/Volumes/music-1", kAwayMount.source, "smbfs", 0)};
        CHECK_LIST(aliases("/Volumes/music", unknownSize), (std::vector<std::string>{"/Volumes/music"}),
                   "both capacities unknown (0): not an alias");
        const std::vector<Mount> oneUnknown = {kRoot, kHomeMount, mount("/Volumes/music-1", kAwayMount.source,
                                                                        "smbfs", 0)};
        CHECK_LIST(aliases("/Volumes/music", oneUnknown), (std::vector<std::string>{"/Volumes/music"}),
                   "one capacity unknown (0): not an alias");

        const std::vector<Mount> local = {kRoot, kHomeMount, mount("/Volumes/music-2", "/dev/disk5s1", "apfs"),
                                          mount("/Volumes/music-3", "//user@nas._smb._tcp.local/music", "apfs"),
                                          mount("/Volumes/music-4", "//user@192.0.2.10/music", "exfat")};
        CHECK_LIST(aliases("/Volumes/music", local), (std::vector<std::string>{"/Volumes/music"}),
                   "local volumes are never aliases, whatever their source");

        const std::vector<Mount> encoded = {
            kRoot, mount("/Volumes/My Music", "//user@nas.local/My%20Music", "smbfs", kCap),
            mount("/Volumes/My Music-1", "//guest@192.0.2.10/my%20music", "smbfs", kCap),
            mount("/Volumes/My Music-2", "//guest@192.0.2.11/MY MUSIC", "smbfs", kCap),
            mount("/Volumes/My Music-3", "//guest@192.0.2.12/%4dy%20Music", "smbfs", kCap)};
        CHECK_LIST(aliases("/Volumes/My Music/a", encoded),
                   (std::vector<std::string>{"/Volumes/My Music/a", "/Volumes/My Music-1/a", "/Volumes/My Music-2/a",
                                             "/Volumes/My Music-3/a"}),
                   "percent-encoded share names, compared ignoring case");

        const std::vector<Mount> unicode = {kRoot, mount("/Volumes/b", "//user@nas.local/" + kBjorkNFC, "smbfs", kCap),
                                            mount("/Volumes/b-1", "//user@192.0.2.10/" + kBjorkNFD, "smbfs", kCap)};
        CHECK_LIST(aliases("/Volumes/b", unicode), (std::vector<std::string>{"/Volumes/b", "/Volumes/b-1"}),
                   "NFC and NFD share names are one share");

        const std::vector<Mount> sameSource = {kRoot, kHomeMount,
                                               mount("/Volumes/music-1", kHomeMount.source, "smbfs", 0)};
        CHECK_LIST(aliases("/Volumes/music/x", sameSource),
                   (std::vector<std::string>{"/Volumes/music/x", "/Volumes/music-1/x"}),
                   "the same source mounted twice: an alias whatever the capacity");

        const std::vector<Mount> nfs = {kRoot, mount("/Volumes/nfs", "nas.local:/export/music", "nfs", kCap),
                                        mount("/Volumes/nfs-1", "192.0.2.10:/export/music", "nfs", kCap),
                                        mount("/Volumes/nfs-2", "192.0.2.10:/export/video", "nfs", kCap)};
        CHECK_LIST(aliases("/Volumes/nfs", nfs), (std::vector<std::string>{"/Volumes/nfs", "/Volumes/nfs-1"}),
                   "nfs: same export path");

        const std::vector<Mount> duplicatePoint = {kRoot, kHomeMount, kAwayMount,
                                                   mount("/Volumes/music-1/", kAwayMount.source, "smbfs", kCap)};
        CHECK_LIST(aliases("/Volumes/music", duplicatePoint),
                   (std::vector<std::string>{"/Volumes/music", "/Volumes/music-1"}), "each alias once");

        CHECK_LIST(aliases("/Users/test/LocalMusic", both), (std::vector<std::string>{"/Users/test/LocalMusic"}),
                   "a local target has no aliases");
        CHECK_LIST(aliases("/Volumes/music/x", {}), (std::vector<std::string>{"/Volumes/music/x"}), "no mount table");
        CHECK_LIST(aliases("/Volumes/music/./x/../y/", both),
                   (std::vector<std::string>{"/Volumes/music/y", "/Volumes/music-1/y"}), "target made lexical");
        CHECK(aliases("relative", both).empty(), "relative target");
        CHECK(aliases("", both).empty(), "empty target");
    }

    // --- Translate POSIX paths ---
    {
        g_context = "translate POSIX";
        const std::vector<std::string> roots = {"/Volumes/music", "/Volumes/music-1"};
        CHECK_STR(translatePOSIX("/Volumes/music/music.hq/A/01.flac", kLink, roots), kLink + "/music.hq/A/01.flac",
                  "target");
        CHECK_STR(translatePOSIX("/Volumes/music-1/music.hq/A/01.flac", kLink, roots), kLink + "/music.hq/A/01.flac",
                  "alias");
        CHECK_STR(translatePOSIX("/Volumes/music", kLink, roots), kLink, "the target itself");
        CHECK_STR(translatePOSIX("/Volumes/music/", kLink, roots), kLink + "/", "the target itself, trailing slash");
        CHECK_STR(translatePOSIX("/Volumes/music/music.hq/A/", kLink, roots), kLink + "/music.hq/A/",
                  "folder: trailing slash kept");
        CHECK_STR(translatePOSIX("/Volumes//music//music.hq///a.flac", kLink, roots), kLink + "/music.hq/a.flac",
                  "no double slash from the path");
        CHECK_STR(translatePOSIX("/Volumes/music/a.flac", kLink + "/", roots), kLink + "/a.flac",
                  "no double slash from a link with a trailing slash");
        CHECK_STR(translatePOSIX("/Volumes/music/a.flac", kLink, {"/Volumes/music/"}), kLink + "/a.flac",
                  "root with a trailing slash");
        CHECK_STR(translatePOSIX("/Volumes/music/AC%20DC #1/a b&c.flac", kLink, roots),
                  kLink + "/AC%20DC #1/a b&c.flac", "space, %, # kept, nothing decoded");

        CHECK_STR(translatePOSIX("/Volumes/music-2/a.flac", kLink, roots), "/Volumes/music-2/a.flac",
                  "another volume unchanged");
        CHECK_STR(translatePOSIX("/Volumes/musicx/a.flac", kLink, roots), "/Volumes/musicx/a.flac",
                  "common prefix, not a component");
        CHECK_STR(translatePOSIX("/Volumes/Music/a.flac", kLink, roots), "/Volumes/Music/a.flac", "case-sensitive");
        CHECK_STR(translatePOSIX("/Volumes", kLink, roots), "/Volumes", "above the target");
        CHECK_STR(translatePOSIX("music/a.flac", kLink, roots), "music/a.flac", "relative unchanged");
        CHECK_STR(translatePOSIX("", kLink, roots), "", "empty unchanged");
        CHECK_STR(translatePOSIX("/Volumes/music/../other/a.flac", kLink, roots), "/Volumes/music/../other/a.flac",
                  ".. unchanged");
        CHECK_STR(translatePOSIX("/Volumes/music/./a.flac", kLink, roots), "/Volumes/music/./a.flac", ". unchanged");
        CHECK_STR(translatePOSIX("file:///Volumes/music/a.flac", kLink, roots), "file:///Volumes/music/a.flac",
                  "file:// is not a POSIX path");
        CHECK_STR(translatePOSIX(kLink + "/a.flac", kLink, roots), kLink + "/a.flac", "already through the link");
        CHECK_STR(translatePOSIX("/Volumes/music/a.flac", "", roots), "/Volumes/music/a.flac", "no link");
        CHECK_STR(translatePOSIX("/Volumes/music/a.flac", "relative", roots), "/Volumes/music/a.flac",
                  "relative link");
        CHECK_STR(translatePOSIX("/Volumes/music/a.flac", kLink, {}), "/Volumes/music/a.flac", "no roots");
        CHECK_STR(translatePOSIX("/Volumes/music/a.flac", kLink, {"/", ""}), "/Volumes/music/a.flac",
                  "root and empty roots match nothing");

        // The link below its own target: a path already through the link is left alone, the rest maps.
        const std::vector<std::string> above = {"/Users/test/Music/NAS"};
        CHECK_STR(translatePOSIX(kLink + "/a.flac", kLink, above), kLink + "/a.flac",
                  "link inside the target: link form kept");
        CHECK_STR(translatePOSIX("/Users/test/Music/NAS/other/a.flac", kLink, above), kLink + "/other/a.flac",
                  "link inside the target: the rest maps");

        g_context = "translate NFC/NFD";
        CHECK_STR(translatePOSIX("/Volumes/" + kBjorkNFD + "/" + kCafeNFD + "/01.flac", kLink,
                                 {"/Volumes/" + kBjorkNFC}),
                  kLink + "/" + kCafeNFD + "/01.flac", "NFC root, NFD path: NFD remainder kept byte for byte");
        CHECK_STR(translatePOSIX("/Volumes/" + kBjorkNFC + "/" + kCafeNFC + ".flac", kLink, {"/Volumes/" + kBjorkNFD}),
                  kLink + "/" + kCafeNFC + ".flac", "NFD root, NFC path: NFC remainder kept");
        CHECK_STR(translatePOSIX("/Volumes/" + kBjorkNFD + "/" + kCafeNFD, kLink, {"/Volumes/" + kBjorkNFD}),
                  kLink + "/" + kCafeNFD, "NFD root, NFD path");
        CHECK_STR(translatePOSIX("/Volumes/BJ\xC3\x96RK/a.flac", kLink, {"/Volumes/" + kBjorkNFC}),
                  "/Volumes/BJ\xC3\x96RK/a.flac", "case still matters after NFC");
        const std::string nfdLink = "/Users/test/" + kBjorkNFD;
        CHECK_STR(translatePOSIX("/Users/test/" + kBjorkNFC + "/a.flac", nfdLink, {"/Volumes/music"}),
                  "/Users/test/" + kBjorkNFC + "/a.flac", "already through an NFD link, given NFC");
        CHECK_STR(translatePOSIX("/Volumes/music/a.flac", nfdLink, {"/Volumes/music"}), nfdLink + "/a.flac",
                  "NFD link written as given");
    }

    // --- mac-volume:// ---
    {
        g_context = "mac-volume";
        std::string id, rest;
        CHECK(splitMacVolume("mac-volume://ABCD-1234/music.hq/a.flac", id, rest) && id == "ABCD-1234" &&
                  rest == "music.hq/a.flac", "id and rest");
        CHECK(splitMacVolume("mac-volume://ABCD/", id, rest) && id == "ABCD" && rest.empty(), "volume root");
        CHECK(!splitMacVolume("mac-volume://ABCD", id, rest), "no slash after the id");
        CHECK(!splitMacVolume("mac-volume:///x", id, rest), "empty id");
        CHECK(!splitMacVolume("file:///Volumes/music/a.flac", id, rest), "another scheme");
        CHECK(!splitMacVolume("", id, rest), "empty");

        const std::vector<std::string> roots = {"/Volumes/music", "/Volumes/music-1"};
        const std::string location = "mac-volume://ABCD/music.hq/a.flac";
        CHECK_STR(translateNativeRoot(location, "/Volumes/music/", kLink, roots), kLink + "/music.hq/a.flac",
                  "native root with a trailing slash");
        CHECK_STR(translateNativeRoot(location, "/Volumes/music", kLink, roots), kLink + "/music.hq/a.flac",
                  "native root without one");
        CHECK_STR(translateNativeRoot(location, "/Volumes/music-1/", kLink, roots), kLink + "/music.hq/a.flac",
                  "volume mounted at the alias");
        CHECK_STR(translateNativeRoot(location, "/Volumes/other/", kLink, roots), location, "another volume unchanged");
        CHECK_STR(translateNativeRoot(location, "", kLink, roots), location, "unresolved: empty");
        CHECK_STR(translateNativeRoot(location, "mac-volume://ABCD/", kLink, roots), location,
                  "unresolved: input echoed");
        CHECK_STR(translateNativeRoot(location, "relative/", kLink, roots), location, "unresolved: relative");
        CHECK_STR(translateNativeRoot("mac-volume://ABCD/" + kCafeNFD + "/01.flac", "/Volumes/music/", kLink, roots),
                  kLink + "/" + kCafeNFD + "/01.flac", "NFD rest kept byte for byte");
        CHECK_STR(translateNativeRoot("mac-volume://ABCD//music.hq//a.flac", "/Volumes/music/", kLink, roots),
                  kLink + "/music.hq/a.flac", "no double slash");
        CHECK_STR(translateNativeRoot("mac-volume://ABCD/", "/Volumes/music/", kLink, roots), kLink + "/",
                  "the volume root");
        CHECK_STR(translateNativeRoot("mac-volume://ABCD", "/Volumes/music/", kLink, roots), "mac-volume://ABCD",
                  "malformed unchanged");
        CHECK_STR(translateNativeRoot("/Volumes/music/a.flac", "/Volumes/music/", kLink, roots),
                  "/Volumes/music/a.flac", "not mac-volume unchanged");
        CHECK_STR(translateNativeRoot("mac-volume://ABCD/a.flac", "/Volumes/music/", kLink, {"/Volumes/music/sub"}),
                  "mac-volume://ABCD/a.flac", "outside the target's subfolder unchanged");
        CHECK_STR(translateNativeRoot("mac-volume://ABCD/sub/a.flac", "/Volumes/music/", kLink, {"/Volumes/music/sub"}),
                  kLink + "/a.flac", "target is a subfolder of the volume");
    }

    // --- Any location ---
    {
        g_context = "translate location";
        const std::vector<std::string> roots = {"/Volumes/music", "/Volumes/music-1"};
        CHECK_STR(translateLocation("file:///Volumes/music/a.flac", "", kLink, roots), kLink + "/a.flac",
                  "file:// in the share: POSIX out");
        CHECK_STR(translateLocation("file:///Volumes/music-1/" + kCafeNFD + ".flac", "", kLink, roots),
                  kLink + "/" + kCafeNFD + ".flac", "file:// at the alias, NFD kept");
        CHECK_STR(translateLocation("file:///Volumes/other/a.flac", "", kLink, roots), "file:///Volumes/other/a.flac",
                  "file:// elsewhere unchanged");
        CHECK_STR(translateLocation("file://" + kLink + "/a.flac", "", kLink, roots), "file://" + kLink + "/a.flac",
                  "file:// through the link unchanged");
        CHECK_STR(translateLocation("/Volumes/music/a.flac", "", kLink, roots), kLink + "/a.flac", "POSIX");
        CHECK_STR(translateLocation("mac-volume://ABCD/a.flac", "/Volumes/music/", kLink, roots), kLink + "/a.flac",
                  "mac-volume with its root");
        CHECK_STR(translateLocation("mac-volume://ABCD/a.flac", "", kLink, roots), "mac-volume://ABCD/a.flac",
                  "mac-volume without its root");
        CHECK_STR(translateLocation("http://nas.local/music/a.flac", "", kLink, roots), "http://nas.local/music/a.flac",
                  "http unchanged");
        CHECK_STR(translateLocation("tidal://track/1", "", kLink, roots), "tidal://track/1", "tidal unchanged");
        CHECK_STR(translateLocation("", "", kLink, roots), "", "empty unchanged");
    }

    // --- Status text ---
    {
        g_context = "status";
        LinkTarget link;
        CHECK(sameText(statusText(link), @"Not set."), "not set");
        link.state = LinkState::NotALink;
        CHECK(sameText(statusText(link), @"Not a link."), "not a link");
        link.state = LinkState::NotOnThisMac;
        CHECK(sameText(statusText(link), @"The link folder must be on this Mac."), "on a network mount");
        link.state = LinkState::PointsTo;
        link.target = "/Volumes/music";
        CHECK(sameText(statusText(link), @"Points to /Volumes/music."), "points to");
        link.target = "/Volumes/" + kBjorkNFC;
        CHECK(sameText(statusText(link), @"Points to /Volumes/Björk."), "points to, non-ASCII");
    }

    // --- The mount table ---
    {
        g_context = "mount table";
        std::vector<Mount> mounts = currentMounts();
        bool hasRoot = false;
        bool rootSized = false;
        for (const Mount &m : mounts) {
            hasRoot = hasRoot || m.point == "/";
            rootSized = rootSized || (m.point == "/" && m.capacity > 0);
        }
        CHECK(!mounts.empty() && hasRoot, "the current table has the root");
        CHECK(rootSized, "the root's capacity is read from the table");
    }

    // --- The link on disk ---
    std::string tmp = makeTempDir();
    CHECK(!tmp.empty(), "temp dir created");
    if (!tmp.empty()) {
        g_context = "link on disk";
        const std::vector<Mount> allLocal = {mount("/", "/dev/disk1s1", "apfs")};
        const std::string share = tmp + "/share";
        const std::string links = tmp + "/links";
        bool ready = makeDir(share) && makeDir(share + "/sub") && makeDir(links) && makeDir(links + "/dir") &&
                     makeLink(share, links + "/abs") && makeLink("../share/./sub/..", links + "/rel") &&
                     makeLink(links + "/abs", links + "/chain") && makeLink(tmp + "/nowhere", links + "/dangling") &&
                     makeLink(links + "/self", links + "/self");
        CHECK(ready, "tree set up");

        CHECK(linkTarget("", allLocal).state == LinkState::NotSet, "empty folder: not set");
        CHECK(linkTarget("relative/link", allLocal).state == LinkState::NotSet, "relative folder: not set");

        LinkTarget abs = linkTarget(links + "/abs", allLocal);
        CHECK(abs.state == LinkState::PointsTo, "absolute link points");
        CHECK_STR(abs.target, share, "absolute link target");
        LinkTarget absSlash = linkTarget(links + "/abs/", allLocal);
        CHECK(absSlash.state == LinkState::PointsTo && absSlash.target == share,
              "trailing slash on the folder: the link itself is read");

        LinkTarget rel = linkTarget(links + "/rel", allLocal);
        CHECK(rel.state == LinkState::PointsTo, "relative link points");
        CHECK_STR(rel.target, share, "relative link target resolved lexically");

        CHECK(linkTarget(links + "/dir", allLocal).state == LinkState::NotALink, "a real folder is not a link");
        CHECK(linkTarget(links + "/missing", allLocal).state == LinkState::NotALink, "a missing folder is not a link");
        CHECK(linkTarget(links + "/chain", allLocal).state == LinkState::NotALink, "a link to a link is not a link");
        CHECK(linkTarget(links + "/self", allLocal).state == LinkState::NotALink, "a link to itself is not a link");
        LinkTarget dangling = linkTarget(links + "/dangling", allLocal);
        CHECK(dangling.state == LinkState::PointsTo && dangling.target == tmp + "/nowhere",
              "a missing target (share not mounted) still points");

        // The folder on a network mount: refused from the mount table alone.
        std::vector<Mount> folderOnShare = allLocal;
        folderOnShare.push_back(mount(links, "//guest@nas.local/links", "smbfs"));
        CHECK(linkTarget(links + "/abs", folderOnShare).state == LinkState::NotOnThisMac, "folder on an smb mount");
        std::vector<Mount> folderUnflagged = allLocal;
        Mount unflagged = mount(links, "map -hosts", "autofs");
        unflagged.local = false;
        folderUnflagged.push_back(unflagged);
        CHECK(linkTarget(links + "/abs", folderUnflagged).state == LinkState::NotOnThisMac,
              "folder on a mount not flagged local");

        // A target on a network mount is not looked at: a link there still counts as the target.
        const std::string net = tmp + "/net";
        const std::string local = tmp + "/local";
        bool netReady = makeDir(net) && makeDir(local) && makeLink(share, net + "/inner") &&
                        makeLink(net + "/inner", local + "/toNet");
        CHECK(netReady, "network tree set up");
        std::vector<Mount> targetOnShare = allLocal;
        targetOnShare.push_back(mount(net, "//guest@nas.local/net", "smbfs"));
        LinkTarget toNet = linkTarget(local + "/toNet", targetOnShare);
        CHECK(toNet.state == LinkState::PointsTo && toNet.target == net + "/inner",
              "target on a network mount: no lstat of it");
        CHECK(linkTarget(local + "/toNet", allLocal).state == LinkState::NotALink,
              "the same target on a local mount: a link to a link");

        // MirrorIndex case: a relative readlink() text resolves next to the link.
        const std::string ssd = tmp + "/ssd";
        if (makeDir(ssd) && makeLink("ssd", tmp + "/link")) {
            char buf[1024];
            ssize_t n = readlink((tmp + "/link").c_str(), buf, sizeof(buf) - 1);
            CHECK(n > 0 && resolveLinkTarget(tmp + "/link", std::string(buf, (size_t)(n > 0 ? n : 0))) == ssd,
                  "relative readlink target resolves next to the link");
        } else {
            CHECK(false, "symlink created");
        }

        g_context = "current link";
        Link plain = currentLink(links + "/abs", allLocal);
        CHECK(plain.usable() && plain.folder == links + "/abs", "folder kept");
        CHECK_LIST(plain.roots, (std::vector<std::string>{share}), "local target: itself only");
        CHECK(!currentLink(links + "/dir", allLocal).usable(), "not a link: not usable");
        CHECK(!currentLink("", allLocal).usable(), "not set: not usable");
        CHECK(!currentLink(links + "/abs", folderOnShare).usable(), "folder on a share: not usable");
        CHECK(!Link().usable(), "empty link not usable");

        // The share mounted twice (made-up mounts over temp folders): both roots, and paths from either translate.
        const std::string vol = tmp + "/vol";
        bool volReady = makeDir(vol) && makeDir(vol + "/music") && makeDir(vol + "/music-1") &&
                        makeLink(vol + "/music", links + "/share");
        CHECK(volReady, "volumes set up");
        std::vector<Mount> twice = allLocal;
        twice.push_back(mount(vol + "/music", "//user@nas._smb._tcp.local/music", "smbfs", kCap));
        twice.push_back(mount(vol + "/music-1", "//user@192.0.2.10/music", "smbfs", kCap));
        Link shared = currentLink(links + "/share/", twice);
        CHECK(shared.usable() && shared.folder == links + "/share", "folder normalized");
        CHECK_LIST(shared.roots, (std::vector<std::string>{vol + "/music", vol + "/music-1"}), "target and alias");
        CHECK_STR(translatePOSIX(vol + "/music-1/" + kCafeNFD + "/01.flac", shared.folder, shared.roots),
                  links + "/share/" + kCafeNFD + "/01.flac", "a path at the alias goes through the link");
    }
    if (!tmp.empty()) removeTree(tmp);

    printf("LinkPathsCore tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;

    } // @autoreleasepool
}
