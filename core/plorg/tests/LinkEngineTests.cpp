//
//  LinkEngineTests.cpp
//
//  What playlist links promise, step by step; sequences of all kinds are in EngineCasesTests.cpp.
//

#include "common/PlaylistKinds.h"
#include "common/tests/Check.h"
#include "plorg/tests/FakeEngine.h"

#include <atomic>
#include <chrono>
#include <memory>
#include <optional>
#include <string>
#include <thread>
#include <vector>

using namespace engine_cases;
using namespace jl::plorg;

namespace {

const std::string kOne = "file:///home/u/Share/A/one.mp3", kTwo = "file:///home/u/Share/A/two.mp3", kThree = "file:///home/u/Share/A/three.mp3";
const std::string kNightId = "00000000000000000000000000000002";
const std::string kDisk = "SSD/:music/:A/:";

// Traktor knows three tracks and has two of them in "Night", which is linked to "Party" once a test asks for it.
struct Desk {
    Desk() {
        for (const char *name : {"one", "two", "three"}) {
            const std::string file = std::string("/A/") + name + ".mp3";
            w.files->addFile(kShare + file, "x");
            w.files->addFile("/Volumes/SSD/music" + file, "x");
            w.library.push_back("file://" + kShare + file);
            w.tags["file://" + kShare + file] = {"Artist", name, "", "", ""};
            entries.push_back({"SSD", "/:music/:A/:", std::string(name) + ".mp3", "Artist", name});
        }
        w.files->addFolder(kProfile);
        w.files->addFolder("/home/u/Library/Application Support");
        w.disks = {{kSsd, "SSD", "/Volumes/SSD"}};
        w.playlists = {{"AAAAAAAA-0000-0000-0000-000000000001", "Party", {kOne, kTwo}}, {"AAAAAAAA-0000-0000-0000-000000000002", "Other", {}}};
        w.settings->setBool(keys::kPathEncodedNames, true);
        w.settings->setBool(keys::kTraktorEnabled, true);
        w.settings->setBool(keys::kTraktorWrite, true);
        w.settings->setString(keys::kTraktorRules, rulesToJSON({{"SSD", "music", kShare, kSsd, true}}));
        traktorHas({0, 1});
        s = std::make_unique<fake_engine::Subject>(w);
    }

    void startAnew() {
        s.reset();
        s = std::make_unique<fake_engine::Subject>(w);
        s->start();
    }

    void traktorHas(const std::vector<size_t> &tracks) {
        w.files->addFile(kCollection, collectionText(entries, {{"Sets", "Night", kNightId, tracks}, {"", "Empty", "00000000000000000000000000000003", {}}}));
    }
    // The playlist's tracks in the collection.
    Strings night() const {
        const auto doc = parsed(w.collection());
        return doc ? doc->playlistKeys(doc->findPlaylist(kNightId)) : Strings{};
    }
    RemoteNode remote() const {
        RemoteNode out;
        out.name = "Night";
        out.path = {"Sets"};
        out.remoteId = kNightId;
        return out;
    }
    void settle() { w.executor->runAll(); }
    LinkInfo link() {
        const auto links = s->links().links();
        return links.empty() ? LinkInfo() : links.front();
    }
    void start() {
        s->start();
        CHECK(!s->links().link("Party", remote(), LinkStart::Both));
        settle();
        applyAll();
        CHECK_EQ(link().sentence, "In sync.");
    }
    std::string applyAll() {
        std::vector<LinkChoice> choices;
        for (const LinkReviewPtr &review : s->links().reviews()) choices.push_back({review, review->suggestedMode, LinkOrder::Auto});
        std::string out;
        s->links().apply(choices, [&](const std::vector<LinkResult> &results) {
            for (const LinkResult &r : results) out += std::to_string(static_cast<int>(r.outcome)) + ' ' + r.message + '\n';
        });
        settle();
        return out;
    }
    void edit(const Strings &tracks) {
        w.playlists.at(0).tracks = tracks;
        w.edited(0);
    }
    void closeTraktor() {
        w.traktorRuns = false;
        s->applicationChanged(true);
        settle();
    }
    void openTraktor() {
        w.traktorRuns = true;
        w.openedAt = static_cast<int64_t>(jl::unixSeconds(w.clock->wall()));
        s->applicationChanged(true);
        settle();
    }
    std::string stored() const { return w.files->textAt(kStore).value_or(""); }
    std::string notes() {
        std::string out;
        for (const LinkReviewPtr &review : s->links().reviews()) for (const std::string &note : review->notes) out += note + '\n';
        return out;
    }

