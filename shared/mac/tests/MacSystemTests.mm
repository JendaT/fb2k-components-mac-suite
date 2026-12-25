#include "Bridge.h"
#include "Services.h"
#include "common/Path.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include <unistd.h>
using namespace jl;

namespace {
struct Zone {                                                      // for this program only
    explicit Zone(NSString* name) { NSTimeZone.defaultTimeZone = [NSTimeZone timeZoneWithName:name]; }
    ~Zone() { NSTimeZone.defaultTimeZone = NSTimeZone.systemTimeZone; }
};
WallTime utc(int y, int m, int d, int h = 0, int min = 0) { return fromUtc({{y, m, d}, h, min, 0}); }

bool runUntil(const std::function<bool()>& done, double seconds = 20) {
    const CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + seconds;
    while (!done() && CFAbsoluteTimeGetCurrent() < end) @autoreleasepool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true); }
    return done();
}
struct TemporaryFolder {
    std::string path;
    TemporaryFolder() {
        std::string name = path::join(makeFolders({})->temporary(), "jl-watch-XXXXXX");
        CHECK(mkdtemp(name.data()) != nullptr);
        path = makeFiles()->realPath(name).value();
    }
    ~TemporaryFolder() { (void)makeFiles()->removeTree(path); }
};
Status put(const std::string& at) { return makeFiles()->write(at, Bytes{1}, {.atomic = false}); }
}

TEST(localTime) {
    const auto c = makeCalendar();
    {
        const Zone z(@"Europe/Prague");
        const CivilTime winter = c->local(utc(2026, 1, 1, 0, 30)), summer = c->local(utc(2026, 6, 30, 22, 30));
        CHECK((winter.date == Date{2026, 1, 1}) && winter.hour == 1 && winter.minute == 30);
        CHECK((summer.date == Date{2026, 7, 1}) && summer.hour == 0);
        CHECK(c->startOfDay({2026, 7, 1}) == utc(2026, 6, 30, 22));
        CHECK(c->startOfDay({2026, 3, 29}) == utc(2026, 3, 28, 23));   // the night the clocks change
        CHECK(c->startOfDay({2026, 3, 30}) == utc(2026, 3, 29, 22));
        CHECK(c->startOfDay({2026, 1, 32}) == c->startOfDay({2026, 2, 1}));
        const WallTime early = utc(1969, 12, 31, 23, 59) - std::chrono::microseconds(1);
        CHECK_EQ(c->local(early).second, 59);
        for (int i = 0; i < 400; ++i) {                            // as [currentCalendar startOfDayForDate:]
            const Date d = dateOfDayNumber(20000 + i);
            NSDate* noon = [NSDate dateWithTimeIntervalSince1970:unixSeconds(fromUtc({d, 11, 0, 0}))];
            CHECK_EQ(unixSeconds(c->startOfDay(d)), [NSCalendar.currentCalendar startOfDayForDate:noon].timeIntervalSince1970);
        }
    }
    {
        const Zone z(@"America/Santiago");                         // forward at midnight: the day starts at 1:00
        CHECK_EQ(c->local(c->startOfDay({2024, 9, 8})).hour, 1);
    }
    {
        const Zone z(@"Pacific/Apia");                             // 30 December 2011 never was: the next day that was
        CHECK((c->local(c->startOfDay({2011, 12, 30})).date == Date{2011, 12, 31}));
    }
}

TEST(datesAsTheUserWritesThem) {
    const std::vector<std::tuple<DateStyle, DateStyle, NSDateFormatterStyle, NSDateFormatterStyle>> styles{   // what the components show today
        {DateStyle::Medium, DateStyle::Medium, NSDateFormatterMediumStyle, NSDateFormatterMediumStyle}, {DateStyle::Medium, DateStyle::Short, NSDateFormatterMediumStyle, NSDateFormatterShortStyle},
        {DateStyle::Short, DateStyle::Short, NSDateFormatterShortStyle, NSDateFormatterShortStyle}, {DateStyle::None, DateStyle::Short, NSDateFormatterNoStyle, NSDateFormatterShortStyle}};
    for (const auto& [date, time, oldDate, oldTime] : styles) {
        const auto c = makeCalendar({date, time});
        for (NSString* zone in @[@"Europe/Prague", @"Asia/Tokyo"]) {   // one calendar, and the zone changes
            const Zone z(zone);
            NSDate* d = [NSDate dateWithTimeIntervalSince1970:unixSeconds(utc(2026, 12, 24, 18, 5))];
            CHECK_EQ(c->displayDate(utc(2026, 12, 24, 18, 5)), str([NSDateFormatter localizedStringFromDate:d dateStyle:oldDate timeStyle:oldTime]));
        }
        [NSNotificationCenter.defaultCenter postNotificationName:NSCurrentLocaleDidChangeNotification object:nil];
        CHECK(!c->displayDate(utc(2026, 1, 1)).empty());
    }
}

TEST(folders) {
    const auto f = makeFolders("/Users/someone/Library/foobar2000-v2/");
    CHECK_EQ(f->profile(), "/Users/someone/Library/foobar2000-v2");
    CHECK_EQ(f->home(), str(NSHomeDirectory()));
    CHECK_EQ(f->cache(), str(NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject));
    CHECK_EQ(f->temporary() + "/", str(NSTemporaryDirectory()));
    CHECK_EQ(f->componentResources(), path::parent(path::normalize(str(NSBundle.mainBundle.executablePath))));   // this program is in no bundle
}

