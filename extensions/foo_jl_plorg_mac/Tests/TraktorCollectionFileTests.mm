//
//  TraktorCollectionFileTests.mm
//  foo_plorg_mac
//
//  TraktorCollectionFile (finding and replacing Traktor's collection.nml) on
//  the real disk, in a temporary folder under $TMPDIR, with made-up content.
//

#import <Foundation/Foundation.h>
#include "../src/Core/MacDisk.h"
#include "plorg/TraktorCollectionFile.h"
#include "plorg/tests/DiskChecks.h"

#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

using namespace plorg_link;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), std::string(what).c_str()); \
        }                                                                        \
    } while (0)

#define CHECK_STR(got, want, what)                                               \
    do {                                                                         \
        g_checks++;                                                              \
        std::string _g = (got), _w = (want);                                     \
        if (_g != _w) {                                                          \
            g_failures++;                                                        \
            printf("FAIL [%s] %s: got \"%s\", expected \"%s\"\n",                \
                   g_context.c_str(), std::string(what).c_str(), _g.c_str(), _w.c_str()); \
        }                                                                        \
    } while (0)

static const int64_t kNow = 1800000000;
static const int64_t kHour = 3600;

static std::string content(const std::string &name) {
    return "<NML>" + name + "</NML>\n";
}

static void makeFolder(const std::string &path) {
    [[NSFileManager defaultManager] createDirectoryAtPath:@(path.c_str()) withIntermediateDirectories:YES attributes:nil error:nil];
}

static void writeFile(const std::string &path, const std::string &text) {
    NSData *d = [NSData dataWithBytes:text.data() length:text.size()];
    CHECK([d writeToFile:@(path.c_str()) atomically:NO], "test file written: " + path);
}

static std::string readFile(const std::string &path) {
    NSData *d = [NSData dataWithContentsOfFile:@(path.c_str())];
    return d ? std::string((const char *)d.bytes, d.length) : std::string("(missing)");
}

static bool exists(const std::string &path) {
    struct stat st;
    return lstat(path.c_str(), &st) == 0;
}

static void removeTree(const std::string &path) {
    [[NSFileManager defaultManager] removeItemAtPath:@(path.c_str()) error:nil];
}

static std::vector<std::string> listing(const std::string &folder) {
    std::vector<std::string> out;
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@(folder.c_str()) error:nil]) {
        out.push_back(name.UTF8String);
    }
    std::sort(out.begin(), out.end());
    return out;
}

typedef std::vector<std::string> Names;

// One test's folders: a collection with content("original") and where its
// backups go. The calls the swap makes are counted, so that a test can act at
// the first or the second check.
struct Stage {
    std::string root, folder, path, backups;
    SwapRequest request;
    int runningCalls = 0, freeCalls = 0;
    int runningFrom = 0;  // Traktor runs from this check on; 0 = never
    int lowFrom = 0;      // the disk is full from this check on; 0 = never
    std::function<void(int)> atCheck;

    explicit Stage(const std::string &parent, const std::string &name) {
        root = parent + "/" + name;
        folder = root + "/Traktor 4.5.1";
        path = folder + "/collection.nml";
        backups = root + "/support/traktor";
        makeFolder(folder);
        writeFile(path, content("original"));
        prepare("new");
    }

    void prepare(const std::string &text) {
        runningCalls = freeCalls = 0;
        request.path = path;
        request.expectedStamp = macDisk().stamp(path);
        request.backupDir = backups;
        request.bytes = NmlBytes::fromString(content(text));
        request.now = [] { return kNow; };
        request.traktorRunning = [this] {
            runningCalls++;
            if (atCheck) atCheck(runningCalls);
            return runningFrom > 0 && runningCalls >= runningFrom;
        };
        request.freeBytes = [this]() -> uint64_t {
            freeCalls++;
            return lowFrom > 0 && freeCalls >= lowFrom ? 10 : 1000000000;
        };
    }

    bool run(std::string &stamp, std::string &err) { return swapCollection(macFiles(), macDisk(), request, stamp, err); }

    // The swap must fail and leave the collection exactly as it is.
    void mustFail(const std::string &reason, const std::string &what) {
        const std::string beforeStamp = macDisk().stamp(path), before = readFile(path);
        std::string stamp, err;
        CHECK(!run(stamp, err), what + ": refused");
        CHECK(err.find(reason) != std::string::npos, what + ": reason is \"" + err + "\"");
        CHECK(stamp.empty(), what + ": no stamp");
        CHECK_STR(readFile(path), before, what + ": the collection is untouched");
        CHECK_STR(macDisk().stamp(path), beforeStamp, what + ": the same file");
        noLeftovers(what);
    }

