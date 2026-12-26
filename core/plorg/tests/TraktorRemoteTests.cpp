//
//  TraktorRemoteTests.cpp
//
//  What LinkEngine and TraktorRemote make of what foobar2000 and the computer answer. See LinkEngineTests.cpp for the rest.
//

#include "common/tests/Check.h"
#include "plorg/TraktorWatch.h"
#include "plorg/tests/FakeEngine.h"

#include <cerrno>
#include <memory>
#include <string>

using namespace fake_engine;

namespace {

const std::string kTrack = "file:///home/u/Share/A/one.mp3";

// Traktor has one track in "Night"; the playlist "Party" has none.
struct Desk {
    Desk() {
        w.files->addFile(kShare + "/A/one.mp3", "x");
        w.files->addFile("/Volumes/SSD/music/A/one.mp3", "x");
        w.files->addFolder(kProfile);
        w.files->addFile(kCollection, collectionText({{"SSD", "/:music/:A/:", "one.mp3", "Artist", "One"}},
                                                     {{"", "Night", "00000000000000000000000000000001", {0}}}));
        w.disks = {{kSsd, "SSD", "/Volumes/SSD"}};
        w.playlists = {{"AAAAAAAA-0000-0000-0000-000000000001", "Party", {}}};
        w.settings->setBool(keys::kTraktorEnabled, true);
        w.settings->setBool(keys::kTraktorWrite, true);
        w.settings->setString(keys::kTraktorRules, rulesToJSON({{"SSD", "music", kShare, kSsd, true}}));
        s.start();
    }
    std::string import() {
        RemoteNode night;
        night.name = "Night";
        night.remoteId = "00000000000000000000000000000001";
        std::string out = "no answer";
        s.engine.import(night, {}, false, [&](const auto &name, const std::string &message) { out = name.value_or("-") + ' ' + message; });
        w.executor->runAll();
        return out;
    }
    // Links the two and takes Traktor's track.
    LinkResult merge() {
        RemoteNode night;
        night.name = "Night";
        night.remoteId = "00000000000000000000000000000001";
        CHECK(!s.engine.link("Party", night, LinkStart::Both));
        w.executor->runAll();
        LinkResult out;
        s.engine.apply({{s.engine.reviews().at(0), LinkMode::Merge, LinkOrder::Auto}}, [&](const auto &results) { out = results.at(0); });
        w.executor->runAll();
        return out;
    }
    World w;
    Subject s{w};
};

} // namespace

TEST(tracksFoobarCantHave) {
    Desk d;
    d.s.hub->refused = kTrack;
    CHECK_EQ(d.import(), "- One of the tracks can't be found here.");
    CHECK_EQ(d.w.playlists.size(), 1u);
    CHECK_EQ(d.merge().message, "One of the tracks can't be found here.");
    CHECK(d.w.log.find("undo") == std::string::npos);
}

TEST(tagsAreLoadedForNewTracks) {
    Desk d;
    CHECK_EQ(d.import(), "Night ");
    CHECK(d.w.log.find("tags " + kTrack + '\n') != std::string::npos);
    d.w.tags[kTrack] = {"Artist", "One", "", "", ""};
    d.w.log.clear();
    CHECK_EQ(d.import(), "Night 2 ");
    CHECK(d.w.log.find("tags") == std::string::npos);
}

TEST(foobarThrowsDuringAnEdit) {
    Desk d;
    d.s.hub->throws = true;
    const LinkResult result = d.merge();
    CHECK(result.outcome == LinkOutcome::Failed);
    CHECK_EQ(result.message, "The playlist in foobar2000 did not take all changes.");
    CHECK(d.w.log.find("> Changing a linked playlist failed: no\n") != std::string::npos);
    CHECK(d.w.log.find("> A linked playlist did not take all changes: Party\n") != std::string::npos);
    // The next edit is the user's again.
    d.w.executor->advance(jl::Millis(60000));
    d.w.executor->runAll();
    d.w.log.clear();
    d.w.insert(0, 0, {kTrack});
    d.w.executor->advance(jl::Millis(31000));
    CHECK(d.w.log.find("changed\n") != std::string::npos);
}

TEST(tracksAreKeptAtQuit) {
    Desk d;
    d.s.settingsChanged();
    CHECK(!d.s.hub->hasQuit);
    d.s.stop();
    CHECK(d.s.hub->hasQuit);
}

// The Mac calls a disk that isn't connected unreachable; without its folder the file is just missing.
TEST(filesThatCantBeChecked) {
    const auto reasons = [](jl::ErrorKind kind, int code) {
        std::string all;
        for (int call = 1; call < 60; call++) {
            Desk d;
            d.w.files->addFolder("/home/u/Share/A");
            d.w.files->failCall(call, {kind, code, "x"});
            RemoteNode night;
            night.name = "Night";
            night.remoteId = "00000000000000000000000000000001";
            if (d.s.engine.link("Party", night, LinkStart::Both)) continue;
            d.w.executor->runAll();
            for (const LinkInfo &link : d.s.engine.links()) for (const LinkLine &line : *d.s.engine.waitingLines(link.id)) all += line.reason + '\n';
        }
        return all;
    };
    const std::string unsure = "Its file can't be checked now\n";
    CHECK(reasons(jl::ErrorKind::Denied, EACCES).find(unsure) != std::string::npos);
    CHECK(reasons(jl::ErrorKind::Unreachable, 0).find(unsure) != std::string::npos);
    CHECK_EQ(reasons(jl::ErrorKind::Unreachable, ENOENT).find(unsure), std::string::npos);
    CHECK_EQ(reasons(jl::ErrorKind::Unreachable, 3).find(unsure), std::string::npos);  // Windows' ERROR_PATH_NOT_FOUND
    CHECK_EQ(reasons(jl::ErrorKind::NotFound, 0).find(unsure), std::string::npos);
}

// The news that Traktor quit can come while its process is still leaving.
TEST(watchLooksAgain) {
    World w;
    w.traktorRuns = true;
    w.openedAt = 7;
    TraktorWatch watch(std::make_shared<Computer>(w), w.executor);
    std::string told;
    watch.applicationChanged();  // not started: nothing
    CHECK(!watch.running());
    watch.start([&](bool running, int64_t openedAt) { told += (running ? "open " : "closed ") + std::to_string(openedAt) + '\n'; });
    CHECK(watch.running());
    watch.applicationChanged();
    watch.applicationChanged();
    w.executor->advance(jl::Millis(10000));
    CHECK_EQ(told, "");
    w.traktorRuns = false;
    w.executor->advance(jl::Millis(1000));
    CHECK_EQ(told, "closed 7\n");

    w.traktorRuns = true;
    watch.applicationChanged();
    w.executor->advance(jl::Millis(40000));  // it stops looking after 30 times
    w.traktorRuns = false;
    w.executor->advance(jl::Millis(5000));
    CHECK_EQ(told, "closed 7\nopen 7\n");
    watch.check();
    CHECK_EQ(told, "closed 7\nopen 7\nclosed 7\n");
    watch.stop();
    w.traktorRuns = true;
    watch.check();
    watch.applicationChanged();
    CHECK(!watch.running());
}