TEST(volumes) {
    const auto volumes = makeVolumes();
    const std::vector<MountInfo> all = volumes->mounts();
    int starts = 0, ids = 0;
    for (const MountInfo& m : all) @autoreleasepool {
        CHECK(path::isAbsolute(m.root) && !m.name.empty() && !m.source.empty());
        if (m.root == "/") { ++starts; CHECK(!m.network && m.id); }
        if (m.network) CHECK(!m.id);
        if (m.network || !m.source.starts_with("/dev/")) continue; // a share is never asked, here neither
        NSString* id = nil;
        [[NSURL fileURLWithPath:ns(std::string_view(m.root)) isDirectory:YES] getResourceValue:&id forKey:NSURLVolumeUUIDStringKey error:nil];
        if (!id) continue;
        ++ids;
        CHECK(m.id == Uuid::parse(str(id)));
    }
    CHECK_EQ(starts, 1);
    CHECK(ids > 0);
}

TEST(watchesFolders) {
    const TemporaryFolder folder;
    CHECK(makeFiles()->makeFolder(path::join(folder.path, "inner"), false));
    const auto watchers = makeFolderWatchers(makeExecutor());
    std::vector<FolderChange> seen;
    const auto saw = [&](const std::string& name) { return std::ranges::any_of(seen, [&](const FolderChange& c) { return path::fileName(c.path) == name; }); };
    bool main = true;
    auto w = watchers->watch({folder.path + "/"}, Millis(20), 0, [&](std::vector<FolderChange> c) { main = main && NSThread.isMainThread; seen.insert(seen.end(), c.begin(), c.end()); });
    CHECK(w);
    CHECK(put(path::join(folder.path, "inner/first")));
    CHECK(runUntil([&] { return saw("first"); }));
    CHECK(main);
    std::uint64_t last = 0;
    for (const FolderChange& c : seen) {
        CHECK(path::isWithin(c.path, folder.path) && !c.path.ends_with('/') && c.sequence > 0);
        last = std::max(last, c.sequence);
    }
    // Stopped, it is silent. What happens in the meantime comes to a watcher that starts from the last sequence.
    w.value().reset();
    seen.clear();
    CHECK(put(path::join(folder.path, "second")));
    CHECK(!runUntil([&] { return !seen.empty(); }, 0.3));
    auto again = watchers->watch({folder.path}, Millis(20), last, [&](std::vector<FolderChange> c) { seen.insert(seen.end(), c.begin(), c.end()); });
    CHECK(again);
    CHECK(runUntil([&] { return saw("second"); }));
    CHECK(std::ranges::none_of(seen, &FolderChange::rescan));
}

TEST(aWatcherMayEndInItsCallback) {
    const TemporaryFolder folder;
    std::unique_ptr<FolderWatcher> w;
    int calls = 0;
    w = std::move(makeFolderWatchers(makeExecutor())->watch({folder.path}, Millis(0), 0, [&](std::vector<FolderChange>) { ++calls; w.reset(); }).value());
    CHECK(put(path::join(folder.path, "a")));
    CHECK(runUntil([&] { return calls > 0; }));
    CHECK(put(path::join(folder.path, "b")));
    runUntil([] { return false; }, 0.3);
    CHECK_EQ(calls, 1);
}

TEST(whatCannotBeWatched) {
    const auto watchers = makeFolderWatchers(makeExecutor());
    for (const std::string& bad : {std::string("relative"), std::string(), std::string("/a\xFF"), std::string("/a\0b", 4)}) {
        const auto w = watchers->watch({"/", bad}, Millis(100), 0, [](std::vector<FolderChange>) {});
        CHECK(!w && w.error().kind == ErrorKind::Malformed);
    }
    CHECK(watchers->watch({}, Millis(100), 0, nullptr));
}

TEST(reachability) {
    const auto executor = std::make_shared<ManualExecutor>();
    std::function<void(bool)> network;
    int started = 0, stopped = 0, told = 0;
    {
        const auto r = makeReachability(executor, [&](std::function<void(bool)> changed) { ++started; network = std::move(changed); return TimerToken([&] { ++stopped; }); });
        CHECK_EQ(started, 0);                                      // not before somebody asks
        CHECK(r->online());                                        // unknown counts as there
        TimerToken token = r->onChange([&] { ++told; });
        CHECK_EQ(started, 1);
        network(true);
        executor->runMain();
        CHECK_EQ(told, 0);
        network(false);
        CHECK(!r->online());
        CHECK_EQ(told, 0);                                         // on the main thread
        executor->runMain();
        CHECK_EQ(told, 1);
        network(true);
        network(false);
        executor->runMain();
        CHECK_EQ(told, 1);
        network(true);
        executor->runMain();
        CHECK_EQ(told, 2);
        network(false);
        token.reset();
        executor->runMain();
        CHECK_EQ(told, 2);
        network(true);
    }
    CHECK_EQ(stopped, 1);
    network(false);                                                // comes late: nobody is there
    executor->runMain();
}

TEST(theRealNetworkAnswers) {
    const auto r = makeReachability(makeExecutor());
    const bool first = r->online();
    CHECK(first);
    runUntil([] { return false; }, 0.2);
    std::printf("the network is %s\n", r->online() ? "there" : "away");
}
