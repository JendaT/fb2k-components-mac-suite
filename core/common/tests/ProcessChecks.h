#pragma once
#include "common/Process.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>
// What every Processes has to do. The test starts itself as the other program. A test that includes this defines:
std::shared_ptr<jl::Processes> newProcesses();
std::vector<std::string> ownArguments();                           // this process's, the program first, as the system tells them; called before main
std::string ownProgram();
void setUpChild();                                                 // output without changes to line ends
[[noreturn]] void endChild(int code);                              // at once
std::optional<std::string> variable(const std::string& name);
std::string currentFolder();
std::string otherFolder();                                         // one that exists, spelled as currentFolder would
void ignoreAsking();                                               // from here on only a kill ends this process
std::uint64_t startInSameTree(const std::vector<std::string>& arguments);   // this program again, by the system's own call; its pid
bool runs(std::uint64_t pid);
std::string leaveOneOpen();                                        // opens a file in the way that children would get it, and names it
bool isOpen(const std::string& name);                              // in the child: whether it got that
extern const bool canAsk;                                          // whether a program is asked to end before it is killed, here
extern const bool canRefuse;                                       // whether a program can ignore that. Under Wine Ctrl+Break ends it even so

namespace {
using namespace std::chrono_literals;
using jl::ErrorKind;
using jl::ProcessResult;
using jl::ProcessSpec;
constexpr auto kLong = 30s;                                        // the machine may be busy

struct Child {
    Child() {
        const std::vector<std::string> a = ownArguments();
        if (a.size() < 3 || a[1] != "--child") return;
        setUpChild();
        const std::string& what = a[2];
        const auto number = [&](std::size_t i) { return static_cast<int>(jl::num::parseInt(a[i]).value_or(0)); };
        int code = 0;
        if (what == "args") for (std::size_t i = 3; i < a.size(); ++i) std::printf("[%s]", a[i].c_str());
        else if (what == "env") std::printf("%s", variable(a[3]).value_or("(none)").c_str());
        else if (what == "folder") std::printf("%s", currentFolder().c_str());
        else if (what == "exit") code = number(3);
        else if (what == "flood") { const std::string block(1000, 'x'); for (int i = 0; i < number(3); ++i) { std::fwrite(block.data(), 1, 1000, stdout); std::fwrite(block.data(), 1, 1000, stderr); } }
        else if (what == "lines") { std::printf("one\r\ntwo\n\nlast"); std::fprintf(stderr, "not a line\n"); }
        else if (what == "input") std::printf("%d", std::fgetc(stdin));
        else if (what == "open") std::printf("%d", isOpen(a[3]) ? 1 : 0);
        else if (what == "wait" || what == "stubborn") { if (what == "stubborn") ignoreAsking(); std::printf("ready\n"); std::fflush(stdout); std::this_thread::sleep_for(120s); }
        else if (what == "parent" || what == "leaver") {
            std::printf("%llu\n", static_cast<unsigned long long>(startInSameTree({"--child", "wait"})));
            std::fflush(stdout);
            if (what == "parent") std::this_thread::sleep_for(120s);
        }
        else if (what == "quitter") {                              // as foobar2000 quits: right after the services have gone
            auto p = newProcesses();
            std::mutex mutex;
            std::condition_variable changed;
            bool isReady = false;
            ProcessSpec spec{.program = ownProgram(), .arguments = {"--child", "stubborn"}, .killAfter = 100s};
            spec.onLine = [&](std::string_view) { const std::lock_guard l(mutex); isReady = true; changed.notify_all(); };
            const auto inner = p->start(std::move(spec), {});
            if (!inner) endChild(1);
            { std::unique_lock l(mutex); changed.wait_for(l, 30s, [&] { return isReady; }); }
            std::printf("%llu\n", static_cast<unsigned long long>(inner.value()->id().pid));
            std::fflush(stdout);
            p = nullptr;
            endChild(code);
        }
        std::fflush(stdout);
        std::fflush(stderr);
        endChild(code);
    }
};
const Child child;

struct Running {
    std::mutex mutex;
    std::condition_variable changed;
    std::vector<std::string> lines;
    std::optional<ProcessResult> result;
    int calls = 0;
    std::thread::id caller = std::this_thread::get_id();
    std::shared_ptr<jl::RunningProcess> process;
    ErrorKind error = ErrorKind::None;

