#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace std::chrono_literals;

TEST(clockKeepsItsThreeTimesApart) {
    ManualClock c(WallTime(10s));
    const MonoTime awake = c.awake(), continuous = c.continuous();
    c.advance(5ms);
    CHECK(c.wall() == WallTime(10005ms));
    CHECK(c.awake() - awake == 5ms);
    CHECK(c.continuous() - continuous == 5ms);
    c.sleep(1h);
    CHECK(c.wall() == WallTime(10005ms + 1h));
    CHECK(c.awake() - awake == 5ms);
    CHECK(c.continuous() - continuous == 5ms + 1h);
    c.setWall(WallTime(0s));
    CHECK(c.wall() == WallTime(0s));
    CHECK(c.awake() - awake == 5ms);
}

TEST(mainTasksAreNeverInline) {
    ManualExecutor x;
    std::string seen;
    x.postMain([&] { seen += '1'; x.postMain([&] { seen += '3'; }); seen += '2'; });
    CHECK(seen.empty());
    x.runMain();
    CHECK_EQ(seen, "123");
    bool worker = false;
    x.post(Priority::Utility, [&] { worker = !x.onMain(); x.postMain([&] { CHECK(x.onMain()); seen += '4'; }); });
    x.runMain();
    CHECK(!worker);
    x.runAll();
    CHECK(worker);
    CHECK_EQ(seen, "1234");
}

TEST(timersFireInTheirOrder) {
    ManualExecutor x;
    std::string seen;
    const TimerToken c = x.after(30ms, [&] { seen += 'c'; });
    const TimerToken a = x.after(10ms, [&] { seen += 'a'; });
    const TimerToken b = x.after(10ms, [&] { seen += 'b'; });
    TimerToken inner;
    const TimerToken n = x.after(20ms, [&] { inner = x.after(5ms, [&] { seen += 'n'; }); });
    const TimerToken w = x.atWall(x.clock().wall() + 15ms, [&] { seen += 'w'; });
    x.advance(9ms);
    CHECK_EQ(seen, "");
    const MonoTime before = x.clock().awake();
    x.advance(100ms);
    CHECK_EQ(seen, "abwnc");
    CHECK(x.clock().awake() - before == 100ms);
}

TEST(taskSeesTheTimeItIsDue) {
    ManualExecutor x;
    const MonoTime start = x.clock().awake();
    std::vector<MonoTime> at;
    TimerToken t = x.every(20ms, 5ms, [&] { at.push_back(x.clock().awake() - start); if (at.size() == 3) t.reset(); });
    x.advance(1s);
    CHECK(at == std::vector<MonoTime>{20ms, 40ms, 60ms});
}

TEST(repeatedTimerSkipsWhatItMissed) {
    ManualExecutor x;
    int ran = 0;
    const TimerToken t = x.every(10ms, 0ms, [&] { ++ran; });
    x.clock().advance(35ms);                                       // main was busy: nobody turned it
    x.advance(0ms);
    CHECK_EQ(ran, 1);
    x.advance(5ms);
    CHECK_EQ(ran, 2);
}

TEST(sleepMovesOnlyWallTimers) {
    ManualExecutor x;
    std::string seen;
    const TimerToken a = x.after(1min, [&] { seen += 'a'; });
    const TimerToken w = x.atWall(x.clock().wall() + 1h, [&] { seen += 'w'; });
    x.sleep(2h);
    CHECK_EQ(seen, "w");
    x.advance(1min);
    CHECK_EQ(seen, "wa");
}

TEST(wallTimerFollowsASetClock) {
    ManualExecutor x;
    int ran = 0;
    const WallTime start = x.clock().wall();
    const TimerToken w = x.atWall(start + 1h, [&] { ++ran; });
    x.clock().setWall(start - 1h);
    x.advance(1h);
    CHECK_EQ(ran, 0);
    x.clock().setWall(start + 1h);
    x.advance(0ms);
    CHECK_EQ(ran, 1);
    const TimerToken never = x.atWall(WallTime::max(), [&] { ++ran; }), ages = x.atWall(WallTime::min(), [&] { ++ran; });
    x.advance(1h);
    CHECK_EQ(ran, 2);
}

TEST(trackingHoldsBackWaitingTimers) {
    ManualExecutor x;
    std::string seen;
    const TimerToken f = x.after(1ms, [&] { seen += 'f'; });
    const TimerToken w = x.after(1ms, [&] { seen += 'w'; }, WhileTracking::Wait);
    const TimerToken e = x.every(10ms, 0ms, [&] { seen += 'e'; }, WhileTracking::Wait);
    x.setTracking(true);
    x.advance(35ms);
    CHECK_EQ(seen, "f");
    x.setTracking(false);
    x.advance(0ms);
    CHECK_EQ(seen, "fwe");
    x.advance(5ms);
    CHECK_EQ(seen, "fwee");
}