    World w;
    std::vector<Entry> entries;
    std::unique_ptr<fake_engine::Subject> s;
};

// Settings whose texts can't be read or written for a while, as foobar2000's behave then.
struct Shaky final : jl::SettingsStore {
    explicit Shaky(std::shared_ptr<jl::SettingsStore> kept) : s(std::move(kept)) {}
    std::int64_t getInt(const std::string &key, std::int64_t fallback) override { return s->getInt(key, fallback); }
    double getFloat(const std::string &key, double fallback) override { return s->getFloat(key, fallback); }
    bool getBool(const std::string &key, bool fallback) override { return s->getBool(key, fallback); }
    std::string getString(const std::string &key, const std::string &fallback) override { return broken ? fallback : s->getString(key, fallback); }
    jl::Bytes getBlob(const std::string &key) override { return s->getBlob(key); }
    void setInt(const std::string &key, std::int64_t v) override { s->setInt(key, v); }
    void setFloat(const std::string &key, double v) override { s->setFloat(key, v); }
    void setBool(const std::string &key, bool v) override { s->setBool(key, v); }
    void setString(const std::string &key, const std::string &v) override {
        if (!loses) s->setString(key, v);
        else if (failed) failed(key, "why");
    }
    void onFailedWrite(FailedWrite f) override { failed = std::move(f); }
    void setBlob(const std::string &key, jl::ByteView v) override { s->setBlob(key, v); }
    void erase(const std::string &key) override { s->erase(key); }
    std::vector<std::string> keys(const std::string &prefix) override { return s->keys(prefix); }
    void transaction(const std::function<void()> &body) override { s->transaction(body); }
    void flush() override {}
    Presence presence(const std::string &key) override { return broken && !passing ? Presence::Unreadable : s->presence(key); }

    std::shared_ptr<jl::SettingsStore> s;
    FailedWrite failed;
    bool loses = false, broken = false;
    bool passing = false;  // the store answers again when it is asked whether the key is there
};

} // namespace

TEST(editsAreWrittenOnceTheyEnd) {
    Desk d;
    d.start();
    d.edit({kOne, kTwo, kThree});
    d.settle();
    CHECK_EQ(d.link().sentence, "Changes for Traktor are written in a moment.");
    d.w.executor->advance(jl::Millis(20000));
    d.edit({kThree, kOne, kTwo});
    d.w.executor->advance(jl::Millis(29000));
    d.settle();
    CHECK(d.night() == Strings({kDisk + "one.mp3", kDisk + "two.mp3"}));
    d.w.executor->advance(jl::Millis(1000));
    d.settle();
    CHECK(d.night() == Strings({kDisk + "three.mp3", kDisk + "one.mp3", kDisk + "two.mp3"}));
    CHECK_EQ(d.link().sentence, "In sync.");
}

TEST(editsWaitForTraktor) {
    Desk d;
    d.start();
    d.openTraktor();
    d.edit({kTwo});
    d.w.executor->advance(jl::Millis(31000));
    d.settle();
    CHECK_EQ(d.night().size(), 2u);
    CHECK_EQ(d.link().sentence, "Changes for Traktor wait until it is closed.");
    d.closeTraktor();
    CHECK(d.night() == Strings({kDisk + "two.mp3"}));
}