    template <class F> bool until(F f) { std::unique_lock l(mutex); return changed.wait_for(l, kLong, [&] { return f(); }); }
    ProcessResult wait() { CHECK(until([&] { return result.has_value(); })); const std::lock_guard l(mutex); return result.value_or(ProcessResult{-99}); }
    std::string firstLine() { CHECK(until([&] { return !lines.empty(); })); const std::lock_guard l(mutex); return lines.empty() ? "" : lines.front(); }
};
std::shared_ptr<Running> start(jl::Processes& p, std::vector<std::string> arguments, ProcessSpec spec = {}, bool lines = false) {
    const auto r = std::make_shared<Running>();
    if (spec.program.empty()) spec.program = ownProgram();
    arguments.insert(arguments.begin(), "--child");
    spec.arguments = std::move(arguments);
    if (lines) spec.onLine = [r](std::string_view l) { const std::lock_guard g(r->mutex); CHECK(!r->result); r->lines.emplace_back(l); r->changed.notify_all(); };
    auto started = p.start(std::move(spec), [r](ProcessResult result) {
        const std::lock_guard g(r->mutex);
        ++r->calls;
        CHECK(std::this_thread::get_id() != r->caller);
        r->result = std::move(result);
        r->changed.notify_all();
    });
    if (started) r->process = started.value(); else r->error = started.error().kind;
    return r;
}
bool gone(std::uint64_t pid) {
    for (const auto end = std::chrono::steady_clock::now() + kLong; std::chrono::steady_clock::now() < end; std::this_thread::sleep_for(5ms)) if (!runs(pid)) return true;
    return false;
}
}

TEST(argumentsArriveAsTheyAre) {
    const auto p = newProcesses();
    const std::vector<std::string> given{"plain", "", "two words", "a\"b", "\\", "ends \\", "\\\"", "C:\\dir\\", "%PATH%", "$HOME", "`ls`", "a&b|c>d<e^f", "*", "~", "'single'", "tab\there", "new\nline", "--x=\"y z\"", "Žluťoučký 日本語 🎵", ";", "(x)"};
    std::vector<std::string> arguments{"args"};
    std::string expected;
    for (const std::string& g : given) { arguments.push_back(g); expected += '[' + g + ']'; }
    const auto r = start(*p, arguments)->wait();
    CHECK_EQ(r.output, expected);
    CHECK_EQ(r.exitCode, 0);
    CHECK(!r.signalled && !r.timedOut && !r.cancelled && !r.truncated);
}

TEST(exitCodeInputEnvironmentAndFolder) {
    const auto p = newProcesses();
    CHECK_EQ(start(*p, {"exit", "7"})->wait().exitCode, 7);
    CHECK_EQ(start(*p, {"input"})->wait().output, "-1");           // at its end at once
    CHECK_EQ(start(*p, {"env", "JL_TEST"}, {.environment = {{"JL_TEST", "a=b c"}}})->wait().output, "a=b c");
    CHECK_EQ(start(*p, {"env", "JL_TEST"}, {.environment = {{"JL_TEST", "1"}, {"JL_TEST", "2"}}})->wait().output, "2");
    CHECK_EQ(start(*p, {"env", "JL_TEST"})->wait().output, "(none)");
    CHECK_EQ(start(*p, {"env", "PATH"}, {.environment = {{"PATH", "/only"}}})->wait().output, "/only");
    CHECK(start(*p, {"env", "PATH"})->wait().output.size() > 6);
    CHECK_EQ(start(*p, {"folder"}, {.workingFolder = otherFolder()})->wait().output, otherFolder());
}

TEST(noOpenFileIsPassedOn) {
    const auto p = newProcesses();
    const std::string name = leaveOneOpen();
    CHECK(isOpen(name));
    CHECK_EQ(start(*p, {"open", name})->wait().output, "0");
}

TEST(outputIsLimited) {
    const auto p = newProcesses();
    const auto all = start(*p, {"flood", "3000"})->wait();
    CHECK_EQ(all.output.size(), 3'000'000u);
    CHECK_EQ(all.errors.size(), 3'000'000u);
    CHECK(!all.truncated);
    const auto some = start(*p, {"flood", "3000"}, {.maxOutput = 1234})->wait();
    CHECK_EQ(some.output.size(), 1234u);
    CHECK_EQ(some.errors.size(), 1234u);
    CHECK(some.truncated);
    CHECK_EQ(some.exitCode, 0);
}

TEST(linesComeOneByOne) {
    const auto p = newProcesses();
    const auto r = start(*p, {"lines"}, {}, true);
    CHECK_EQ(r->wait().errors, "not a line\n");
    CHECK((r->lines == std::vector<std::string>{"one", "two", "", "last"}));
}

TEST(whatCannotStart) {
    const auto p = newProcesses();
    CHECK_EQ(start(*p, {}, {.program = ownProgram() + "-none"})->error, ErrorKind::NotFound);
    CHECK_EQ(start(*p, {}, {.program = "ls"})->error, ErrorKind::Malformed);
    CHECK_EQ(start(*p, {}, {.workingFolder = otherFolder() + "none"})->error == ErrorKind::None, false);
    CHECK_EQ(start(*p, {std::string("a\0b", 3)})->error, ErrorKind::Malformed);
}

