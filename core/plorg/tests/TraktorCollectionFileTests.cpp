//
//  TraktorCollectionFileTests.cpp
//  foo_plorg
//
//  Replacing collection.nml when something fails, on a disk in memory.
//  Made-up content. The component tests the same code on the real disk.
//

#include "common/tests/Check.h"
#include "plorg/TraktorCollectionFile.h"
#include "plorg/tests/DiskChecks.h"
#include "plorg/tests/FakeDisk.h"

#include <algorithm>
#include <string>
#include <vector>

using namespace jl::plorg;

namespace {

const std::string kPath = "/docs/Traktor 4.5.1/collection.nml";
const std::string kBackups = "/support/traktor";
const std::string kOld = "<NML>old</NML>\n", kNew = "<NML>new one</NML>\n";
const std::string kBak = kBackups + "/collection.nml.bak";
const int64_t kNow = 1800000000;
const int64_t kDay = 24 * 60 * 60;

struct Stage {
    jl::MemoryFiles files;
    plorg_tests::FakeDisk disk{files};
    SwapRequest request;
    std::string stamp, err;

    // With backups a day apart, so that both are moved along.
    Stage() {
        files.addFile(kPath, kOld);
        files.addFile(kBak, std::string_view("<NML>older</NML>"));
        files.addFile(kBak + "2", std::string_view("<NML>oldest</NML>"));
        files.setInfo(kBak + "2", [](jl::FileInfo &i) { i.modified = jl::WallTime(std::chrono::seconds(kNow - 2 * kDay)); });
        request.path = kPath;
        request.expectedStamp = disk.stamp(kPath);
        request.backupDir = kBackups;
        request.bytes = NmlBytes::fromString(kNew);
        request.traktorRunning = [] { return false; };
        request.now = [] { return kNow; };
        request.freeBytes = [] { return uint64_t{1000000}; };
        request.style = jl::path::Style::Posix;
    }

    bool run() { return swapCollection(files, disk, request, stamp, err); }
    std::string text(const std::string &path) const { return files.textAt(path).value_or("(none)"); }
    bool leftovers() const { return files.exists(kPath + ".plorg-tmp") || files.exists(kBackups + "/collection.nml.new"); }
};

const jl::Error kFull = {jl::ErrorKind::NoSpace, 28, kPath + ": No space left on device"};

int callsOfOneSwap() {
    Stage s;
    const int before = s.files.calls();
    CHECK(s.run());
    return s.files.calls() - before;
}

} // namespace

TEST(works) {
    Stage s;
    CHECK(s.run());
    CHECK_EQ(s.err, "");
    CHECK_EQ(s.text(kPath), kNew);
    CHECK_EQ(s.text(kBak), kOld);
    CHECK_EQ(s.text(kBak + "2"), "<NML>older</NML>");
    CHECK_EQ(s.stamp, s.disk.stamp(kPath));
    CHECK(s.stamp != s.request.expectedStamp);
    CHECK(!s.leftovers());
    CHECK(s.files.stat(kBak).value().modified == jl::WallTime(std::chrono::seconds(kNow)));
}

// A backup reaches the disk before it takes the place of an older one.
TEST(orderOnTheDisk) {
    Stage s;
    CHECK(s.run());
    const std::vector<std::string> wanted = {
        "flush " + kBackups + "/collection.nml.new", "replace " + kBak + "2", "replace " + kBak,
        "replace " + kPath, "flush /docs/Traktor 4.5.1",
    };
    CHECK(s.disk.done == wanted);
}

TEST(diskKeepsItsWord) {
    jl::MemoryFiles files;
    plorg_tests::FakeDisk disk(files);
    files.addFolder("/disk");
    const auto markReadOnly = [&](const std::string &path) { files.setInfo(path, [](jl::FileInfo &i) { i.readOnly = true; }); };
    for (const std::string &problem : plorg_tests::diskProblems(files, disk, "/disk", markReadOnly, jl::path::Style::Posix)) CHECK_EQ(problem, "");
}

