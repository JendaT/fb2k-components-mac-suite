#include "Bridge.h"
#include "MacSystem.h"
#include "Services.h"
#include "common/Path.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#import <objc/runtime.h>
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
struct Region {                                                    // NSDateFormatter asks this method for the user's settings
    explicit Region(NSString* name) { method_setImplementation(method, imp_implementationWithBlock(^(id) { return [NSLocale localeWithLocaleIdentifier:name]; })); }
    ~Region() { imp_removeBlock(method_setImplementation(method, old)); }
    const Method method = class_getClassMethod(NSLocale.class, @selector(currentLocale));
    const IMP old = method_getImplementation(method);
};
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
    }
}

TEST(datesFollowTheRegion) {
    const WallTime t = utc(2026, 12, 24, 18, 5);
    const auto direct = [&] { return str([NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:unixSeconds(t)] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterMediumStyle]); };
    const auto changed = [] { [NSNotificationCenter.defaultCenter postNotificationName:NSCurrentLocaleDidChangeNotification object:nil]; };
    const auto c = makeCalendar();
    std::string german, japanese;
    {
        const Region r(@"de_DE");
        changed();
        german = c->displayDate(t);
        CHECK_EQ(german, direct());
    }
    {
        const Region r(@"ja_JP");
        changed();
        japanese = c->displayDate(t);
        CHECK_EQ(japanese, direct());
    }
    CHECK(german != japanese);
    changed();
    CHECK_EQ(c->displayDate(t), direct());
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

TEST(whichVolumesAreHidden) {
    NSArray* const browsable = [[NSFileManager.defaultManager mountedVolumeURLsIncludingResourceValuesForKeys:nil options:NSVolumeEnumerationSkipHiddenVolumes] valueForKey:@"path"];
    std::vector<Uuid> ids;
    int hidden = 0;
    for (const MountInfo& m : makeVolumes()->mounts()) {
        if (m.network) continue;
        CHECK_EQ(m.hidden, ![browsable containsObject:ns(std::string_view(m.root))]);
        hidden += m.hidden;
        if (m.hidden || !m.id) continue;
        CHECK(std::ranges::find(ids, *m.id) == ids.end());         // the start disk's second volume has its id, and is hidden
        ids.push_back(*m.id);
    }
    CHECK(hidden > 0 && !ids.empty());
}

TEST(whatCountsAsNetwork) {
    const auto mount = [](const char* type, std::uint32_t flags) {
        struct statfs m = {};
        strlcpy(m.f_fstypename, type, sizeof m.f_fstypename);
        m.f_flags = flags;
        return m;
    };
    for (const char* type : {"smbfs", "nfs", "afpfs", "webdav"}) CHECK(isNetwork(mount(type, MNT_LOCAL)) && isNetwork(mount(type, 0)));
    for (const char* type : {"apfs", "hfs", "exfat", "msdos"}) CHECK(!isNetwork(mount(type, MNT_LOCAL)));
    CHECK(isNetwork(mount("macfuse", 0)));
    CHECK(isHidden(mount("apfs", MNT_LOCAL | MNT_DONTBROWSE)) && !isHidden(mount("apfs", MNT_LOCAL)));
}

