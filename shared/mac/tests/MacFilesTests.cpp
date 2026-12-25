#include "Services.h"
#include "common/tests/FilesChecks.h"
#include <cstdlib>
#include <fcntl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>

const bool changesCase = true;
std::shared_ptr<jl::Files> newFiles() { return jl::makeFiles(); }
std::string testFolder() {
    struct Folder {
        std::string path;
        Folder() { char name[] = "/private/tmp/jl-files-XXXXXX"; path = ::mkdtemp(name); }
        ~Folder() { ::rmdir(path.c_str()); }
    };
    static const Folder folder;
    return folder.path;
}
bool makeLink(const std::string& path, const std::string& target) { return ::symlink(target.c_str(), path.c_str()) == 0; }
void makeReadOnly(const std::string& path) { ::chmod(path.c_str(), 0444); }

namespace {
int modeOf(const std::string& path) { struct ::stat s{}; return ::stat(path.c_str(), &s) == 0 ? s.st_mode & 0777 : -1; }
}

TEST(pathsThatArentAbsolute) { checkBadPaths(); }

TEST(permissions) {
    const Place p("modes");
    p.put("a", "1", {.privateToUser = true});
    CHECK_EQ(modeOf(p.at("a")), 0600);
    p.put("b", "1");
    ::chmod(p.at("b").c_str(), 0640);
    p.put("b", "2");
    CHECK_EQ(modeOf(p.at("b")), 0640);
    p.put("b", "3", {.atomic = false, .privateToUser = true});
    CHECK_EQ(modeOf(p.at("b")), 0600);
    p.files->makeFolder(p.at("d/e"), true, true);
    CHECK_EQ(modeOf(p.at("d")), 0700);
    CHECK_EQ(modeOf(p.at("d/e")), 0700);

    ::chmod(p.at("b").c_str(), 0440);
    const auto info = p.files->stat(p.at("b"));
    CHECK(info && info.value().readOnly);
    for (const bool atomic : {true, false}) CHECK_EQ(p.put("b", "4", {.atomic = atomic}), ErrorKind::Denied);
    CHECK_EQ(p.text("b"), "3");
    CHECK_EQ(kindOf(p.files->remove(p.at("b"))), ErrorKind::None);

    ::chmod(p.at("d/e").c_str(), 0500);
    CHECK_EQ(p.put("d/e/x", "1"), ErrorKind::Denied);
    ::chmod(p.at("d/e").c_str(), 0700);
}

TEST(whatMayRun) {
    const Place p("run");
    p.put("plain", "x");
    p.put("tool", "x");
    ::chmod(p.at("tool").c_str(), 0755);
    CHECK(!p.files->isExecutable(p.at("plain")));
    CHECK(p.files->isExecutable(p.at("tool")));
    CHECK(makeLink(p.at("link"), p.at("tool")) && p.files->isExecutable(p.at("link")));
    CHECK(!p.files->isExecutable("tool"));
}

TEST(hiddenFiles) {
    const Place p("hidden");
    p.put(".dot", "");
    p.put("flag", "");
    p.put("plain", "");
    ::chflags(p.at("flag").c_str(), UF_HIDDEN);
    const auto l = p.files->list(p.root);
    CHECK(l && l.value().size() == 3);
    if (l) for (const auto& e : l.value()) CHECK_EQ(e.info.hidden, e.name != "plain");
}

TEST(aPipeDoesNotHoldAReader) {
    const Place p("pipe");
    ::mkfifo(p.at("pipe").c_str(), 0600);
    CHECK_EQ(kindOf(p.files->read(p.at("pipe"))), ErrorKind::Failed);
    const auto info = p.files->stat(p.at("pipe"));
    CHECK(info && info.value().type == Type::Other);
}

