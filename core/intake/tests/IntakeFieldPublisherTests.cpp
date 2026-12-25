//
//  IntakeFieldPublisherTests.cpp
//  foo_jl_intake
//
//  The title-formatting fields' state: the story of Scenarios.h, fields that
//  nobody uses, and rows in Windows paths.
//

#include "common/tests/Fakes.h"
#include "intake/IntakeFieldPublisher.h"
#include "intake/tests/Scenarios.h"

using namespace scenario;
using std::chrono::seconds;

namespace {

struct Rows final : FieldRows {
    explicit Rows(std::vector<std::string> paths) : rows(std::move(paths)) {}
    std::vector<std::string> rows, kept;
    size_t count() const override { return rows.size(); }
    const char *path(size_t row) const override { return rows[row].empty() ? nullptr : rows[row].c_str(); }
    const void *track(size_t row) const override { return &*std::find(rows.begin(), rows.end(), rows[row]); }
    void keep(size_t row) override { kept.push_back(rows[row]); }
    void releaseRows() override { rows.clear(); }
    void refresh() override {
        CHECK(rows.empty(), "released before the main thread has them");
        std::string line = "refresh";
        for (const std::string &path : kept) line += " " + path;
        note(line);
    }
};

struct Rig final : FieldRig {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    int reads = 0;
    FieldPublisher fields{hostOf()};

    FieldPublisher::Host hostOf() {
        const jl::MonoTime start = executor->clock().continuous();
        g_second = [this, start] {
            return std::chrono::floor<seconds>(executor->clock().continuous() - start).count();
        };
        FieldPublisher::Host host;
        host.executor = executor;
        host.clock = std::shared_ptr<jl::Clock>(executor, &executor->clock());
        host.readRows = [this] {
            reads++;
            return std::make_shared<Rows>(rows);
        };
        host.readMounts = [this] { return mounts; };
        host.canonicalPath = &FieldRig::canonical;
        host.nativePath = &FieldRig::native;
        return host;
    }
    void wait(int milliseconds) override {
        for (executor->runAll(); milliseconds > 0; milliseconds -= 10) {
            executor->advance(jl::Millis(10));
            executor->runAll();
        }
    }
    void start() override { fields.start(); }
    void publish(std::shared_ptr<const IntakeView> view) override { fields.publishView(std::move(view)); }
    void reseed(const char *why) override { fields.reseedVolumes(why); }
    void learn(const char *itemPath, const char *native) override { fields.noteNativePath(itemPath, native); }
    void shutdown() override { fields.shutdown(); }
    std::string value(uint32_t index, const std::string &path) override {
        std::string_view out;
        return fields.value(index, [&path] { return path.c_str(); }, out) ? std::string(out) : "-";
    }
};

} // anonymous namespace

TEST(aSession) {
    g_context = "session";
    Rig rig;
    const Lines got = fieldRefreshes(rig);
    const Lines expected = {
        "0 canonical /Volumes/music/",
        "0 native mac-volume://AAAA/",
        "0 canonical /Volumes/odd/",
        "0 native mac-volume://BBBB/",
        "0 [intake] fields: mac-volume://BBBB/ (from /Volumes/odd/) does not convert back to a native path",
        "0 canonical /Volumes/none/",
        "0 [intake] fields: /Volumes/none/ has no volume id (canonical form \"/Volumes/none/\")",
        "0 canonical /volumes/broken/",
        "0 [intake] fields: /volumes/broken/ has no volume id (canonical form \"/volumes/broken/\")",
        "0 [intake] fields: volume table (start): 1 volume id(s), 4 mount(s) under /Volumes, # ms: AAAA -> /Volumes/music",
        "0 no view: -",
        "0 refresh file:///income/One/01.flac /income/One/02.flac mac-volume://AAAA/Two/01.flac",
        "0 [intake] fields: refreshed 4 of 6 playlist rows in # ms (main thread # ms, 3 root key(s))",
        "0 new new - -",
        "1 refresh file:///income/One/01.flac /income/One/02.flac mac-volume://AAAA/Two/01.flac",
        "1 [intake] fields: refreshed 4 of 6 playlist rows in # ms (main thread # ms, 2 root key(s))",
        "1 not yet",
        "2 [intake] fields: mac-volume DDDD not learned: \"/elsewhere/02.flac\" does not end with the row's path after the volume id",
        "2 [intake] fields: learned mac-volume CCCC at /Volumes/late from a decorated row",
        "2 refresh file:///income/One/01.flac /income/One/02.flac mac-volume://AAAA/Two/01.flac mac-volume://CCCC/Three/01.flac",
        "2 [intake] fields: refreshed 5 of 6 playlist rows in # ms (main thread # ms, 3 root key(s))",
        "3 new",
        "3 canonical /Volumes/music/",
        "3 native mac-volume://AAAA/",
        "3 [intake] fields: volume table (mount change): 1 volume id(s), 1 mount(s) under /Volumes, # ms: AAAA -> /Volumes/music",
        "3 canonical /Volumes/music/",
        "3 native mac-volume://AAAA/",
        "3 [intake] fields: volume table (again): 1 volume id(s), 1 mount(s) under /Volumes, # ms: AAAA -> /Volumes/music",
        "3 refresh file:///income/One/01.flac /income/One/02.flac mac-volume://AAAA/Two/01.flac mac-volume://CCCC/Three/01.flac",
        "3 [intake] fields: refreshed 5 of 6 playlist rows in # ms (main thread # ms, 3 root key(s))",
        "3 [intake] fields: mac-volume DDDD not learned: \"/elsewhere/02.flac\" does not end with the row's path after the volume id",
        "5 at quit: new",
    };
    for (size_t i = 0; i < std::max(got.size(), expected.size()); i++) {
        CHECK_EQ(i < got.size() ? got[i] : "(end)", i < expected.size() ? expected[i] : "(end)", "the story");
    }
}