// Traktor's own change is never applied without the user.
TEST(traktorsChangeIsReviewed) {
    Desk d;
    d.start();
    d.openTraktor();
    d.traktorHas({0, 1, 2});
    d.w.log.clear();
    d.closeTraktor();
    CHECK(d.w.log.find("suggested\n") != std::string::npos);
    CHECK(d.w.playlists[0].tracks == Strings({kOne, kTwo}));
    CHECK_EQ(d.link().sentence, "There are changes to look at.");
    CHECK_EQ(d.applyAll(), "0 \n");
    CHECK(d.w.playlists[0].tracks == Strings({kOne, kTwo, kThree}));
    CHECK(d.w.log.find("undo Party\n") != std::string::npos);
}

TEST(newPlaylistInNewFolder) {
    Desk d;
    d.s->start();
    CHECK(!d.s->links().linkToNew("Party", "Fresh", {"Sets", "Deeper"}));
    d.settle();
    CHECK_EQ(d.notes(), "This is the first sync.\nThe playlist will be made in Traktor.\n");
    CHECK_EQ(d.applyAll(), "0 \n");
    CHECK_EQ(d.link().remotePath, "Sets / Deeper / Fresh");
    const auto doc = parsed(d.w.collection());
    CHECK_EQ(doc->playlistKeys(doc->findPlaylist(d.link().remoteId)).size(), 2u);
}

// Traktor was open during the write, or puts back its own file: its older list is no removal by the user.
TEST(lostWrite) {
    Desk d;
    d.start();
    const std::string old = d.w.collection();
    d.edit({kOne, kTwo, kThree});
    d.w.executor->advance(jl::Millis(31000));
    d.settle();
    CHECK_EQ(d.night().size(), 3u);
    d.w.files->addFile(kCollection, old);
    d.s->links().checkNow();
    d.settle();
    CHECK(d.w.playlists[0].tracks.size() == 3u);
    CHECK_EQ(d.notes(), "Traktor saved over plorg's last change.\n");
    CHECK_EQ(d.applyAll(), "0 \n");
    CHECK_EQ(d.night().size(), 3u);
}

// A write counts from its end: Traktor may have been opened while it ran.
TEST(traktorOpenedDuringTheWrite) {
    Desk d;
    d.start();
    d.edit({kOne, kTwo, kThree});
    d.w.executor->advance(jl::Millis(31000));  // the run has begun
    d.w.executor->runLane(kTraktorLane);
    d.w.executor->runMain();                   // the write is due
    d.w.clock->advance(jl::Millis(10000));
    d.w.openedAt = static_cast<int64_t>(jl::unixSeconds(d.w.clock->wall())) - 5;
    const int64_t opened = d.w.openedAt;
    d.settle();
    CHECK_EQ(d.night().size(), 3u);
    d.w.traktorRuns = true;
    d.s->applicationChanged(true);
    d.w.openedAt = opened;
    d.closeTraktor();
    CHECK_EQ(d.link().sentence, "In sync.");
    CHECK(d.stored().find("\"preWriteValid\":true") == std::string::npos);
}

// Should foobar2000 crash during the write, its links know about it.
TEST(linksAreSavedBeforeTheWrite) {
    Desk d;
    d.start();
    d.edit({kOne, kTwo, kThree});
    d.w.executor->advance(jl::Millis(31000));
    d.w.executor->runLane(kTraktorLane);
    d.w.executor->runMain();
    CHECK(d.stored().find("\"preWriteValid\":true") == std::string::npos);
    d.w.executor->runLane(kTraktorLane);  // the write alone
    CHECK_EQ(d.night().size(), 3u);
    CHECK(d.stored().find("\"preWriteValid\":true") != std::string::npos);
}

TEST(noWriteWithoutSavedLinks) {
    Desk d;
    d.start();
    d.w.files->setFreeSpace(10);
    d.edit({kOne, kTwo, kThree});
    d.w.executor->advance(jl::Millis(31000));
    d.settle();
    CHECK_EQ(d.night().size(), 2u);
    CHECK_EQ(d.link().sentence, "Traktor's collection was not changed: the links could not be saved.");
}