TEST(cancelledTimerIsGone) {
    ManualExecutor x;
    const auto held = std::make_shared<int>(0);
    TimerToken t = x.after(1ms, [held] { CHECK(false); });
    x.postMain([&] { t.reset(); });
    x.advance(1ms);
    CHECK_EQ(held.use_count(), 1);
}

TEST(parallelForInOrder) {
    ManualExecutor x;
    std::vector<std::size_t> seen;
    x.parallelFor(3, [&](std::size_t i) { seen.push_back(i); });
    CHECK(seen == std::vector<std::size_t>{0, 1, 2});
}

namespace {
ByteView view(std::string_view s) { return {reinterpret_cast<const std::uint8_t*>(s.data()), s.size()}; }
std::string string(const Result<Bytes>& b) { return b ? std::string(b.value().begin(), b.value().end()) : "error"; }
template <class T> ErrorKind kind(const Result<T>& r) { return r ? ErrorKind::None : r.error().kind; }
}

TEST(filesReadAndWrite) {
    const auto clock = std::make_shared<ManualClock>(WallTime(100s));
    MemoryFiles f(clock);
    CHECK_EQ(kind(f.write("/a/b.txt", view("x"))), ErrorKind::NotFound);
    CHECK_EQ(kind(f.makeFolder("/a/c", false)), ErrorKind::NotFound);
    CHECK(f.makeFolder("/a/c", true));
    CHECK(f.makeFolder("/a/c", true));
    CHECK_EQ(kind(f.makeFolder("/a/c", false)), ErrorKind::Exists);
    CHECK(f.write("/a/b.txt", view("hello")));
    CHECK_EQ(string(f.read("/a//./c/../b.txt")), "hello");
    CHECK_EQ(kind(f.read("/a/b.txt", 4)), ErrorKind::TooLarge);
    CHECK_EQ(string(f.readRange("/a/b.txt", 1, 3)), "ell");
    CHECK_EQ(string(f.readRange("/a/b.txt", 4, 30)), "o");
    CHECK_EQ(string(f.readRange("/a/b.txt", 9, 1)), "");
    CHECK(f.append("/a/b.txt", view("!")));
    CHECK(f.append("/a/new.txt", view("n")));
    CHECK(f.writeAt("/a/b.txt", 1, view("a")));
    CHECK_EQ(kind(f.writeAt("/a/none", 0, view("a"))), ErrorKind::NotFound);
    CHECK_EQ(f.textAt("/a/b.txt").value_or(""), "hallo!");
    CHECK_EQ(kind(f.write("/a/b.txt", view("x"), {.createNew = true})), ErrorKind::Exists);
    clock->advance(5s);
    CHECK(f.write("/a/b.txt", view("xy"), {.privateToUser = true}));
    CHECK(f.isPrivate("/a/b.txt"));
    CHECK(f.stat("/a/b.txt").value().modified == WallTime(105s));
    CHECK_EQ(f.stat("/a/b.txt").value().size, 2);
    CHECK(f.write("/a/b.txt", view("xy"), {.modified = WallTime(7s)}));
    CHECK(f.stat("/a/b.txt").value().modified == WallTime(7s));
    CHECK_EQ(kind(f.write("/a/c", view("x"))), ErrorKind::Failed);
    CHECK_EQ(kind(f.read("/a/c")), ErrorKind::Failed);
}

TEST(filesMoveAndGo) {
    MemoryFiles f;
    f.addFile("/m/one/1.txt", "1");
    f.addFile("/m/one/sub/2.txt", "2");
    f.addFile("/m/onetwo.txt", "3");
    CHECK_EQ(kind(f.remove("/m/one")), ErrorKind::Failed);
    CHECK_EQ(kind(f.rename("/m/one", "/m/one/sub/in", false)), ErrorKind::Failed);
    CHECK(f.rename("/m/one", "/m/two", false));
    CHECK_EQ(f.textAt("/m/two/sub/2.txt").value_or(""), "2");
    CHECK(!f.exists("/m/one"));
    CHECK(f.exists("/m/onetwo.txt"));
    CHECK_EQ(kind(f.rename("/m/onetwo.txt", "/m/two/1.txt", false)), ErrorKind::Exists);
    CHECK(f.rename("/m/onetwo.txt", "/m/two/1.txt", true));
    CHECK_EQ(f.textAt("/m/two/1.txt").value_or(""), "3");
    CHECK(f.copy("/m/two", "/m/copy"));
    CHECK_EQ(kind(f.copy("/m/two", "/m/copy")), ErrorKind::Exists);
    CHECK_EQ(f.list("/m").value().size(), 2);
    CHECK_EQ(f.list("/m/copy").value().size(), 2);
    CHECK(f.removeTree("/m/two"));
    CHECK(f.remove("/m/copy/1.txt"));
    CHECK_EQ(kind(f.remove("/m/copy/1.txt")), ErrorKind::NotFound);
    CHECK(f.paths() == std::vector<std::string>{"/m", "/m/copy", "/m/copy/sub", "/m/copy/sub/2.txt"});
}