TEST(notUsed) {
    g_context = "unused";
    Rig rig;
    rig.rows = {"/income/One/01.flac", ""};
    rig.start();
    rig.publish(viewOf({{"itk_00000001", "/income/One", IntakeStatus::New}}));
    rig.wait(20000);
    rig.publish(viewOf({{"itk_00000001", "/income/One", IntakeStatus::Approved}}));
    rig.wait(20000);
    CHECK_EQ(rig.reads, 0, "no field asked for: no playlist is read");
    CHECK_EQ(rig.value(0, "/income/One/01.flac"), "approved", "and the first value is the current one");
    rig.publish(viewOf({{"itk_00000001", "/income/One", IntakeStatus::Placed}}));
    rig.wait(300);
    CHECK_EQ(rig.reads, 1, "from then on they are");
    CHECK_EQ(rig.value(0, "/income/One/01.flac"), "placed", "the new value");
}

TEST(askedBeforeThePublisher) {
    g_context = "asked early";
    Rig rig;
    rig.rows = {"/income/One/01.flac"};
    rig.fields.noteUsed();
    rig.start();
    rig.publish(viewOf({{"itk_00000001", "/income/One", IntakeStatus::New}}));
    rig.wait(300);
    CHECK_EQ(rig.reads, 1, "the first view reaches the rows without a value");
}

// Only the time protects a value() that still reads the old state.
TEST(replacedStates) {
    g_context = "replaced";
    Rig rig;
    rig.start();
    auto first = viewOf({{"itk_00000001", "/income/One", IntakeStatus::New}});
    const std::weak_ptr<const IntakeView> old = first;
    rig.publish(std::move(first));
    rig.wait(10);
    rig.publish(viewOf({{"itk_00000001", "/income/One", IntakeStatus::Placed}}));
    rig.wait(9000);
    CHECK(!old.expired(), "kept for ten seconds");
    rig.wait(2000);
    CHECK(old.expired(), "and no longer");
}

TEST(windows) {
    g_context = "windows";
    Rig rig;
    rig.rows = {"file://D:\\Income\\One\\01.flac", "\\\\nas\\music\\Two\\01.flac"};
    rig.mounts = {{"D:\\", "D:\\", "NTFS", true}, {"\\\\nas\\music\\", "\\\\nas\\music", "smbfs", false}};
    const auto view = [](IntakeStatus status) {
        std::vector<IntakeRecord> records;
        for (const char *path : {"D:\\Income\\One", "\\\\nas\\music\\Two"}) {
            IntakeRecord r;
            r.id = path;
            r.rootPath = path;
            normalizePath(path, r.rootKey, kWindows);
            r.status = status;
            r.statusText = intakeStatusName(status);
            records.push_back(std::move(r));
        }
        return IntakeView::make(IntakeSnapshot::build(std::move(records), MemberTable(), {}, kWindows), nullptr, {}, nullptr, kWindows);
    };
    scenario::begin();
    rig.start();
    rig.publish(view(IntakeStatus::New));
    rig.wait(10);
    CHECK_EQ(rig.value(0, rig.rows[0]) + rig.value(0, rig.rows[1]), "newnew", "a drive and a share");
    rig.publish(view(IntakeStatus::Placed));
    rig.wait(300);
    const Lines lines = finish();
    CHECK(std::find(lines.begin(), lines.end(), "0 refresh " + rig.rows[0] + " " + rig.rows[1]) != lines.end(), "both again");
    CHECK(std::none_of(lines.begin(), lines.end(), [](const std::string &l) { return l.find("canonical") != l.npos; }),
          "no volume id is asked for");
}