TEST(traktorOpenedBeforeTheSwap) {
    Desk d;
    d.start();
    d.edit({kOne, kTwo, kThree});
    d.w.executor->advance(jl::Millis(31000));
    d.w.executor->runLane(kTraktorLane);
    d.w.executor->runMain();
    d.w.traktorRuns = true;
    d.settle();
    CHECK_EQ(d.night().size(), 2u);
    CHECK_EQ(d.link().sentence, "Traktor's collection was not changed: Traktor is running.");
}

// An item replaced in place while the remote is written is still the same item afterwards.
TEST(replacedDuringTheWrite) {
    Desk d;
    d.start();
    d.edit({kOne, kTwo, kThree});
    d.w.executor->advance(jl::Millis(31000));
    d.w.executor->runLane(kTraktorLane);
    d.w.executor->runMain();
    d.w.playlists[0].tracks[2] = "file:///elsewhere/3.mp3";
    d.s->playlistReplaced(0, {{kThree, "file:///elsewhere/3.mp3"}});
    d.settle();
    d.w.executor->advance(jl::Millis(31000));
    d.settle();
    CHECK_EQ(d.night().size(), 3u);
    CHECK_EQ(d.w.playlists[0].tracks.size(), 3u);
    CHECK_EQ(d.link().sentence, "In sync.");
}

TEST(movedTrackPausesTheLink) {
    Desk d;
    d.start();
    d.edit({kOne, "mac-volume://" + kStick + "/two.mp3"});
    d.w.executor->advance(jl::Millis(31000));
    d.settle();
    CHECK_EQ(d.night().size(), 2u);
    CHECK_EQ(d.link().sentence, "A track seems to have moved to a place plorg doesn't know. Check the Traktor folders in the preferences.");
}

// What was matched for a TIDAL track counts until the library changes.
TEST(tidalTrackFindsItsFile) {
    for (const bool loaded : {false, true}) {
        Desk d;
        d.w.tags["tidal://track/9"] = {"Artist", "three", "", "", "9"};
        d.w.library.pop_back();
        d.start();
        d.edit({kOne, kTwo, "tidal://track/9"});
        d.w.executor->advance(jl::Millis(31000));
        d.settle();
        CHECK_EQ(d.link().sentence, "In sync, except for 1 track.");
        CHECK_EQ((*d.s->links().waitingLines(d.link().id))[0].reason, "No local file for this TIDAL track");
        d.w.library.push_back(kThree + "#subsong=1");
        d.w.library.push_back(kThree);
        d.s->links().checkNow();
        d.settle();
        CHECK_EQ(d.link().sentence, "In sync, except for 1 track.");
        if (loaded) d.s->libraryReady();
        else d.s->libraryTagsChanged();
        d.s->links().checkNow();
        d.settle();
        CHECK_EQ(d.notes(), "Some TIDAL tracks were matched by artist and title. Check that they are right.\n");
        CHECK_EQ(d.applyAll(), "0 \n");
        CHECK_EQ(d.night().size(), 3u);
    }
}

TEST(startedAgain) {
    Desk d;
    d.start();
    d.s->stop();
    CHECK(d.stored().find("\"sessionRunning\":false") != std::string::npos);
    CHECK(d.w.settings->getString("jl.playlist.kinds", "").ends_with(" linked:traktor\n"));  // for the next first draw
    d.startAnew();
    CHECK_EQ(d.link().sentence, "Not checked yet.");
    d.settle();
    CHECK_EQ(d.link().sentence, "In sync.");
    CHECK(d.stored().find("\"sessionRunning\":true") != std::string::npos);
}

// foobar2000 came back with an older playlist: what is missing there was not removed.
TEST(startedAfterACrash) {
    Desk d;
    d.start();
    d.settle();
    const std::string crashed = d.stored();
    d.s->stop();
    d.w.files->addFile(kStore, crashed);
    d.w.playlists[0].tracks = {kOne};
    d.startAnew();
    d.settle();
    CHECK_EQ(d.night().size(), 2u);
    CHECK_EQ(d.notes(), "foobar2000 didn't quit properly last time, so this playlist may be an older one.\n");
    CHECK_EQ(d.applyAll(), "0 \n");
    CHECK(d.w.playlists[0].tracks == Strings({kOne, kTwo}));
}

