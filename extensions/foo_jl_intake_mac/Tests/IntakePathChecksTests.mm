//
//  IntakePathChecksTests.mm
//  foo_jl_intake_mac
//
//  IntakePathChecks on real files: the CLI path, the rules folder and the
//  search for bun.
//
// TEST_DEPS: src/Core/IntakeCommandArgs.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakePathChecks.h"
#include "TestHarness.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdlib>
#include <string>
#include <vector>

using namespace intake;

namespace {

std::string g_tempRoot;

std::string makeTempRoot() {
    const char *tmp = getenv("TMPDIR");
    std::string pattern = std::string(tmp && *tmp ? tmp : "/tmp/");
    if (pattern.back() != '/') pattern += '/';
    pattern += "intake-settings-XXXXXX";
    std::vector<char> buffer(pattern.begin(), pattern.end());
    buffer.push_back('\0');
    return mkdtemp(buffer.data()) ? std::string(buffer.data()) : std::string();
}

std::string makeDir(const std::string &name) {
    const std::string path = g_tempRoot + "/" + name;
    mkdir(path.c_str(), 0755);
    return path;
}

std::string makeFile(const std::string &path, mode_t mode) {
    const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd >= 0) {
        (void)write(fd, "#!/bin/sh\n", 10);
        close(fd);
    }
    chmod(path.c_str(), mode);
    return path;
}

void removeTree(const std::string &root) {
    if (root.empty()) return;
    // Restore permissions first so every file can be removed.
    NSString *path = [NSString stringWithUTF8String:root.c_str()];
    NSDirectoryEnumerator *walker = [[NSFileManager defaultManager] enumeratorAtPath:path];
    for (NSString *relative in walker) {
        chmod([path stringByAppendingPathComponent:relative].fileSystemRepresentation, 0755);
    }
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
}

} // anonymous namespace

static void testPathChecks() {
    g_context = "path-checks";
    const std::string dir = makeDir("paths");
    const std::string exec = makeFile(dir + "/intake", 0755);
    const std::string plain = makeFile(dir + "/plain", 0644);
    const std::string script = makeFile(dir + "/cli.ts", 0644);
    const std::string locked = makeFile(dir + "/locked", 0000);
    const std::string link = dir + "/link-to-intake";
    symlink(exec.c_str(), link.c_str());

    CHECK(checkExecutable(exec) == PathCheck::Ok && isExecutableFile(exec), "an executable file");
    CHECK(checkExecutable(link) == PathCheck::Ok, "a symlink to one (followed)");
    CHECK(checkExecutable(plain) == PathCheck::NotExecutable && !isExecutableFile(plain), "no execute bit");
    CHECK(checkExecutable(dir) == PathCheck::NotFile && !isExecutableFile(dir), "a directory is not a file");
    CHECK(checkExecutable(dir + "/missing") == PathCheck::Missing, "missing");
    CHECK(checkExecutable("relative/intake") == PathCheck::NotAbsolute, "relative");
    CHECK(checkExecutable("") == PathCheck::Empty, "empty");
    CHECK(checkExecutable(std::string("/bin/sh\0x", 9)) == PathCheck::Missing, "a NUL byte is never statted");

    CHECK(checkReadableFile(plain) == PathCheck::Ok && isReadableFile(plain), "a readable file");
    if (geteuid() != 0) {
        CHECK(checkReadableFile(locked) == PathCheck::NotReadable && !isReadableFile(locked), "mode 000: unreadable");
    }
    CHECK(checkReadableFile(dir) == PathCheck::NotFile, "a directory is not a readable file");

    CHECK(checkDirectory(dir) == PathCheck::Ok, "a folder");
    CHECK(checkDirectory(plain) == PathCheck::NotDirectory, "a file is not a folder");
    CHECK(checkDirectory(dir + "/missing") == PathCheck::Missing && checkDirectory("") == PathCheck::Empty &&
              checkDirectory("rules") == PathCheck::NotAbsolute,
          "missing, empty, relative");

    CHECK(checkCliPath(script) == PathCheck::Ok, "a .ts CLI only needs to be readable");
    CHECK(checkCliPath(plain) == PathCheck::NotExecutable, "any other CLI must be executable");
    CHECK(checkCliPath(exec) == PathCheck::Ok, "an executable CLI");
    CHECK(checkCliPath(dir + "/missing.ts") == PathCheck::Missing, "a missing .ts");
}

static void testFindBun() {
    g_context = "find-bun";
    const std::string none = makeDir("bun-none");
    const std::string notExec = makeDir("bun-plain");
    const std::string good = makeDir("bun-good");
    makeFile(notExec + "/bun", 0644);
    makeFile(good + "/bun", 0755);
    CHECK(findBun({none, notExec, good}, cliFilesOnDisk()) == good + "/bun", "the first executable candidate");
    CHECK(findBun({none, notExec}, cliFilesOnDisk()).empty() && findBun({}, cliFilesOnDisk()).empty(), "none: empty");
}

int main() {
    @autoreleasepool {
        g_tempRoot = makeTempRoot();
        if (g_tempRoot.empty()) {
            printf("FAIL: no temp directory\n");
            return 1;
        }
        testPathChecks();
        testFindBun();
        removeTree(g_tempRoot);
    }
    TEST_MAIN_END();
}
