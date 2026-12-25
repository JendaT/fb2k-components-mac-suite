//
//  IntakeLinkReaderTests.mm
//  foo_jl_intake_mac
//
//  posixLinkReader on a real temp directory, through WatchSet::build,
//  readShareLink and classifyIncome.
//
//

#import <Foundation/Foundation.h>

#include "intake/IntakeAutoScan.h"
#include "../src/Core/IntakeLinkReader.h"
#include "intake/IntakePath.h"
#include "TestHarness.h"

#include <climits>
#include <cstdlib>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

using namespace intake;

namespace {

const MountEntry kRoot{"/", "/dev/disk3s1s1", "apfs", true};

std::string key(const std::string &path) {
    std::string out;
    normalizePath(path, out, jl::path::Style::Posix);
    return out;
}

} // anonymous namespace

static void testRealTempDirectory() {
    g_context = "real-temp";
    std::string base = NSTemporaryDirectory().UTF8String;
    if (!base.empty() && base.back() == '/') base.pop_back();
    std::string tmpl = base + "/intake-watchset-XXXXXX";
    std::vector<char> buf(tmpl.begin(), tmpl.end());
    buf.push_back('\0');
    if (!mkdtemp(buf.data())) {
        CHECK(false, "mkdtemp");
        return;
    }
    const std::string dir = buf.data();
    const std::string income = dir + "/income";
    mkdir(income.c_str(), 0755);

    WatchSet ws = WatchSet::build({income, dir + "/not-yet"}, {kRoot}, &posixLinkReader);
    char buffer[PATH_MAX];
    const bool ok = ::realpath(income.c_str(), buffer) != nullptr;
    const std::string real = ok ? buffer : income;
    CHECK(ok, "the temp folder resolves");
    CHECK(ws.streamPaths().size() == 2, "two stream paths");
    CHECK(ws.entries().size() == 2 && ws.entries()[0].fsPath == real && ws.entries()[0].resolved,
          "the stream gets realpath's spelling (lstat/readlink one component at a time)");
    CHECK(ws.entries().size() == 2 && ws.entries()[1].fsPath == parentDirectory(real) + "/not-yet",
          "a missing folder: its parent resolved, the rest kept");
    std::vector<std::string> keys;
    CHECK(ws.mapEventDirectory(real + "/Fixture Artist - New Album", *MountAliases::none(), keys) &&
              keys.size() == 1 && keys[0] == key(income + "/Fixture Artist - New Album"),
          "an event in realpath's spelling maps back to the original spelling");

    rmdir(income.c_str());
    rmdir(dir.c_str());
}

// B11: readShareLink with the real reader, in a fresh temp directory
// (spelled through /var -> /private/var, so the parent is resolved too).
static void testRealShareLink() {
    g_context = "real-share-link";
    std::string base = NSTemporaryDirectory().UTF8String;
    if (!base.empty() && base.back() == '/') base.pop_back();
    std::string tmpl = base + "/intake-sharelink-XXXXXX";
    std::vector<char> buf(tmpl.begin(), tmpl.end());
    buf.push_back('\0');
    if (!mkdtemp(buf.data())) {
        CHECK(false, "mkdtemp");
        return;
    }
    const std::string dir = buf.data();
    const std::string target = dir + "/target";
    const std::string link = dir + "/link";
    const std::string dangling = dir + "/dangling";
    mkdir(target.c_str(), 0755);
    const bool made = symlink("target", link.c_str()) == 0 && symlink((dir + "/gone").c_str(), dangling.c_str()) == 0;
    CHECK(made, "symlinks created");
    char buffer[PATH_MAX];
    const std::string realDir = ::realpath(dir.c_str(), buffer) ? std::string(buffer) : dir;

    ShareLinkRead l = readShareLink(link + "/", {kRoot}, &posixLinkReader, jl::path::kNative);
    CHECK(l.status == ShareLinkStatus::Link && l.linkPath == link && l.resolvedParent == realDir &&
              l.rawTarget == realDir + "/target",
          "a relative link: read from the resolved parent, target in realpath's spelling, link path as configured");
    l = readShareLink(dangling, {kRoot}, &posixLinkReader, jl::path::kNative);
    CHECK(l.status == ShareLinkStatus::Link && l.rawTarget == realDir + "/gone", "a dangling link keeps its target");
    CHECK(readShareLink(target, {kRoot}, &posixLinkReader, jl::path::kNative).status == ShareLinkStatus::NotLink, "a folder");
    CHECK(readShareLink(dir + "/none", {kRoot}, &posixLinkReader, jl::path::kNative).status == ShareLinkStatus::Missing, "missing");

    unlink(link.c_str());
    unlink(dangling.c_str());
    rmdir(target.c_str());
    rmdir(dir.c_str());
}

// The temp folder is under /var -> /private/var.
static void testRealIncome() {
    g_context = "real-income";
    std::string base = NSTemporaryDirectory().UTF8String;
    if (!base.empty() && base.back() == '/') base.pop_back();
    char real[PATH_MAX];
    if (realpath(base.c_str(), real) == nullptr) {
        CHECK(false, "realpath of the temp folder");
        return;
    }
    const IncomeCheck c = classifyIncome(base, {kRoot}, posixLinkReader, jl::path::kNative);
    CHECK(c.presence == IncomePresence::Local && c.resolved == real, "a real temp folder: local, resolved like realpath");
}

int main() {
    @autoreleasepool {
        testRealIncome();
        testRealTempDirectory();
        testRealShareLink();
    }
    TEST_MAIN_END();
}