// One call fails, whichever it is: the collection is the old one, or all of the
// new one, and the result says which.
TEST(anyCallFails) {
    const int calls = callsOfOneSwap();
    CHECK(calls > 15);
    std::vector<std::string> reasons;
    for (int n = 1; n <= calls; n++) {
        Stage s;
        const std::string before = s.request.expectedStamp;
        s.files.failCall(n, kFull);
        const bool ok = s.run();
        CHECK_EQ(s.text(kPath), ok ? kNew : kOld);
        CHECK_EQ(s.err.empty(), ok);
        CHECK_EQ(s.stamp.empty(), !ok);
        CHECK(!s.leftovers());
        CHECK_EQ(s.disk.stamp(kPath), ok ? s.stamp : before);
        if (ok) CHECK_EQ(s.text(kBak), kOld);
        CHECK(s.files.exists(kBak) || s.files.exists(kBak + "2"));
        if (!ok && std::find(reasons.begin(), reasons.end(), s.err) == reasons.end()) reasons.push_back(s.err);
    }
    std::sort(reasons.begin(), reasons.end());
    const std::vector<std::string> wanted = {
        "cannot back up the collection: No space left on device",
        "cannot create the backup folder",
        "cannot keep the backup: No space left on device",
        "cannot keep the older backup: No space left on device",
        "cannot replace the collection: No space left on device",
        "cannot write next to the collection: No space left on device",
        "cannot write the new collection: No space left on device",
        "the backup of the collection is not complete",
        "the collection changed in the meantime",
        "the collection is missing",
    };
    CHECK(reasons == wanted);
}

// The disk goes away in the middle and stays away: nothing can be cleaned up,
// but the collection is whole.
TEST(everythingFailsFromACallOn) {
    const int calls = callsOfOneSwap();
    for (int n = 1; n <= calls; n++) {
        Stage s;
        for (int i = n; i < n + 100; i++) s.files.failCall(i, kFull);
        const bool ok = s.run();
        CHECK_EQ(s.text(kPath), ok ? kNew : kOld);
        CHECK_EQ(s.stamp.empty(), !ok);

        // The next swap clears up what was left.
        Stage next;
        if (!ok && s.files.exists(kPath + ".plorg-tmp")) next.files.addFile(kPath + ".plorg-tmp", s.text(kPath + ".plorg-tmp"));
        next.files.addFile(kBackups + "/collection.nml.new", std::string_view("half"));
        CHECK(next.run());
        CHECK_EQ(next.text(kPath), kNew);
        CHECK(!next.leftovers());
    }
}

TEST(diskFull) {
    Stage s;
    s.files.setFreeSpace(kOld.size());
    CHECK(!s.run());
    CHECK(s.err.starts_with("cannot write the new collection: "));
    CHECK_EQ(s.text(kPath), kOld);
    CHECK(!s.leftovers());
}

// Traktor saves its collection while the new one is written.
TEST(changedMeanwhile) {
    for (const int at : {1, 2}) {
        Stage s;
        int asked = 0;
        s.request.traktorRunning = [&] {
            if (++asked == at) s.files.addFile(kPath, std::string_view("<NML>theirs</NML>"));
            return false;
        };
        CHECK(!s.run());
        CHECK_EQ(s.err, "the collection changed in the meantime");
        CHECK_EQ(s.text(kPath), "<NML>theirs</NML>");
        CHECK(!s.leftovers());
    }
}

TEST(relativeBackupFolder) {
    Stage s;
    s.request.backupDir = "relative/folder";
    CHECK(!s.run());
    CHECK_EQ(s.err, "cannot create the backup folder");
}

TEST(finding) {
    jl::MemoryFiles files;
    const std::string base = "/docs/Native Instruments/Traktor ";
    for (const char *version : {"4.5.1", "4.10.0", "3.11.1", "Pro"}) files.addFile(base + version + "/collection.nml", kOld);
    files.addFolder(base + "5.0/collection.nml");
    const std::vector<std::string> wanted = {base + "4.10.0/collection.nml", base + "4.5.1/collection.nml", base + "3.11.1/collection.nml"};
    CHECK(findCollections(files, "/docs", jl::path::Style::Posix) == wanted);
    CHECK(findCollections(files, "/none", jl::path::Style::Posix).empty());
}

TEST(complete) {
    jl::MemoryFiles files;
    files.addFile("/a", std::string(500, 'x') + "</NML>\r\n");
    files.addFile("/b", std::string_view("</NML"));
    CHECK(fileLooksComplete(files, "/a"));
    CHECK(!fileLooksComplete(files, "/b"));
    CHECK(!fileLooksComplete(files, "/c"));
    CHECK(!fileLooksComplete(files, "/"));
}