TEST(whatEventsMean) {
    const auto plain = folderChange("/a/b/", kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsDir, 7);
    CHECK(plain && plain->path == "/a/b" && plain->sequence == 7 && !plain->rescan);
    CHECK_EQ(folderChange("/", kFSEventStreamEventFlagNone, 1)->path, "/");
    for (const FSEventStreamEventFlags lost : {kFSEventStreamEventFlagMustScanSubDirs, kFSEventStreamEventFlagUserDropped, kFSEventStreamEventFlagKernelDropped, kFSEventStreamEventFlagEventIdsWrapped, kFSEventStreamEventFlagMount, kFSEventStreamEventFlagUnmount}) {
        const auto c = folderChange("/a", lost | kFSEventStreamEventFlagItemModified, 1);
        CHECK(c && c->rescan);
    }
    CHECK(!folderChange("/a", kFSEventStreamEventFlagHistoryDone, 1));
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

namespace {
struct Holding final : Executor {                                  // keeps what is posted until the test runs it
    std::mutex mutex;
    std::vector<Task> tasks;
    bool onMain() const override { return NSThread.isMainThread; }
    void postMain(Task t) override { std::lock_guard lock(mutex); tasks.push_back(std::move(t)); }
    void post(Priority, Task) override {}
    std::shared_ptr<Lane> makeLane(std::string, Priority, int) override { return nullptr; }
    TimerToken after(Millis, Task, WhileTracking) override { return {}; }
    TimerToken every(Millis, Millis, Task, WhileTracking) override { return {}; }
    TimerToken atWall(WallTime, Task) override { return {}; }
    void parallelFor(std::size_t, const std::function<void(std::size_t)>&) override {}
    std::size_t count() { std::lock_guard lock(mutex); return tasks.size(); }
    void run() { std::vector<Task> now; { std::lock_guard lock(mutex); now.swap(tasks); } for (Task& t : now) t(); }
};
}

TEST(whatIsUnderWayDoesNotReachAWatcherThatHasGone) {
    const TemporaryFolder folder;
    const auto executor = std::make_shared<Holding>();
    int calls = 0;
    auto w = makeFolderWatchers(executor)->watch({folder.path}, Millis(0), 0, [&](std::vector<FolderChange>) { ++calls; });
    CHECK(put(path::join(folder.path, "a")));
    CHECK(runUntil([&] { return executor->count() > 0; }));
    executor->run();
    CHECK(calls > 0);
    calls = 0;
    CHECK(put(path::join(folder.path, "b")));
    CHECK(runUntil([&] { return executor->count() > 0; }));
    w.value().reset();
    executor->run();
    CHECK_EQ(calls, 0);
}

TEST(watchersWaitAsLongAsAsked) {
    const TemporaryFolder folder;
    const auto watchers = makeFolderWatchers(makeExecutor());
    CFAbsoluteTime soon = 0, late = 0;
    const auto first = [](CFAbsoluteTime& at) { return [&at](std::vector<FolderChange>) { if (at == 0) at = CFAbsoluteTimeGetCurrent(); }; };
    const auto a = watchers->watch({folder.path}, Millis(20), 0, first(soon)), b = watchers->watch({folder.path}, Millis(2000), 0, first(late));
    CHECK(a && b);
    CHECK(put(path::join(folder.path, "a")));
    CHECK(runUntil([&] { return soon != 0 && late != 0; }));
    CHECK(late - soon > 0.5);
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
    for (const nw_path_status_t s : {nw_path_status_satisfied, nw_path_status_satisfiable}) CHECK(isOnline(s));
    for (const nw_path_status_t s : {nw_path_status_unsatisfied, nw_path_status_invalid}) CHECK(!isOnline(s));
    const auto r = makeReachability(makeExecutor());
    CHECK(r->online());                                            // not known yet
    // Against the system's own answer, whatever that is now.
    const nw_path_monitor_t monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
    int answer = -1;
    int* const into = &answer;
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t p) { *into = isOnline(nw_path_get_status(p)); });
    nw_path_monitor_start(monitor);
    CHECK(runUntil([&] { return answer >= 0 && r->online() == (answer == 1); }));
    runUntil([] { return false; }, 0.3);                           // and it stays so
    CHECK_EQ(r->online(), answer == 1);
    nw_path_monitor_cancel(monitor);
}

// A composed path given to it finds what is there, and makes names as NSFileManager does.
TEST(decomposedNames) {
    TemporaryFolder folder;
    const std::string composed = path::join(folder.path, "Caf\xC3\xA9"), decomposed = path::join(folder.path, "Cafe\xCC\x81");
    const auto files = decomposing(makeFiles());
    CHECK(files->makeFolder(composed, false));
    CHECK(files->write(path::join(composed, "Ob\xC3\xA1lka.jpg"), Bytes{1}, {.createNew = true}));
    CHECK(files->write(path::join(decomposed, "Oba\xCC\x81lka.jpg"), Bytes{1, 2}));
    const auto folders = makeFiles()->list(folder.path), names = makeFiles()->list(decomposed);
    CHECK(folders && folders.value().size() == 1 && folders.value()[0].name == "Cafe\xCC\x81");
    CHECK(names && names.value().size() == 1 && names.value()[0].name == "Oba\xCC\x81lka.jpg" && names.value()[0].info.size == 2);
}