TEST(filesWithWindowsPaths) {
    MemoryFiles f(nullptr, path::Style::Windows);
    f.addFile("C:\\Music\\a.txt", "a");
    f.addFile("/posix/b.txt", "b");
    CHECK_EQ(string(f.read("C:/Music/x/..\\a.txt")), "a");
    CHECK_EQ(string(f.read("\\posix\\b.txt")), "b");
    CHECK_EQ(f.realPath("C:/Music").value(), "C:\\Music");
    CHECK_EQ(f.realPath("C:\\").value(), "C:\\");
    CHECK_EQ(f.realPath("/posix\\b.txt").value(), "/posix/b.txt");
    CHECK_EQ(kind(f.removeTree("C:\\")), ErrorKind::Denied);
    f.addLink("C:\\link", "C:\\Music");
    CHECK_EQ(string(f.read("C:\\link\\a.txt")), "a");
    f.addFile("\\\\server\\share\\c.txt", "c");
    CHECK_EQ(string(f.read("//server/share/c.txt")), "c");
    CHECK(f.paths() == std::vector<std::string>{"C:\\", "C:\\Music", "C:\\Music\\a.txt", "C:\\link", "/posix", "/posix/b.txt", "/server", "/server/share", "/server/share/c.txt"});

    MemoryFiles posix(nullptr, path::Style::Posix);
    posix.addFile("/a\\b", "one name");
    CHECK_EQ(posix.list("/").value().at(0).name, "a\\b");
}

TEST(filesRememberHowTheyWereWritten) {
    MemoryFiles f;
    f.addFile("/a", "1");
    CHECK(!f.wasFlushed("/a"));
    CHECK(f.write("/a", view("2"), {.flush = true}));
    CHECK(f.wasFlushed("/a"));
    CHECK(f.rename("/a", "/b", false));
    CHECK(f.wasFlushed("/b"));
    CHECK(f.append("/b", view("3")));
    CHECK(!f.wasFlushed("/b") && !f.wasFlushed("/none"));
    CHECK(!f.isExecutable("/b"));
    f.setExecutable("/b");
    CHECK(f.isExecutable("/b"));
}

TEST(calendarKeepsItsDistance) {
    const FixedCalendar c(2h);
    const WallTime late = fromUtc({{2024, 2, 29}, 23, 30, 0});
    CHECK((c.local(late).date == Date{2024, 3, 1}));
    CHECK_EQ(c.local(late).hour, 1);
    CHECK(c.startOfDay({2024, 3, 1}) == fromUtc({{2024, 2, 29}, 22, 0, 0}));
    CHECK_EQ(c.displayDate(late), "2024-03-01");
}

TEST(filesFollowLinks) {
    MemoryFiles f;
    f.addFile("/real/a.txt", "a");
    f.addLink("/link", "/real");
    f.addLink("/real/b.txt", "a.txt");
    f.addLink("/loop", "/loop");
    CHECK_EQ(string(f.read("/link/b.txt")), "a");
    CHECK_EQ(f.realPath("/link/b.txt").value(), "/real/a.txt");
    CHECK_EQ(f.linkTarget("/link/b.txt").value(), "a.txt");
    CHECK_EQ(f.stat("/link").value().type, FileInfo::Type::Folder);
    CHECK_EQ(f.stat("/link", false).value().type, FileInfo::Type::Link);
    CHECK_EQ(kind(f.read("/loop")), ErrorKind::Failed);
    CHECK(f.removeTree("/link"));                                  // the link, not what it leads to
    CHECK(f.exists("/real/a.txt"));
}

