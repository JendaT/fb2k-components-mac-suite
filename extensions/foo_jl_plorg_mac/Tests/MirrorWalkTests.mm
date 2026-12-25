//
//  MirrorWalkTests.mm
//  foo_plorg_mac
//
//  Unit tests for MirrorWalk (the files on the mirror SSD). Compiled standalone
//  (Foundation only); gating phase of Scripts/build.sh. They use a temporary
//  tree under $TMPDIR, never a real volume.
//

#import <Foundation/Foundation.h>
#include "../src/Core/PlorgCore.h"
#include "../src/Core/MirrorWalk.h"
#include "plorg/MirrorIndex.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

using namespace plorg_mirror;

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

static uint64_t relKey(const std::string &rel) {
    return keyForRelativePath(rel.data(), rel.size());
}

static bool containsKey(const WalkResult &r, uint64_t key) {
    return std::binary_search(r.keys.begin(), r.keys.end(), key);
}

// --- temp tree helpers (POSIX, so names keep their exact bytes) -------------

static bool makeDir(const std::string &path) {
    return mkdir(path.c_str(), 0755) == 0;
}

static bool makeFile(const std::string &path) {
    int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return false;
    close(fd);
    return true;
}

static void removeTree(const std::string &path) {
    NSString *p = [NSString stringWithUTF8String:path.c_str()];
    if (p) [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
}

static std::string makeTempDir() {
    const char *tmp = getenv("TMPDIR");
    std::string base = (tmp && tmp[0]) ? tmp : "/tmp";
    while (base.size() > 1 && base.back() == '/') base.pop_back();
    std::string tmpl = base + "/plorg_mirror_tests.XXXXXX";
    std::vector<char> buf(tmpl.begin(), tmpl.end());
    buf.push_back('\0');
    if (!mkdtemp(buf.data())) return "";
    return std::string(buf.data());
}

int main(void) {
    @autoreleasepool {

    // --- Network file systems ---
    {
        g_context = "fs types";
        CHECK(isNetworkFsType("smbfs") && isNetworkFsType("nfs") && isNetworkFsType("afpfs") &&
              isNetworkFsType("webdav"), "network types");
        CHECK(!isNetworkFsType("apfs") && !isNetworkFsType("exfat"), "local types");
    }

    // --- Walk on a temporary tree ---
    std::string tmp = makeTempDir();
    {
        g_context = "walk";
        CHECK(!tmp.empty(), "temp dir created");
        const std::string root = tmp + "/ssd";
        const std::string outside = tmp + "/outside";
        bool built = makeDir(root) && makeDir(outside) &&
            makeDir(root + "/music.hq") && makeDir(root + "/music.hq/Artist") &&
            makeFile(root + "/music.hq/Artist/01 Song.flac") &&
            makeFile(root + "/music.hq/Artist/cover.jpg") &&
            makeDir(root + "/music") && makeDir(root + "/music/Björk") &&
            makeFile(root + "/music/Björk/Jóga.flac") &&
            makeDir(root + "/music/@eaDir") && makeFile(root + "/music/@eaDir/thumb.jpg") &&
            makeDir(root + "/#recycle") && makeFile(root + "/#recycle/old.flac") &&
            makeFile(root + "/music/.DS_Store") && makeFile(root + "/music/._Song.flac") &&
            makeFile(outside + "/linked.flac") &&
            symlink("../../outside", (root + "/music/link").c_str()) == 0 &&
            symlink((outside + "/linked.flac").c_str(), (root + "/music/filelink.flac").c_str()) == 0;
        CHECK(built, "tree built");

        int hookCalls = 0;
        std::string hookMount;
        RootCheck accept = [&](const struct statfs &st) {
            hookCalls++;
            hookMount = st.f_mntonname;
            return std::string();
        };
        WalkResult r = walkMirrorTree(root, accept, nullptr);
        CHECK(r.ok, ("walk ok: " + r.error).c_str());
        CHECK(r.fileCount == 3, "three regular files counted");
        CHECK(r.keys.size() == 3, "three keys");
        CHECK(std::is_sorted(r.keys.begin(), r.keys.end()), "keys sorted");
        CHECK(containsKey(r, relKey("music.hq/Artist/01 Song.flac")), "plain file");
        CHECK(containsKey(r, relKey("music.hq/Artist/cover.jpg")), "any file type");
        CHECK(containsKey(r, relKey("music/Björk/Jóga.flac")), "NFD name found by NFC key");
        CHECK(!containsKey(r, relKey("music/link/linked.flac")), "dir symlink not followed");
        CHECK(!containsKey(r, relKey("music/filelink.flac")), "file symlink not counted");
        CHECK(!containsKey(r, relKey("music/@eaDir/thumb.jpg")), "@eaDir skipped");
        CHECK(!containsKey(r, relKey("#recycle/old.flac")), "#recycle skipped");
        CHECK(!containsKey(r, relKey("music/.DS_Store")) && !containsKey(r, relKey("music/._Song.flac")),
              "metadata files skipped");
        CHECK(hookCalls == 2, "root checked before and after the walk");
        CHECK(!hookMount.empty(), "hook got the root's statfs");

        WalkResult slash = walkMirrorTree(root + "/", accept, nullptr);
        CHECK(slash.ok && slash.keys == r.keys, "trailing slash on the root");

        WalkResult sub = walkMirrorTree(root + "/music.hq", nullptr, nullptr);
        CHECK(sub.ok && sub.fileCount == 2 && std::binary_search(sub.keys.begin(), sub.keys.end(),
              relKey("Artist/01 Song.flac")), "keys are relative to the walk root");

        RootCheck refuse = [](const struct statfs &) { return std::string("a different disk"); };
        WalkResult refused = walkMirrorTree(root, refuse, nullptr);
        CHECK(!refused.ok && refused.error == "a different disk" && refused.keys.empty(), "root check refusal");

        WalkResult missing = walkMirrorTree(tmp + "/nope", accept, nullptr);
        CHECK(!missing.ok && missing.rootMissing, "missing root");
        WalkResult notDir = walkMirrorTree(root + "/music.hq/Artist/cover.jpg", accept, nullptr);
        CHECK(!notDir.ok && notDir.rootMissing, "file as root");
        WalkResult invalid = walkMirrorTree("/", accept, nullptr);
        CHECK(!invalid.ok && !invalid.rootMissing, "filesystem root refused");

        const jl::CancelToken cancelled;
        cancelled.cancel();
        WalkResult pre = walkMirrorTree(root, accept, &cancelled);
        CHECK(!pre.ok && pre.error == "cancelled", "cancel before start");

        // Cancel during the walk: polled every 1,000 entries.
        const std::string big = tmp + "/big";
        bool bigBuilt = makeDir(big);
        for (int i = 0; i < 1100 && bigBuilt; i++) {
            bigBuilt = makeFile(big + "/f" + std::to_string(i) + ".flac");
        }
        CHECK(bigBuilt, "big tree built");
        const jl::CancelToken midCancel;
        RootCheck cancelOnFirstCheck = [&](const struct statfs &) {
            midCancel.cancel();
            return std::string();
        };
        WalkResult mid = walkMirrorTree(big, cancelOnFirstCheck, &midCancel);
        CHECK(!mid.ok && mid.error == "cancelled", "cancel during the walk");
        WalkResult full = walkMirrorTree(big, nullptr, nullptr);
        CHECK(full.ok && full.fileCount == 1100, "big tree walks fully without cancel");

        // An unreadable directory fails the whole scan.
        const std::string locked = root + "/music/locked";
        if (makeDir(locked) && makeFile(locked + "/x.flac") && chmod(locked.c_str(), 0) == 0) {
            if (geteuid() != 0) {
                WalkResult denied = walkMirrorTree(root, accept, nullptr);
                CHECK(!denied.ok && !denied.error.empty() && denied.keys.empty(), "unreadable dir fails the scan");
            }
            chmod(locked.c_str(), 0755);
        } else {
            CHECK(false, "locked dir set up");
        }

        // readlink() text resolves to the alias folder.
        const std::string link = tmp + "/link";
        if (symlink("ssd", link.c_str()) == 0) {
            char buf[1024];
            ssize_t n = readlink(link.c_str(), buf, sizeof(buf) - 1);
            CHECK(n > 0 && resolveLinkTarget(link, std::string(buf, (size_t)(n > 0 ? n : 0))) == root,
                  "relative readlink target resolves next to the link");
        } else {
            CHECK(false, "symlink created");
        }
    }
    if (!tmp.empty()) removeTree(tmp);

    printf("MirrorWalk tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;

    } // @autoreleasepool
}