TEST(aDiskThatHasGone) {
    const auto files = newFiles();
    CHECK_EQ(kindOf(files->read("/Volumes/jl-no-such-disk/a/b")), ErrorKind::Unreachable);
    CHECK_EQ(kindOf(files->stat("/Volumes/jl-no-such-disk")), ErrorKind::Unreachable);
    CHECK_EQ(kindOf(files->list("/Volumes/jl-no-such-disk/a")), ErrorKind::Unreachable);
    CHECK_EQ(kindOf(files->write("/Volumes/jl-no-such-disk/a", {})), ErrorKind::Unreachable);
}

TEST(brokenAndCircularLinks) {
    const Place p("broken");
    makeLink(p.at("toNew"), "new");                                // relative to the link's folder
    CHECK_EQ(p.put("toNew", "1"), ErrorKind::None);
    CHECK_EQ(p.text("new"), "1");
    makeLink(p.at("one"), "two");
    makeLink(p.at("two"), "one");
    CHECK_EQ(p.put("one", "1"), ErrorKind::Failed);
    CHECK_EQ(kindOf(p.files->read(p.at("one"))), ErrorKind::Failed);
    p.files->makeFolder(p.at("d"), true);
    p.put("d/x", "kept");
    makeLink(p.at("l"), "d");
    CHECK_EQ(kindOf(p.files->removeTree(p.at("l") + "/")), ErrorKind::None);
    CHECK_EQ(p.text("d/x"), "kept");
}

TEST(renamingOneOfTwoNames) {
    const Place p("names2");
    p.put("Ža", "1");
    CHECK_EQ(::link(p.at("Ža").c_str(), p.at("b").c_str()), 0);
    const auto move = [&](const char* a, const char* b) { return kindOf(p.files->rename(p.at(a), p.at(b), false)); };
    CHECK_EQ(move("Ža", "žA"), ErrorKind::None);
    CHECK((p.names() == Names{"b", "žA"}));
    CHECK_EQ(move("b", "žA"), ErrorKind::Exists);
    p.files->makeFolder(p.at("d"), false);
    CHECK_EQ(::link(p.at("b").c_str(), p.at("d/B").c_str()), 0);
    CHECK_EQ(move("b", "d/b"), ErrorKind::Exists);                 // another entry, though the names are alike
    CHECK((p.names() == Names{"b", "d", "žA"}));
}

TEST(aDeepTreeNeedsFewOpenFiles) {
    const Place p("tree");
    std::string deep = "t";
    for (int i = 0; i < 300; ++i) {
        CHECK_EQ(kindOf(p.files->makeFolder(p.at(deep), false)), ErrorKind::None);
        if (i % 50 == 0) p.put(deep + "/f", "x");
        deep += "/d";
    }
    ::rlimit before{};
    ::getrlimit(RLIMIT_NOFILE, &before);
    ::rlimit few = before;
    few.rlim_cur = 100;
    ::setrlimit(RLIMIT_NOFILE, &few);
    CHECK_EQ(kindOf(p.files->removeTree(p.at("t"))), ErrorKind::None);
    ::setrlimit(RLIMIT_NOFILE, &before);
    CHECK(p.names().empty());
}

TEST(readersSeeWholeFiles) {
    const Place p("whole");
    const std::string a(200000, 'a'), b(100000, 'b');
    p.put("f", a);
    std::atomic<bool> stop = false;
    std::thread writer([&] { for (int i = 0; i < 300; ++i) p.put("f", i % 2 ? a : b); stop = true; });
    int torn = 0;
    while (!stop) { const std::string t = p.text("f"); torn += t != a && t != b; }
    writer.join();
    CHECK_EQ(torn, 0);
}

TEST(oneOfManyMakesTheFile) {
    const Place p("race");
    std::atomic<int> made = 0;
    std::vector<std::thread> threads;
    for (int i = 0; i < 8; ++i) threads.emplace_back([&, i] {
        for (int n = 0; n < 50; ++n) made += p.put(std::to_string(n), std::to_string(i), {.createNew = true}) == ErrorKind::None;
    });
    for (std::thread& t : threads) t.join();
    CHECK_EQ(made.load(), 50);
    CHECK_EQ(p.names().size(), 50u);
}