    void noLeftovers(const std::string &what) {
        CHECK(!exists(path + ".plorg-tmp"), what + ": no temp file");
        CHECK(!exists(backups + "/collection.nml.new"), what + ": no half backup");
    }
};

int main(void) {
    @autoreleasepool {

    char tmpl[1024];
    snprintf(tmpl, sizeof(tmpl), "%splorg_traktor_tests.XXXXXX", NSTemporaryDirectory().fileSystemRepresentation);
    if (!mkdtemp(tmpl)) {
        printf("FATAL: no temporary folder\n");
        return 1;
    }
    char resolved[PATH_MAX];
    const std::string tmp = realpath(tmpl, resolved) ? resolved : tmpl;

    // --- Stamps and completeness ---
    {
        g_context = "stamp";
        const std::string f = tmp + "/stamp.nml";
        CHECK_STR(macDisk().stamp(f), "", "missing file");
        writeFile(f, content("a"));
        const std::string a = macDisk().stamp(f);
        CHECK(!a.empty() && std::count(a.begin(), a.end(), ':') == 4, "five parts");
        CHECK_STR(macDisk().stamp(f), a, "stable");
        struct timespec times[2] = {{1700000000, 5}, {1700000000, 5}};
        utimensat(AT_FDCWD, f.c_str(), times, 0);
        const std::string b = macDisk().stamp(f);
        CHECK(b != a && b.find(":1700000000000000005:") != std::string::npos, "the date to the nanosecond");
        writeFile(f, content("ab"));
        utimensat(AT_FDCWD, f.c_str(), times, 0);
        CHECK(macDisk().stamp(f) != b, "the size");
        const std::string c = macDisk().stamp(f);
        unlink(f.c_str());
        writeFile(f, content("ab"));
        utimensat(AT_FDCWD, f.c_str(), times, 0);
        CHECK(macDisk().stamp(f) != c, "another file with the same date and size");
        // plorg_links.json holds stamps of earlier versions: the format is fixed.
        writeFile(f, content("abc"));  // the two dates differ from here on
        struct stat st;
        CHECK(stat(f.c_str(), &st) == 0 && st.st_mtimespec.tv_sec != st.st_birthtimespec.tv_sec, "two dates");
        char wanted[200];
        snprintf(wanted, sizeof(wanted), "%lld:%llu:%lld:%lld:%lld", (long long)st.st_dev, (unsigned long long)st.st_ino, (long long)st.st_size,
                 st.st_mtimespec.tv_sec * 1000000000LL + st.st_mtimespec.tv_nsec, st.st_birthtimespec.tv_sec * 1000000000LL + st.st_birthtimespec.tv_nsec);
        CHECK_STR(macDisk().stamp(f), wanted, "device, file, size, date, date made");

        g_context = "disk";
        makeFolder(tmp + "/disk");
        const auto markReadOnly = [](const std::string &path) { chmod(path.c_str(), 0444); };
        for (const std::string &problem : plorg_tests::diskProblems(macFiles(), macDisk(), tmp + "/disk", markReadOnly)) CHECK(false, problem);
        CHECK(symlink((tmp + "/nowhere").c_str(), (tmp + "/dangling").c_str()) == 0, "link made");
        CHECK(!macDisk().create(tmp + "/dangling", f) && !exists(tmp + "/nowhere"), "create does not follow a link");

        g_context = "complete";
        struct { const char *text; bool complete; } cases[] = {
            {"<NML></NML>\n", true}, {"</NML>", true}, {"x</NML>\r\n\r\n", true}, {"<NML></NML", false},
            {"<NML>", false}, {"", false}, {"</NML>x", false}, {"\n", false}, {"/NML>", false},
        };
        for (auto &k : cases) {
            writeFile(f, k.text);
            CHECK(fileLooksComplete(macFiles(), f) == k.complete, k.text);
        }
        writeFile(f, std::string(5000, 'x') + "</NML>\n");
        CHECK(fileLooksComplete(macFiles(), f), "a longer file");
        CHECK(!fileLooksComplete(macFiles(), tmp + "/none.nml") && !fileLooksComplete(macFiles(), tmp), "no file");
    }

    // --- Finding collections ---
    {
        g_context = "find";
        const std::string docs = tmp + "/Documents";
        CHECK(findCollections(macFiles(), docs).empty(), "no folder");
        for (const char *name : {"Traktor 4.5.1", "Traktor 4.10.0", "Traktor 3.11.1", "Traktor 4.5", "Traktor 4.5.1 copy",
                                 "Traktor Pro", "Traktor ", "Traktor 4..5", "Traktor 4.", "traktor 9.0", "Other 5.0",
                                 "Traktor 99999999999"}) {
            makeFolder(docs + "/Native Instruments/" + name);
            writeFile(docs + "/Native Instruments/" + name + "/collection.nml", content(name));
        }
        makeFolder(docs + "/Native Instruments/Traktor 5.0.0");                  // no collection in it
        makeFolder(docs + "/Native Instruments/Traktor 6.0.0/collection.nml");   // a folder by that name
        writeFile(docs + "/Native Instruments/Traktor 7.0.0", "a file");
        const std::string base = docs + "/Native Instruments/Traktor ";
        CHECK(findCollections(macFiles(), docs) == Names({base + "4.10.0/collection.nml", base + "4.5.1/collection.nml",
                                              base + "4.5/collection.nml", base + "3.11.1/collection.nml"}),
              "newest version first, by number");
    }

    // --- A swap that works ---
    {
        g_context = "swap";
        Stage s(tmp, "swap");
        chmod(s.path.c_str(), 0640);
        s.prepare("new");
        std::string stamp, err;
        CHECK(s.run(stamp, err), "swapped: " + err);
        CHECK_STR(readFile(s.path), content("new"), "the new content");
        CHECK_STR(stamp, macDisk().stamp(s.path), "the stamp returned is the file's");
        CHECK(stamp != s.request.expectedStamp, "and a new one");
        struct stat st;
        CHECK(stat(s.path.c_str(), &st) == 0 && (st.st_mode & 07777) == 0640, "same mode");
        CHECK(listing(s.folder) == Names({"collection.nml"}), "nothing else beside it");
        CHECK(listing(s.backups) == Names({"collection.nml.bak"}), "one backup");
        CHECK_STR(readFile(s.backups + "/collection.nml.bak"), content("original"), "with the old content");
        CHECK(stat((s.backups + "/collection.nml.bak").c_str(), &st) == 0 && st.st_mtimespec.tv_sec == kNow, "dated when it was made");
        CHECK(s.runningCalls == 2 && s.freeCalls == 2, "checked twice");

        // The stamp returned is good for the next swap.
        s.prepare("newer");
        s.request.expectedStamp = stamp;
        CHECK(s.run(stamp, err), "swapped again: " + err);
        CHECK_STR(readFile(s.path), content("newer"), "newer content");
    }

    // --- Through a link ---
    {
        g_context = "link";
        Stage s(tmp, "link");
        const std::string link = s.root + "/linked";
        CHECK(symlink(s.folder.c_str(), link.c_str()) == 0, "folder linked");
        const std::string fileLink = s.root + "/collection-link.nml";
        CHECK(symlink(s.path.c_str(), fileLink.c_str()) == 0, "file linked");
        std::string stamp, err;
        s.request.path = link + "/collection.nml";
        CHECK(s.run(stamp, err), "through a linked folder: " + err);
        s.prepare("second");
        s.request.path = fileLink;
        CHECK(s.run(stamp, err), "through a linked file: " + err);
        struct stat st;
        CHECK(lstat(fileLink.c_str(), &st) == 0 && S_ISLNK(st.st_mode), "the link is still a link");
        CHECK_STR(readFile(s.path), content("second"), "the file itself was replaced");
    }

    // --- Each guard, at the first check ---
    {
        g_context = "first check";
        Stage s(tmp, "first");
        s.runningFrom = 1;
        s.mustFail("Traktor is running", "Traktor running");
        s.runningFrom = 0;
        s.prepare("new");
        s.request.expectedStamp = "1:2:3:4:5";
        s.mustFail("changed", "other stamp");
        s.prepare("new");
        s.lowFrom = 1;
        s.mustFail("disk space", "disk full");
        s.lowFrom = 0;
        CHECK(!exists(s.backups), "no backup was made");

        // Exactly three times the size is enough, one byte less is not.
        s.prepare("a longer text than the original one");
        const uint64_t size = s.request.bytes->size();
        s.request.freeBytes = [&] { return 3 * size - 1; };
        s.mustFail("disk space", "one byte short");
        int calls = 0;
        s.request.freeBytes = [&] { return calls++ == 0 ? 3 * size : 2 * size; };  // the temp file takes one
        std::string stamp, err;
        CHECK(s.run(stamp, err), "just enough: " + err);
    }

    // --- Each guard, at the second check ---
    {
        g_context = "second check";
        Stage s(tmp, "second");
        s.runningFrom = 2;
        s.mustFail("Traktor is running", "Traktor started");
        CHECK(s.runningCalls == 2, "it was the second check");
        s.runningFrom = 0;

        s.prepare("new");
        s.lowFrom = 2;
        s.mustFail("disk space", "disk full");
        CHECK(s.freeCalls == 2, "it was the second check");
        s.lowFrom = 0;

        // Traktor (or anyone) writes the file between the checks.
        s.prepare("new");
        bool tempWasThere = false;
        s.atCheck = [&](int call) {
            if (call != 2) return;
            tempWasThere = exists(s.path + ".plorg-tmp");
            writeFile(s.path, content("theirs"));
        };
        std::string stamp, err;
        CHECK(!s.run(stamp, err) && err.find("changed") != std::string::npos, "changed in between: refused");
        CHECK(tempWasThere, "the new file was ready by then");
        CHECK_STR(readFile(s.path), content("theirs"), "their change is kept");
        s.noLeftovers("changed in between");

        // Replaced by another file with the same content.
        s.prepare("new");
        s.atCheck = [&](int call) {
            if (call != 2) return;
            writeFile(s.path + ".x", content("theirs"));
            rename((s.path + ".x").c_str(), s.path.c_str());
        };
        CHECK(!s.run(stamp, err) && err.find("changed") != std::string::npos, "replaced in between: refused");
        s.noLeftovers("replaced in between");

        // Gone.
        s.prepare("new");
        s.atCheck = [&](int call) { if (call == 2) unlink(s.path.c_str()); };
        CHECK(!s.run(stamp, err) && err.find("changed") != std::string::npos, "deleted in between: refused");
        CHECK(!exists(s.path), "and not brought back");
        s.noLeftovers("deleted in between");
    }

    // --- Requests that make no sense ---
    {
        g_context = "bad request";
        Stage s(tmp, "bad");
        s.request.bytes = nullptr;
        s.mustFail("complete", "no bytes");
        s.request.bytes = NmlBytes::fromString("");
        s.mustFail("complete", "empty");
        s.request.bytes = NmlBytes::fromString("<NML>");
        s.mustFail("complete", "cut short");
        s.prepare("new");
        s.request.expectedStamp = "";
        s.mustFail("missing", "no stamp");
        s.prepare("new");
        s.request.traktorRunning = nullptr;
        s.mustFail("cannot be checked", "no Traktor check");
        s.prepare("new");
        s.request.freeBytes = nullptr;
        s.mustFail("cannot be checked", "no disk check");
        s.prepare("new");
        s.request.now = nullptr;
        s.mustFail("cannot be checked", "no clock");
        s.prepare("new");
        s.request.path = s.folder;
        s.mustFail("missing", "a folder");
        s.prepare("new");
        s.request.path = s.path + "x";
        s.mustFail("missing", "no such file");
        CHECK(!exists(s.path + "x"), "and none made");
        s.prepare("new");
        s.request.backupDir = "";
        s.mustFail("backup folder", "no backup folder");
        s.request.backupDir = "relative/folder";
        s.mustFail("backup folder", "relative backup folder");
        writeFile(s.root + "/file", "x");
        s.request.backupDir = s.root + "/file";
        s.mustFail("backup folder", "a file instead of the backup folder");
        s.request.backupDir = s.root + "/file/below";
        s.mustFail("backup folder", "a file above the backup folder");
    }

    // --- Folders that cannot be written ---
    if (geteuid() != 0) {
        g_context = "read-only";
        Stage s(tmp, "readonly");
        makeFolder(s.backups);
        chmod(s.backups.c_str(), 0555);
        s.mustFail("back up", "backup folder read-only");
        chmod(s.backups.c_str(), 0755);
        s.prepare("new");
        chmod(s.folder.c_str(), 0555);
        s.mustFail("next to the collection", "Traktor's folder read-only");
        chmod(s.folder.c_str(), 0755);

        // A backup that cannot be rotated: .bak2 is a folder with something in it.
        s.prepare("new");
        const std::string bak2 = s.backups + "/collection.nml.bak2";
        makeFolder(bak2 + "/x");
        struct timespec old[2] = {{kNow - 100 * kHour, 0}, {kNow - 100 * kHour, 0}};
        utimensat(AT_FDCWD, bak2.c_str(), old, 0);
        s.mustFail("older backup", "backup cannot be rotated");
        removeTree(bak2);
    }

    // --- Locked in the Finder ---
    // A known defect: the copy for the backup is locked as well and stays, so
    // later swaps are refused even when the collection is unlocked again.
    {
        g_context = "locked";
        Stage s(tmp, "locked");
        const std::string copy = s.backups + "/collection.nml.new";
        CHECK(chflags(s.path.c_str(), UF_IMMUTABLE) == 0, "locked");
        std::string stamp, err;
        CHECK(!s.run(stamp, err), "refused");
        CHECK_STR(err, "the backup of the collection is not complete", "reason");
        CHECK_STR(readFile(s.path), content("original"), "the collection is untouched");
        CHECK(exists(copy), "the locked copy stays");
        CHECK(chflags(s.path.c_str(), 0) == 0, "unlocked");
        s.prepare("new");
        CHECK(!s.run(stamp, err), "still refused");
        CHECK(err.starts_with("cannot back up the collection: "), "reason after unlocking: " + err);
        CHECK(chflags(copy.c_str(), 0) == 0, "copy unlocked");
        s.prepare("new");
        CHECK(s.run(stamp, err), "swapped once both are unlocked: " + err);
        s.noLeftovers("unlocked");
    }

    // --- Rotation ---
    {
        g_context = "rotation";
        Stage s(tmp, "rotation");
        const std::string bak = s.backups + "/collection.nml.bak", bak2 = s.backups + "/collection.nml.bak2";
        struct Step { int64_t hours; const char *text, *bak, *bak2; };
        const std::vector<Step> steps = {
            // after the swap: collection, .bak and .bak2
            {0, "v1", "original", nullptr},
            {1, "v2", "v1", "original"},   // .bak2 was missing
            {2, "v3", "v2", "original"},   // .bak2 is 2 hours old: kept
            {24, "v4", "v3", "original"},  // exactly a day: kept
            {25, "v5", "v4", "v3"},        // over a day: the last backup takes its place
            {26, "v6", "v5", "v3"},
            {48, "v7", "v6", "v3"},        // v3 was backed up at 24 h: a day old, kept
            {49, "v8", "v7", "v6"},
        };
        for (const Step &step : steps) {
            s.prepare(step.text);
            s.request.now = [&] { return kNow + step.hours * kHour; };
            std::string stamp, err;
            CHECK(s.run(stamp, err), std::string(step.text) + ": " + err);
            CHECK_STR(readFile(s.path), content(step.text), "collection");
            CHECK_STR(readFile(bak), content(step.bak), std::string(step.text) + ": .bak");
            CHECK_STR(readFile(bak2), step.bak2 ? content(step.bak2) : "(missing)", std::string(step.text) + ": .bak2");
            CHECK(listing(s.backups).size() == (step.bak2 ? 2u : 1u), "no other backups");
        }

        // A day-old .bak2 stays when there is no .bak to replace it.
        unlink(bak.c_str());
        s.prepare("v9");
        s.request.now = [] { return kNow + 1000 * kHour; };
        std::string stamp, err;
        CHECK(s.run(stamp, err), "without .bak: " + err);
        CHECK_STR(readFile(bak), content("v8"), ".bak made again");
        CHECK_STR(readFile(bak2), content("v6"), ".bak2 kept");
        // A clock that went back does not throw backups away.
        s.prepare("v10");
        s.request.now = [] { return kNow - 1000 * kHour; };
        CHECK(s.run(stamp, err), "clock went back: " + err);
        CHECK_STR(readFile(bak2), content("v6"), ".bak2 kept when the clock went back");
    }

    // --- Left over from a crash ---
    {
        g_context = "crash";
        Stage s(tmp, "crash");
        makeFolder(s.backups);
        writeFile(s.path + ".plorg-tmp", std::string(1000, 'x'));
        writeFile(s.backups + "/collection.nml.new", std::string(1000, 'y'));
        chmod((s.path + ".plorg-tmp").c_str(), 0400);
        std::string stamp, err;
        CHECK(s.run(stamp, err), "swapped: " + err);
        CHECK_STR(readFile(s.path), content("new"), "the new content");
        CHECK_STR(readFile(s.backups + "/collection.nml.bak"), content("original"), "the backup");
        s.noLeftovers("after a crash");

        // Also removed when the swap is refused.
        writeFile(s.path + ".plorg-tmp", "x");
        s.prepare("newer");
        s.runningFrom = 1;
        s.mustFail("Traktor is running", "refused after a crash");

        // A link planted there is replaced, not followed.
        s.runningFrom = 0;
        s.prepare("newer");
        writeFile(s.root + "/victim", "keep");
        CHECK(symlink((s.root + "/victim").c_str(), (s.path + ".plorg-tmp").c_str()) == 0, "link planted");
        CHECK(s.run(stamp, err), "swapped over a link: " + err);
        CHECK_STR(readFile(s.root + "/victim"), "keep", "the link's target is untouched");
        CHECK_STR(readFile(s.path), content("newer"), "newer content");
    }

    removeTree(tmp);

    printf("TraktorCollectionFile tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;

    } // @autoreleasepool
}