TEST(renamedAndGone) {
    Desk d;
    d.start();
    d.w.playlists[0].name = "Party 2";
    d.s->playlistRenamed(0, "Party 2");
    CHECK(d.s->linkOf("Party 2").has_value());
    d.settle();
    d.w.executor->advance(jl::Millis(1000));
    d.settle();
    CHECK(d.stored().find("Party 2") != std::string::npos);
    d.w.playlists.erase(d.w.playlists.begin());
    d.s->playlistsRemoved();
    d.settle();
    CHECK_EQ(d.link().sentence, "The foobar2000 playlist is gone.");
    CHECK_EQ(d.night().size(), 2u);
}

// Traktor is closed but goes on saving: its file is read when it is whole and quiet.
TEST(waitsForTraktorsSave) {
    Desk d;
    d.start();
    d.openTraktor();
    d.edit({kOne, kTwo, kThree});
    const std::string whole = d.w.collection();
    int pauses = 0;
    d.w.paused = [&] {
        pauses++;
        if (pauses < 9) d.w.files->addFile(kCollection, whole.substr(0, whole.size() - 10));
        if (pauses == 9) d.w.files->addFile(kCollection, whole);
    };
    d.w.traktorRuns = false;
    d.s->applicationChanged(true);
    CHECK_EQ(d.link().sentence, "Changes for Traktor wait until it is done saving.");
    d.settle();
    CHECK_EQ(pauses, 13);
    CHECK_EQ(d.night().size(), 3u);

    d.openTraktor();
    pauses = 100;
    d.w.paused = [&] { if (++pauses == 103) d.s->stop(); };
    d.w.files->addFile(kCollection, "<NML");
    d.closeTraktor();
    CHECK_EQ(pauses, 103);  // quitting ends it
}

TEST(nothingComesAfterStop) {
    Desk d;
    d.start();
    bool told = false;
    d.edit({kOne});
    d.settle();
    d.s->links().loadRemote([&](const auto &, const auto &) { told = true; });
    d.s->stop();
    d.w.log.clear();
    d.w.executor->advance(jl::Millis(60000));
    d.settle();
    CHECK(!told);
    CHECK_EQ(d.w.log, "");
    CHECK_EQ(d.night().size(), 2u);
}

// A further subsong of a file isn't the track Traktor has.
TEST(importTakesNoSubsong) {
    const std::string there = "file:///home/u/Share/A/THREE.mp3";  // as the library spells it
    for (const bool subsong : {true, false}) {
        Desk d;
        d.traktorHas({2});
        d.w.library = {there + (subsong ? "#subsong=1" : "")};
        d.s->start();
        std::string answer;
        d.s->links().import(d.remote(), {}, false, [&](const auto &name, const std::string &message) { answer = name.value_or("-") + message; });
        d.settle();
        CHECK_EQ(answer, "Night");
        CHECK(d.w.playlists.back().tracks == Strings{subsong ? kThree : there});
    }
}

// One playlist of Traktor's own with a track that its collection hasn't stops every change, of other playlists too.
TEST(strangeTrackStopsAllWrites) {
    Desk d;
    d.start();
    d.w.files->addFile(kCollection, collectionText(d.entries, {{"Sets", "Night", kNightId, {0, 1}}, {"", "Strange", "00000000000000000000000000000004", {0}, false, "SSD/:gone.mp3"}}));
    d.edit({kOne, kTwo, kThree});
    d.w.executor->advance(jl::Millis(31000));
    d.settle();
    CHECK_EQ(d.night().size(), 2u);
    CHECK_EQ(d.link().sentence, "Traktor's collection was not changed, the check found a mistake: the playlist \"Strange\" holds a track that is not in the collection: \"SSD/:gone.mp3\".");
}