TEST(stoppingIt) {
    const auto p = newProcesses();
    const auto r = start(*p, {"wait"}, {}, true);
    CHECK_EQ(r->firstLine(), "ready");
    CHECK(p->isAlive(r->process->id()));
    jl::ProcessId other = r->process->id();
    ++other.startTime;
    CHECK(!p->isAlive(other));
    r->process->terminateTree();
    const auto result = r->wait();
    CHECK(result.cancelled && result.signalled && !result.timedOut);
    CHECK(!p->isAlive(r->process->id()));
    r->process->terminateTree();                                   // nothing any more
    std::this_thread::sleep_for(20ms);
    CHECK_EQ(r->calls, 1);
}

TEST(askingBeforeKilling) {
    const auto p = newProcesses();
    // Asked, it ends by itself long before it would be killed.
    const auto polite = start(*p, {"wait"}, {.killAfter = 100s}, true);
    polite->firstLine();
    if (canAsk) {
        polite->process->terminateTree();
        CHECK(polite->wait().cancelled);
    } else {
        std::printf("programs can't be asked here: not checked\n");
    }
    if (!canRefuse) { std::printf("programs can't refuse here: not checked\n"); return; }
    const auto stubborn = start(*p, {"stubborn"}, {.killAfter = 200ms}, true);
    stubborn->firstLine();
    const auto before = std::chrono::steady_clock::now();
    stubborn->process->terminateTree();
    const auto r = stubborn->wait();
    CHECK(r.cancelled && r.signalled);
    CHECK(std::chrono::steady_clock::now() - before >= 190ms);
}

TEST(timeLimit) {
    const auto p = newProcesses();
    const auto r = start(*p, {"wait"}, {.timeLimit = 300ms})->wait();
    CHECK(r.timedOut && !r.cancelled);
    const auto fast = start(*p, {"exit", "3"}, {.timeLimit = 100s})->wait();
    CHECK(!fast.timedOut && fast.exitCode == 3);
    for (const jl::Millis longest : {jl::Millis::max(), jl::Millis(std::chrono::hours(24 * 365 * 300))}) {
        const auto endless = start(*p, {"exit", "3"}, {.timeLimit = longest})->wait();
        CHECK(!endless.timedOut && endless.exitCode == 3);
    }
}

TEST(theLongestGrace) {
    if (!canRefuse) { std::printf("programs can't refuse here: not checked\n"); return; }
    auto p = newProcesses();
    const auto r = start(*p, {"stubborn"}, {.killAfter = jl::Millis::max()}, true);
    r->firstLine();
    r->process->terminateTree();
    std::this_thread::sleep_for(200ms);
    CHECK(runs(r->process->id().pid));
    p = nullptr;
    CHECK(r->wait().cancelled);
}

TEST(theWholeTreeEnds) {
    const auto p = newProcesses();
    const auto r = start(*p, {"parent"}, {}, true);
    const std::uint64_t inner = jl::num::parseUInt(r->firstLine()).value_or(0);
    CHECK(inner != 0 && runs(inner));
    r->process->terminateTree();
    CHECK(r->wait().cancelled);
    CHECK(gone(inner));
}

TEST(nothingIsLeftBehind) {                                        // the program ends, what it started would run on and hold the output open
    const auto p = newProcesses();
    const auto r = start(*p, {"leaver"}, {}, true);
    const std::uint64_t inner = jl::num::parseUInt(r->firstLine()).value_or(0);
    const auto result = r->wait();
    CHECK(!result.cancelled && !result.signalled && result.exitCode == 0);
    CHECK(inner != 0 && gone(inner));
}

TEST(destroyingEndsAll) {
    auto p = newProcesses();
    const auto a = start(*p, {"wait"}, {}, true), b = start(*p, {"wait"}, {}, true);
    a->firstLine();
    b->firstLine();
    p = nullptr;
    CHECK(a->wait().cancelled && b->wait().cancelled);
}

TEST(destroyingDoesNotWaitForTheGrace) {
    auto p = newProcesses();
    const auto r = start(*p, {"stubborn"}, {.killAfter = 100s}, true);
    r->firstLine();
    p = nullptr;
    const auto result = r->wait();
    CHECK(result.cancelled && result.signalled);
}

TEST(nothingOutlivesUs) {
    const auto p = newProcesses();
    for (int i = 0; i < 20; ++i) {
        const auto quitter = start(*p, {"quitter"}, {}, true);
        const std::uint64_t inner = jl::num::parseUInt(quitter->firstLine()).value_or(0);
        CHECK_EQ(quitter->wait().exitCode, 0);
        const bool ended = inner != 0 && gone(inner);
        CHECK(ended);
        if (!ended) return;
    }
}

TEST(droppingTheHandleDoesNot) {
    const auto p = newProcesses();
    const auto r = start(*p, {"lines"});
    r->process = nullptr;
    CHECK_EQ(r->wait().exitCode, 0);
}

TEST(manyAtOnce) {
    const auto p = newProcesses();
    std::vector<std::shared_ptr<Running>> all;
    for (int i = 0; i < 12; ++i) all.push_back(start(*p, {"exit", std::to_string(i)}));
    for (int i = 0; i < 12; ++i) CHECK_EQ(all[static_cast<std::size_t>(i)]->wait().exitCode, i);
}