TEST(filesFailWhenTold) {
    MemoryFiles f;
    f.addFile("/share/a", "1");
    f.failCall(2, {ErrorKind::NoSpace, 28, "full"});
    CHECK(f.write("/share/a", view("2")));
    CHECK_EQ(kind(f.write("/share/a", view("3"))), ErrorKind::NoSpace);
    CHECK_EQ(f.textAt("/share/a").value_or(""), "2");
    CHECK(f.write("/share/a", view("4")));
    CHECK_EQ(f.calls(), 3);

    f.setUnreachable("/share", true);
    CHECK_EQ(kind(f.read("/share/a")), ErrorKind::Unreachable);
    CHECK_EQ(kind(f.stat("/share/none")), ErrorKind::Unreachable);
    CHECK_EQ(kind(f.stat("/shared")), ErrorKind::NotFound);
    f.addLink("/way", "/share");
    CHECK_EQ(kind(f.read("/way/a")), ErrorKind::Unreachable);
    f.setUnreachable("/share", false);
    CHECK_EQ(string(f.read("/share/a")), "4");

    f.setFreeSpace(3);
    CHECK_EQ(kind(f.write("/share/a", view("1234"))), ErrorKind::NoSpace);
    f.setInfo("/share/a", [](FileInfo& i) { i.readOnly = true; });
    CHECK_EQ(kind(f.write("/share/a", view("1"))), ErrorKind::Denied);
    CHECK_EQ(kind(f.append("/share/a", view("1"))), ErrorKind::Denied);
}

TEST(httpAnswersWhenDelivered) {
    FakeHttp http([](const HttpRequest& r) -> Result<HttpResponse> {
        if (r.url == "bad") return Error{ErrorKind::Timeout};
        return FakeHttp::text(200, r.url);
    });
    std::vector<std::string> seen;
    const auto done = [&](Result<HttpResponse> r) { seen.push_back(r ? string(r.value().body) : r.error().kind == ErrorKind::Cancelled ? "cancelled" : "error"); };
    const CancelToken cancel;
    http.send({.url = "one"}, {}, done);
    http.send({.url = "two"}, cancel, done);
    http.send({.url = "bad"}, {}, done);
    http.send({.url = "three"}, {}, done);
    CHECK(seen.empty());
    cancel.cancel();
    CHECK(http.deliver(3));
    http.deliverAll();
    CHECK(seen == std::vector<std::string>{"three", "one", "cancelled", "error"});
    CHECK_EQ(http.requests().size(), 4);
    CHECK(!http.deliver());
    CHECK_EQ(kind(http.sendAndWait({.url = "long", .maxBytes = 3}, {})), ErrorKind::TooLarge);
    CHECK_EQ(kind(http.sendAndWait({.url = "x"}, [] { return true; })), ErrorKind::Cancelled);
    std::string got;
    const auto r = http.sendAndWait({.url = "sunk", .sink = [&](ByteView b) { got.assign(b.begin(), b.end()); return true; }}, {});
    CHECK_EQ(got, "sunk");
    CHECK(r.value().body.empty());
    CHECK_EQ(r.value().finalUrl, "sunk");
}

TEST(processesDoWhatTheTestSays) {
    FakeProcesses p;
    p.install("ffmpeg", "/opt/ffmpeg");
    CHECK_EQ(p.findProgram("ffmpeg").value_or(""), "/opt/ffmpeg");
    CHECK(!p.findProgram("other"));
    p.failStart({ErrorKind::NotFound});
    CHECK_EQ(kind(p.start({}, nullptr)), ErrorKind::NotFound);
    std::vector<std::string> lines;
    std::optional<ProcessResult> result;
    const auto running = p.start({.program = "x", .maxOutput = 5, .onLine = [&](std::string_view l) { lines.emplace_back(l); }}, [&](ProcessResult r) { result = std::move(r); });
    CHECK(running);
    const auto x = p.started().at(0);
    x->print("abc");
    x->print("def");
    CHECK(p.isAlive(running.value()->id()));
    running.value()->terminateTree();
    CHECK(x->terminated());
    CHECK(!result);
    x->finish({.exitCode = 3});
    CHECK_EQ(result->exitCode, 3);
    CHECK_EQ(result->output, "abc\nd");
    CHECK(result->truncated);
    CHECK_EQ(lines.size(), 2);
    CHECK(!p.isAlive(running.value()->id()));
}

TEST(fixedTextIsCountedInCharacters) {
    FixedTextMeasurer m(10, 20);
    CHECK_EQ(m.measure("a\u010d\U0001F3B5", {}).width, 30);
    CHECK_EQ(m.span("a\u010dbc", {}, 1, 4).x, 10);
    CHECK_EQ(m.span("a\u010dbc", {}, 1, 4).width, 20);
    CHECK_EQ(m.truncated("abcd", {}, 40), "abcd");
    CHECK_EQ(m.truncated("a\u010dcde", {}, 35), "a\u010d\u2026");
    CHECK_EQ(m.truncated("abcd", {}, 5), "\u2026");
    CHECK_EQ(m.truncated("ab\ncdef", {}, 25), "ab");
    CHECK_EQ(m.wrappedHeight("abcdef", {}, 25, 0), 60);
    CHECK_EQ(m.wrappedHeight("abcdef", {}, 25, 2), 40);
    CHECK_EQ(m.wrappedHeight("a\n\nb", {}, 25, 0), 60);
}