// SimPlaylist's marks are in the same key.
TEST(failedReadKeepsMarksOfOthers) {
    const std::string others = "BBBBBBBB-0000-0000-0000-000000000000 radio:tidal\n", mine = "AAAAAAAA-0000-0000-0000-000000000001 linked:traktor\n";
    const std::string problem = "> Can't write the linked playlist marks\n";
    for (const bool passing : {false, true}) {
        Desk d;
        d.s->start();
        d.settle();
        const auto store = std::make_shared<Shaky>(d.w.settings);
        d.w.settings->setString(jl::kinds::kKindsKey, others);
        d.w.settings = store;
        d.startAnew();
        d.settle();
        CHECK_EQ(d.w.log.find(problem), std::string::npos);
        store->broken = true;
        store->passing = passing;
        CHECK(!d.s->links().link("Party", d.remote(), LinkStart::Both));
        CHECK(d.w.log.find(problem) != std::string::npos);
        CHECK_EQ(store->s->getString(jl::kinds::kKindsKey, ""), others);
        store->broken = false;
        d.settle();
        d.w.log.clear();
        d.startAnew();
        CHECK_EQ(store->s->getString(jl::kinds::kKindsKey, ""), mine + others);
        CHECK_EQ(d.w.log.find(problem), std::string::npos);
    }
}

TEST(lostMarksAreLogged) {
    const std::string problem = "> Can't write the linked playlist marks\n";
    Desk d;
    const auto store = std::make_shared<Shaky>(d.w.settings);
    d.w.settings = store;
    d.startAnew();
    logLostMarks(*store, d.s->log);
    store->loses = true;
    store->setString(keys::kTraktorRules, "");
    CHECK_EQ(d.w.log.find(problem), std::string::npos);
    CHECK(!d.s->links().link("Party", d.remote(), LinkStart::Both));
    CHECK(d.w.log.find(problem) != std::string::npos);
    CHECK_EQ(store->s->getString(jl::kinds::kKindsKey, ""), "");
}

// Quitting in the middle of a write waits for its end: no half of it stays beside the collection.
TEST(quitWaitsForTheSwap) {
    Desk d;
    d.start();
    d.edit({kOne, kTwo, kThree});
    const std::string folder(jl::path::parent(kCollection, jl::path::Style::Posix));
    std::atomic<bool> stopped = false;
    size_t written = 0, files = 0;
    std::thread quitting;
    d.w.disk->before = [&](const std::string &step) {
        if (step != "replace " + kCollection || quitting.joinable()) return;
        quitting = std::thread([&] {
            d.s->made->stop();
            written = d.night().size();
            files = d.w.files->list(folder).value().size();
            stopped = true;
        });
        while (!d.s->computer->stopped) std::this_thread::sleep_for(std::chrono::milliseconds(1));
        for (int i = 0; i < 300 && !stopped; i++) std::this_thread::sleep_for(std::chrono::milliseconds(1));
        CHECK(!stopped);
    };
    d.w.executor->advance(jl::Millis(31000));
    d.settle();
    CHECK(quitting.joinable());
    if (quitting.joinable()) quitting.join();
    CHECK_EQ(written, 3u);
    CHECK_EQ(files, 1u);
}

// Someone else saves the collection right after plorg did: what plorg wrote may be gone.
TEST(collectionSavedRightAfterAWrite) {
    Desk d;
    d.start();
    const std::string before = d.w.collection();
    d.edit({kOne, kTwo, kThree});
    bool replaced = false, saved = false;
    d.w.disk->before = [&](const std::string &step) {
        if (step == "replace " + kCollection) replaced = true;
        else if (replaced && !saved) {
            saved = true;
            d.w.files->addFile(kCollection, before);
        }
    };
    d.w.executor->advance(jl::Millis(31000));
    d.settle();
    CHECK(saved);
    CHECK_EQ(d.night().size(), 2u);
    CHECK(d.link().sentence.find("Traktor's collection was changed, but can't be read back now.") != std::string::npos);
}
