#import <Foundation/Foundation.h>
#include "Bridge.h"
#include "Services.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <condition_variable>
#include <mutex>

using jl::ns, jl::str;

// Paths and arguments of decomposing() against what Foundation makes of the same texts.
static const std::vector<std::string>& names() {
    static const std::vector<std::string> all = {"Bj\u00f6rk Caf\u00e9", "e\u0301", "\uac00\ub098", "\u212b \u2126 \uf900", "\u0344",
                                                 "\u01d5 \U0001d15e \U0001f3b5", "plain", "a=b \"c\""};
    return all;
}

struct TemporaryFolder {
    const std::string path = str([NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-decomposing-" stringByAppendingString:NSUUID.UUID.UUIDString]]);
    TemporaryFolder() { CHECK([NSFileManager.defaultManager createDirectoryAtPath:ns(path) withIntermediateDirectories:NO attributes:nil error:nil]); }
    ~TemporaryFolder() { [NSFileManager.defaultManager removeItemAtPath:ns(path) error:nil]; }
    std::string at(const std::string& name) const { return path + "/" + name; }
};
static std::vector<std::string> listed(const std::string& folder) {
    std::vector<std::string> out;
    const auto list = jl::makeFiles()->list(folder);
    CHECK(list);
    if (list) for (const jl::FolderEntry& e : list.value()) out.push_back(e.name);
    std::ranges::sort(out);
    return out;
}
static jl::ByteView bytes(std::string_view s) { return {reinterpret_cast<const std::uint8_t*>(s.data()), s.size()}; }

TEST(newNames) {
    const TemporaryFolder theirs, ours, plain;
    const auto files = jl::decomposing(jl::makeFiles());
    for (const std::string& name : names()) {
        NSString* const folder = [ns(theirs.path) stringByAppendingPathComponent:ns(name)];
        CHECK([NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:NO attributes:nil error:nil]);
        CHECK([@"x" writeToURL:[NSURL fileURLWithPath:[folder stringByAppendingString:@".yaml"]] atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        CHECK(files->makeFolder(ours.at(name), true));
        CHECK(files->write(ours.at(name + ".yaml"), bytes("x")));
        CHECK(jl::makeFiles()->makeFolder(plain.at(name), true));
        CHECK(jl::makeFiles()->write(plain.at(name + ".yaml"), bytes("x")));
    }
    CHECK_EQ(listed(ours.path).size(), 2 * names().size());
    CHECK(listed(ours.path) == listed(theirs.path));
    CHECK(listed(plain.path) != listed(theirs.path));
}

// One entry for both forms, and the name that it has stays.
TEST(aFileInTheOtherForm) {
    const std::string composed = "\u00e9", apart = "e\u0301";
    for (const auto& [there, asked] : {std::pair(composed, apart), std::pair(apart, composed)}) {
        const TemporaryFolder folder;
        CHECK(jl::makeFiles()->write(folder.at(there), bytes("old")));
        const auto files = jl::decomposing(jl::makeFiles());
        CHECK(files->stat(folder.at(asked)));
        CHECK(files->write(folder.at(asked), bytes("new")));
        CHECK(listed(folder.path) == std::vector<std::string>{there});
        CHECK_EQ(str([NSString stringWithContentsOfFile:ns(folder.at(there)) encoding:NSUTF8StringEncoding error:nil]), "new");
        CHECK(files->remove(folder.at(asked)));
        CHECK(listed(folder.path).empty());
    }
}

TEST(everyCallFindsIt) {
    const TemporaryFolder folder;
    const auto files = jl::decomposing(jl::makeFiles());
    const std::string a = folder.at("\u00e9"), b = folder.at("\u00f6"), inner = a + "/\u00fc";
    const auto only = [&](const std::string& in) { const auto all = listed(in); return all.size() == 1 ? all.front() : "-"; };
    CHECK(files->makeFolder(inner, true));
    CHECK_EQ(only(folder.path), "e\u0301");
    CHECK_EQ(only(a), "u\u0308");
    CHECK(files->list(a) && files->list(a).value().size() == 1);
    int visited = 0;
    CHECK(files->visit(a, [&](const std::string&, jl::FileInfo::Type) { ++visited; return true; }));
    CHECK_EQ(visited, 1);
    CHECK(files->removeTree(a));

    CHECK(files->append(a, bytes("0123")));
    CHECK(files->writeAt(a, 1, bytes("x")));
    CHECK_EQ(files->read(a).value().size(), 4);
    CHECK_EQ(files->readRange(a, 1, 1).value().at(0), 'x');
    CHECK(files->setModified(a, jl::WallTime{}));
    CHECK(files->stat(a, false).value().modified == jl::WallTime{});
    CHECK(!files->isExecutable(a));
    CHECK(files->freeSpace(a));
    CHECK(files->realPath(a).value().ends_with("/e\u0301"));
    CHECK(files->rename(a, b, false));
    CHECK_EQ(only(folder.path), "o\u0308");
    CHECK(files->copy(b, a));
    CHECK(files->replaceFile(a, b));
    CHECK_EQ(only(folder.path), "o\u0308");
    CHECK(!files->linkTarget(b));
}

// Left as they are, for Files to answer: Foundation would raise an exception for the first.
TEST(pathsThatAreNoText) {
    const auto files = jl::decomposing(jl::makeFiles());
    CHECK(files->stat(std::string("/tmp/\u00e9\0b", 9)).error().kind == jl::ErrorKind::Malformed);
    CHECK(files->stat("").error().kind == jl::ErrorKind::Malformed);
    CHECK(files->stat("/tmp/\xff\xfe").error().kind == jl::ErrorKind::NotFound);
}

TEST(arguments) {
    std::vector<std::string> arguments = names();
    arguments.insert(arguments.end(), {"", "\ufeff\u00e9"});
    std::string longOne;
    for (int i = 0; i < 5000; ++i) longOne += "\u00e9";
    arguments.push_back(longOne);
    NSTask* const task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/echo"];
    task.arguments = ns(arguments);
    NSPipe* const pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    CHECK([task launchAndReturnError:nil]);
    NSData* const said = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    CHECK(said.length > 0);

    std::mutex mutex;
    std::condition_variable ended;
    std::optional<std::string> output;
    const auto processes = jl::decomposing(jl::makeProcesses());
    const auto started = processes->start({.program = "/bin/echo", .arguments = arguments}, [&](jl::ProcessResult result) {
        const std::lock_guard lock(mutex);
        output = result.output;
        ended.notify_all();
    });
    CHECK(started);
    if (!started) return;
    std::unique_lock lock(mutex);
    ended.wait(lock, [&] { return output.has_value(); });
    CHECK(*output == std::string(static_cast<const char*>(said.bytes), said.length));
}
