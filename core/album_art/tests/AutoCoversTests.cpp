#include "album_art/AutoCovers.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include "PictureSamples.h"

using namespace samples;
using namespace std::chrono_literals;

namespace {

constexpr auto kStyle = path::Style::Posix;
const std::string kDrive = "mac-volume://ID", kMount = "/Volumes/music";

TrackList tracks(int n) {
    TrackList out;
    for (int i = 1; i <= n; ++i) out.push_back({1, i, "Song " + std::to_string(i), 100.0 + i});
    return out;
}

struct Source final : ArtworkSource {
    const char* id() const override { return "caa"; }
    const char* name() const override { return "Cover Art Archive"; }
    bool configured() const override { return true; }
    void search(const TrackInfo& t, Millis, Done done) override {
        asked += t.album + ";";
        if (has) {                                                 // one for each album it has, and none for the others
            for (RemoteArtwork& a : artwork) a.claim.album = has(t.album) ? t.album : "Another";
        }
        if (silent) waiting = std::move(done);
        else done(artwork, error);
    }
    void tracks(const std::string&, TracksDone done) override { done(list, std::nullopt); }
    void cancel() override { ++cancels; }
    std::vector<RemoteArtwork> artwork;
    TrackList list = ::tracks(10);
    std::optional<SourceError> error;
    std::string asked;
    std::function<bool(const std::string& album)> has;
    bool silent = false;
    int cancels = 0;
    Done waiting;
};

struct Bench : AutoHost, WriteHost, ArtHost, Log {
    Bench() {
        http->setAnswer([](const HttpRequest&) -> Result<HttpResponse> { return FakeHttp::text(200, jpeg("C", 1400, 1400)); });
        addAlbum("Music/Album");
        offer("Album");
        settings->setInt("foo_jl_album_art.auto.mode", 2);
    }
    ~Bench() { executor->runAll(); }
    void addAlbum(const std::string& folder) { files->addFile(kMount + "/" + folder + "/01.flac", "x"); }
    void offer(const std::string& album) {
        RemoteArtwork a;
        a.sourceId = "caa";
        a.sourceName = "Cover Art Archive";
        a.fullUrl = "https://a/full";
        a.claim = {.id = "1", .artist = "Artist", .album = album, .trackCount = 10};
        source->artwork = {a};
    }
    static TrackInfo track(const std::string& folder = "Music/Album", const std::string& album = "Album") {
        TrackInfo t;
        t.artist = "Artist";
        t.album = album;
        return completed(std::move(t), kDrive + "/" + folder + "/01.flac", kStyle, kMount + "/" + folder + "/01.flac");
    }

    void look(const TrackInfo& t, bool coverOnly, std::function<void(AlbumLook)> done) override {
        CHECK(executor->onMain());
        ++looks;
        if (beforeLook) beforeLook(looks);
        AlbumLook l;
        const std::string cover = *t.folder + "/cover.jpg";
        l.cover = state.value_or(files->exists(cover) && !blind ? CoverState::Has : CoverState::Missing);
        if (l.cover == CoverState::Missing && !coverOnly) l.album = verdict.value_or(FolderVerdict{true, "", {.artist = "Artist", .album = t.album, .tracks = tracks(10)}});
        const int mine = ++look_;
        executor->postMain([this, mine, l, done = std::move(done)] { if (mine == look_) done(l); });
    }
    void stop() override { ++look_; }
    std::string nativeFolder(const std::string& host) override { return host.starts_with(kDrive) ? kMount + host.substr(kDrive.size()) : ""; }
    bool hasTrash(const std::string&) override { return false; }
    Result<std::string> moveToTrash(const std::string&) override { CHECK(false); return Error{}; }
    bool writable(const std::string&) override { CHECK(!executor->onMain()); return canWrite; }
    bool tagsTakePictures(const std::string&) override { return true; }
    EmbedReport embed(const std::string&, RemoteType, ByteView, WriteGate::Turn&) override { CHECK(false); return {}; }
    void artSaved(const TrackInfo& t, std::vector<SavedFile> f, std::function<void(std::vector<ShownInstead>)>) override { refreshed += t.location + " " + f.at(0).file + ";"; }
    void line(std::string_view s) override { CHECK(s.find('/') == s.npos); logged += std::string(s) + ";"; }

    void settle() { do executor->runAll(); while (http->deliver()); }
    void play(TrackInfo t = track(), Millis time = 10s) {
        covers->playing(std::move(t));
        executor->advance(time);
        settle();
    }
    std::string cover(const std::string& folder = "Music/Album") const {
        const auto text = files->textAt(kMount + "/" + folder + "/cover.jpg");
        return !text ? "none" : text->empty() ? "empty" : nameOf(bytes(*text));
    }
    std::string said(const std::string& folder = "Music/Album") const { return covers->line(kDrive + "/" + folder); }
    // Another start of foobar2000.
    void restart() {
        log = newLog();
        covers = make();
    }
    std::shared_ptr<CoverLog> newLog() { return std::make_shared<CoverLog>(profile, "/covers.json", executor, kStyle); }
    std::shared_ptr<AutoCovers> make() {
        const std::shared_ptr<Bench> self(std::shared_ptr<void>(), this);
        const auto codec = std::make_shared<FakeCodec>();
        const std::shared_ptr<Clock> clock(std::shared_ptr<void>(), &executor->clock());
        const auto finder = std::make_shared<CoverFinder>([this] { return ArtworkSources{source}; }, std::make_shared<PictureLoader>(http, executor, codec), codec, executor, clock, self);
        return std::make_shared<AutoCovers>(AutoParts{.host = self, .finder = finder, .sources = [this] { return ids; }, .online = [this] { return online; }, .covers = log, .writer = self, .art = self,
                                                      .files = files, .settings = settings, .executor = executor, .clock = clock, .calendar = std::make_shared<FixedCalendar>(), .log = self, .gate = gate}, kStyle);
    }

    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(), profile = std::make_shared<MemoryFiles>();
    std::shared_ptr<SettingsStore> settings = makeMemorySettings();
    std::shared_ptr<Source> source = std::make_shared<Source>();
    std::set<std::string> ids = {"caa"};
    WriteGate gate{executor->makeLane("files", Priority::Utility)};
    std::shared_ptr<CoverLog> log = newLog();
    std::shared_ptr<AutoCovers> covers = make();
    std::optional<CoverState> state;
    std::optional<FolderVerdict> verdict;
    std::function<void(int)> beforeLook;
    bool online = true, canWrite = true, blind = false;
    int looks = 0;
    std::string refreshed, logged;

private:
    int look_ = 0;
};

TEST(savesAProvedOne) {
    Bench b;
    b.play();
    CHECK_EQ(b.cover(), "C");
    CHECK_EQ(b.said(), "Cover saved from Cover Art Archive, 1400 x 1400");
    CHECK_EQ(b.refreshed, "mac-volume://ID/Music/Album/01.flac /Volumes/music/Music/Album/cover.jpg;");
    const SavedCover c = b.log->saved().at(0);
    CHECK(c.by == SavedBy::Automatic && c.level == MatchLevel::Proved && c.artist == "Artist" && c.album == "Album" && c.file == "cover.jpg" && c.old.empty());
    CHECK_EQ(b.covers->state(), "Last: Album, from Cover Art Archive, 2024-10-04");
    CHECK_EQ(b.files->textAt(kMount + "/Music/Album/01.flac").value_or(""), "x");
    b.play();
    CHECK_EQ(b.source->asked, "Album;");                           // it has one now
}

TEST(offByDefault) {
    for (const int mode : {-1, 0, 1, 3}) {
        Bench b;
        if (mode < 0) {                                            // never chosen
            b.settings = makeMemorySettings();
            b.restart();
        } else b.settings->setInt("foo_jl_album_art.auto.mode", mode);
        b.play(Bench::track(), 1h);
        CHECK(b.looks == 0 && b.source->asked.empty() && b.http->requests().empty() && b.cover() == "none");
        CHECK_EQ(b.covers->state(), "Nothing is saved automatically");
    }
}

TEST(onlyWhatIsListenedTo) {
    Bench b;
    b.addAlbum("Music/B");
    b.play(Bench::track(), 9999ms);
    CHECK_EQ(b.looks, 0);
    b.play(Bench::track("Music/B", "B"), 9999ms);
    b.covers->playing(std::nullopt);
    b.executor->advance(1h);
    b.settle();
    CHECK_EQ(b.looks, 0);
    TrackInfo stream;
    stream.location = "http://radio/";
    b.play(stream);
    CHECK_EQ(b.looks, 0);
}

TEST(switchedOnWhileItPlays) {
    Bench b;
    b.settings->setInt("foo_jl_album_art.auto.mode", 0);
    b.play();
    b.settings->setInt("foo_jl_album_art.auto.mode", 2);
    b.covers->settingsChanged();
    b.executor->advance(10s);
    b.settle();
    CHECK_EQ(b.cover(), "C");
}

TEST(switchedOffMeanwhile) {
    Bench b;
    b.source->silent = true;
    b.play();
    CHECK_EQ(b.source->asked, "Album;");
    b.settings->setInt("foo_jl_album_art.auto.mode", 0);
    b.covers->settingsChanged();
    CHECK_EQ(b.source->cancels, 1);
    b.source->waiting(b.source->artwork, std::nullopt);
    b.settle();
    CHECK_EQ(b.cover(), "none");

    // When the write waits for its turn
    Bench late;
    late.executor->stallLane("files", false);
    late.beforeLook = [&](int n) { if (n == 3) late.executor->stallLane("files", true); };
    late.play();
    late.settings->setInt("foo_jl_album_art.auto.mode", 0);
    late.covers->settingsChanged();
    late.executor->stallLane("files", false);
    late.settle();
    CHECK_EQ(late.cover(), "none");
}

TEST(notOneAlbum) {
    Bench b;
    b.verdict = FolderVerdict{false, "Several albums in this folder", {}};
    b.play();
    CHECK(b.source->asked.empty() && b.cover() == "none");
    CHECK_EQ(b.said(), "Several albums in this folder");
}

TEST(unreachable) {
    Bench b;
    b.state = CoverState::Unreachable;
    b.play();
    CHECK(b.source->asked.empty() && b.said().empty());
    b.state.reset();
    b.files->setUnreachable(kMount, true);
    b.play();
    CHECK(b.source->asked.empty() && b.said().empty());
    b.files->setUnreachable(kMount, false);
    b.play();                                                      // nothing was remembered
    CHECK_EQ(b.cover(), "C");
}

TEST(aPictureComesMeanwhile) {
    // Seen by foobar2000 at the second look, or only by the disk
    for (const char* name : {"cover.jpg", "folder.png", "Front.JPEG"}) {
        Bench b;
        b.source->silent = true;
        b.play();
        b.files->addFile(kMount + "/Music/Album/" + name, jpeg("Mine"));
        b.source->waiting(b.source->artwork, std::nullopt);
        b.settle();
        CHECK_EQ(nameOf(bytes(*b.files->textAt(kMount + "/Music/Album/" + name))), "Mine");
        CHECK(b.log->saved().empty());
        CHECK_EQ(b.cover(), std::string_view(name) == "cover.jpg" ? "Mine" : "none");
    }
}

TEST(theFolderChangesMeanwhile) {
    Bench b;
    b.source->silent = true;
    b.play();
    b.verdict = FolderVerdict{true, "", {.artist = "Artist", .album = "Another", .tracks = tracks(10)}};
    b.source->waiting(b.source->artwork, std::nullopt);
    b.settle();
    CHECK_EQ(b.cover(), "none");
}

TEST(anEmptyPicture) {
    Bench b;
    b.files->addFile(kMount + "/Music/Album/cover.jpg", "");
    b.state = CoverState::Missing;
    b.play();
    CHECK(b.source->asked.empty() && b.cover() == "empty");
    CHECK_EQ(b.said(), "cover.jpg is empty. Try Find Cover...");
}

TEST(notCertain) {
    Bench b;
    b.source->list = tracks(9);
    b.play();
    CHECK_EQ(b.cover(), "none");
    CHECK_EQ(b.said(), "No certain match. Try Find Cover...");
    b.restart();
    b.play();
    CHECK_EQ(b.source->asked, "Album;");                           // remembered
    CHECK_EQ(b.said(), "No certain match. Try Find Cover...");
    b.ids.insert("tidal");                                         // another source was switched on
    b.play();
    CHECK_EQ(b.source->asked, "Album;Album;");
    b.executor->clock().advance(24h * 31);
    b.play();
    CHECK_EQ(b.source->asked, "Album;Album;Album;");
}

TEST(notAnswered) {
    Bench b;
    b.source->artwork.clear();
    b.source->error = SourceError{};
    b.play();
    CHECK_EQ(b.said(), "Not every source answered. It will be tried again");
    b.play();
    CHECK_EQ(b.source->asked, "Album;");                           // not with each track
    b.source->error.reset();
    b.offer("Album");
    b.executor->clock().advance(30min);
    b.play();
    CHECK_EQ(b.cover(), "C");
}

TEST(offline) {
    Bench b;
    b.online = false;
    b.play();
    CHECK(b.source->asked.empty() && b.said().empty());
    b.online = true;
    b.play();
    CHECK_EQ(b.cover(), "C");
}

TEST(intakeIsAtWork) {
    for (const char* mark : {"Music/Album/.intake.json", "Music/Album/.Intake.1.JSON", "Music/.intake.json"}) {
        Bench b;
        b.files->addFile(kMount + "/" + mark, "{}");
        b.play();
        CHECK(b.source->asked.empty() && b.cover() == "none");
        CHECK_EQ(b.said(), "Intake works on this folder");
    }
    Bench b;                                                       // that of a neighbour doesn't count
    b.files->addFile(kMount + "/Music/Other/.intake.json", "{}");
    b.play();
    CHECK_EQ(b.cover(), "C");
}

TEST(foldersLeftAlone) {
    for (const char* folder : {"mac-volume://ID/Music", "mac-volume://ID/music/ALBUM", "mac-volume://OTHER/Music", "mac-volume://ID/Link"}) {
        Bench b;
        b.files->addLink(kMount + "/Link", kMount + "/Music");
        storeSkipFolders(*b.settings, {"mac-volume://ID/Income", folder});
        b.play();
        CHECK(b.source->asked.empty() && b.cover() == "none");
        CHECK_EQ(b.said(), "Automatic covers leave this folder alone");
    }
    Bench b;
    storeSkipFolders(*b.settings, {"mac-volume://ID/Mus", "mac-volume://ID/Music/Album 2", "mac-volume://ID/Music/Album/Scans"});
    b.play();
    CHECK_EQ(b.cover(), "C");

    Bench added;                                                   // while it looks
    added.source->silent = true;
    added.play();
    storeSkipFolders(*added.settings, {"mac-volume://ID/Music"});
    added.source->waiting(added.source->artwork, std::nullopt);
    added.settle();
    CHECK_EQ(added.cover(), "none");
}

TEST(anUnreadableListOfFolders) {
    Bench b;
    b.settings->setString("foo_jl_album_art.auto.skip_folders", "nonsense");
    b.play();
    CHECK(b.source->asked.empty() && b.cover() == "none");
    CHECK(b.covers->state().starts_with("They rest: the list of folders"));
}

TEST(aReadOnlyDrive) {
    Bench b;
    b.canWrite = false;
    b.play();
    CHECK(b.source->asked.empty() && b.cover() == "none");
    CHECK_EQ(b.said(), "The folder can't be written to");
}

TEST(twoDiscs) {
    Bench b;
    b.addAlbum("Music/Album/CD1");
    b.addAlbum("Music/Album/CD2");
    b.play(Bench::track("Music/Album/CD1"));
    b.play(Bench::track("Music/Album/CD2"));
    CHECK_EQ(b.cover("Music/Album/CD1"), "C");
    CHECK_EQ(b.cover("Music/Album/CD2"), "C");
    CHECK_EQ(b.cover(), "none");
}

TEST(anUndoneAlbumIsLeftAlone) {
    Bench b;
    b.play();
    b.files->remove(kMount + "/Music/Album/cover.jpg");
    b.log->undone(b.log->saved().at(0).id);
    b.restart();
    b.play();
    CHECK(b.cover() == "none" && b.source->asked == "Album;");
    CHECK_EQ(b.said(), "A cover was undone here. Try Find Cover...");
}

// The user takes back a cover of the album while the search for it is under way.
TEST(undoneMeanwhile) {
    Bench b;
    b.play();
    b.files->remove(kMount + "/Music/Album/cover.jpg");
    b.source->silent = true;
    b.play();
    b.log->undone(b.log->saved().at(0).id);
    b.source->waiting(b.source->artwork, std::nullopt);
    b.settle();
    CHECK_EQ(b.cover(), "none");
}

TEST(oneAtATime) {
    Bench b;
    for (const char* f : {"Music/B", "Music/D"}) b.addAlbum(f);
    b.source->silent = true;
    b.play();
    b.play(Bench::track("Music/B", "B"));
    b.play(Bench::track("Music/D", "D"));
    CHECK_EQ(b.source->asked, "Album;");
    b.source->silent = false;
    b.source->waiting(b.source->artwork, std::nullopt);
    b.settle();
    CHECK_EQ(b.cover(), "C");
    CHECK_EQ(b.source->asked, "Album;D;");                         // of those that waited, the latest
}

TEST(foobar2000DoesntShowIt) {
    Bench b;
    b.addAlbum("Music/B");
    b.blind = true;
    b.play();
    CHECK_EQ(b.cover(), "C");
    CHECK(b.covers->state().find("cover.jpg") != std::string::npos);
    b.play(Bench::track("Music/B", "B"));
    CHECK_EQ(b.source->asked, "Album;");
    CHECK_EQ(b.log->saved().size(), 1u);                           // it can be undone
}

TEST(errorsInARow) {
    Bench b;
    b.files->setFreeSpace(3);
    for (int i = 0; i < 5; ++i) {
        const std::string name = "A" + std::to_string(i);
        b.addAlbum("Music/" + name);
        b.offer(name);
        b.play(Bench::track("Music/" + name, name));
        CHECK_EQ(b.cover("Music/" + name), "none");
    }
    CHECK_EQ(b.source->asked, "A0;A1;A2;");
    CHECK(b.said("Music/A0").starts_with("Not saved: "));
    CHECK(b.said("Music/A4").starts_with("Saving to this drive has failed several times"));
    CHECK(b.log->saved().empty());
}

// What can't be undone isn't saved.
TEST(theListCantBeRead) {
    Bench b;
    b.profile->addFile("/covers.json", "{}");
    b.profile->setUnreachable("/covers.json", true);
    b.play();
    CHECK(b.source->asked.empty() && b.cover() == "none");
    CHECK(b.covers->state().starts_with("They rest: the list of saved covers"));
}

TEST(theListCantBeWritten) {
    Bench b;
    b.addAlbum("Music/B");
    b.profile->setFreeSpace(3);
    b.play();
    CHECK(b.cover() == "C" && b.log->saved().size() == 1);
    b.play(Bench::track("Music/B", "B"));
    CHECK_EQ(b.source->asked, "Album;");
    CHECK(b.covers->state().starts_with("They rest: "));
}

// What was selected

struct Selection : Bench {
    explicit Selection(std::vector<std::string> names = {"A", "B", "D"}, int mode = 0) {
        settings->setInt("foo_jl_album_art.auto.mode", mode);
        for (const std::string& n : names) {
            addAlbum("Music/" + n);
            wanted.push_back(track("Music/" + n, n));
        }
        source->has = [](const std::string& album) { return album != "None"; };
    }
    bool begin() {
        return covers->lookFor(wanted, [this](const SelectedReport& r) {
            ++reports;
            report = r;
        });
    }
    void run() {
        CHECK(begin());
        settle();
    }
    void answer() {                                                // of the source, for the album it is asked about
        source->waiting(source->artwork, std::nullopt);
        settle();
    }
    std::vector<TrackInfo> wanted;
    SelectedReport report;
    int reports = 0;
};

TEST(selectedOnes) {
    Selection b({"A", "Has", "None", "D"});                        // the mode is off, and nothing plays
    b.files->addFile(kMount + "/Music/Has/cover.jpg", jpeg("Mine"));
    CHECK_EQ(b.covers->selected(), "");
    b.run();
    CHECK_EQ(b.source->asked, "A;None;D;");
    CHECK(b.cover("Music/A") == "C" && b.cover("Music/Has") == "Mine" && b.cover("Music/None") == "none" && b.cover("Music/D") == "C");
    CHECK_EQ(b.reports, 1);
    CHECK(b.report.all == 4 && b.report.done == 4 && b.report.saved == 2 && b.report.had == 1 && b.report.others.empty() && b.report.ended.empty());
    CHECK(b.report.unsure.size() == 1 && b.report.unsure.at(0).album == "None" && b.report.unsure.at(0).location == "mac-volume://ID/Music/None/01.flac");
    CHECK_EQ(b.log->saved().size(), 2u);                           // each can be undone
    CHECK_EQ(b.said("Music/None"), "No certain match. Try Find Cover...");
    CHECK_EQ(b.covers->selected(), "");
    CHECK_EQ(b.covers->state(), "Nothing is saved automatically");

    b.run();                                                       // those tried before are tried again
    CHECK_EQ(b.source->asked, "A;None;D;None;");
    CHECK(b.report.had == 3 && b.report.unsure.size() == 1 && b.reports == 2);
}

TEST(selectedOnesByTheSameRules) {
    Selection b({"Undone", "Intake", "Alone", "Picture", "B"});
    b.files->addFile(kMount + "/Music/Intake/.intake.json", "{}");
    b.files->addFile(kMount + "/Music/Picture/folder.png", jpeg("Mine"));
    storeSkipFolders(*b.settings, {"mac-volume://ID/Music/Alone"});
    b.settings->setInt("foo_jl_album_art.auto.mode", 2);
    b.play(Bench::track("Music/Undone", "Undone"));
    b.files->remove(kMount + "/Music/Undone/cover.jpg");
    b.log->undone(b.log->saved().at(0).id);
    b.source->asked.clear();
    b.run();
    CHECK_EQ(b.source->asked, "B;");
    CHECK(b.report.done == 5 && b.report.saved == 1);
    CHECK((b.report.others == std::map<std::string, int>{{"A cover was undone here. Try Find Cover...", 1}, {"Automatic covers leave this folder alone", 1}, {"Intake works on this folder", 1},
                                                         {"folder.png is there, but foobar2000 doesn't show it", 1}}));

    Selection mixed({"A", "B"});
    mixed.verdict = FolderVerdict{false, "Several albums in this folder", {}};
    mixed.run();
    CHECK((mixed.report.others == std::map<std::string, int>{{"Several albums in this folder", 2}}));

    Selection away({"A"});
    away.state = CoverState::Unreachable;
    away.run();
    CHECK((away.report.had == 0 && away.report.others == std::map<std::string, int>{{"The folder can't be read", 1}}));
}

TEST(selectedOnesNotAnswered) {
    Selection b({"A"});
    b.source->error = SourceError{};
    b.source->has = [](const std::string&) { return false; };
    b.run();
    b.run();                                                       // without a pause
    CHECK_EQ(b.source->asked, "A;A;");
    CHECK((b.report.unsure.empty() && b.report.others == std::map<std::string, int>{{"Not every source answered", 1}}));
}

TEST(oneSelectionAtATime) {
    Selection b;
    b.source->silent = true;
    b.run();
    CHECK_EQ(b.covers->selected(), "0 of 3, 0 saved");
    CHECK(!b.begin());
    b.answer();
    CHECK_EQ(b.covers->selected(), "1 of 3, 1 saved");
    CHECK_EQ(b.source->asked, "A;B;");                             // never two at once
}

TEST(stopTheSelectedOnes) {
    Selection b;
    b.covers->stopSelected();                                      // nothing to stop
    b.source->silent = true;
    b.run();
    b.answer();
    b.covers->stopSelected();
    CHECK_EQ(b.covers->selected(), "");
    CHECK(b.source->cancels > 0);
    b.answer();                                                    // too late
    CHECK(b.cover("Music/B") == "none" && b.cover("Music/D") == "none");
    CHECK_EQ(b.source->asked, "A;B;");
    CHECK(b.reports == 1 && b.report.ended == "Stopped" && b.report.done == 1 && b.report.saved == 1 && b.report.others.empty());

    Selection waits({"A", "B"});                                   // for its turn to write
    waits.beforeLook = [&](int n) { if (n == 3) waits.executor->stallLane("files", true); };
    waits.run();
    waits.covers->stopSelected();
    waits.executor->stallLane("files", false);
    waits.settle();
    CHECK(waits.cover("Music/A") == "none" && waits.source->asked == "A;");
    CHECK(waits.reports == 1 && waits.report.done == 0 && waits.report.ended == "Stopped");

    Selection written({"A", "B"});                                 // it was saved already: that counts
    written.beforeLook = [&](int n) { if (n == 4) written.covers->stopSelected(); };
    written.run();
    CHECK(written.cover("Music/A") == "C" && written.source->asked == "A;");
    CHECK(written.reports == 1 && written.report.saved == 1 && written.report.done == 1 && written.report.ended == "Stopped");
}

TEST(theOneThatPlaysGoesBetween) {
    Selection b({"A", "B"}, 2);
    b.addAlbum("Music/P");
    b.source->silent = true;
    b.run();
    b.play(Bench::track("Music/P", "P"));
    b.answer();
    CHECK_EQ(b.source->asked, "A;P;");
    b.covers->playing(std::nullopt);
    b.answer();
    b.answer();
    CHECK_EQ(b.source->asked, "A;P;B;");
    CHECK(b.cover("Music/P") == "C" && b.cover("Music/B") == "C");
    CHECK(b.reports == 1 && b.report.done == 2 && b.report.saved == 2);

    // Switched off, the one that plays ends, and the selected ones go on. And a stop leaves the one that plays alone.
    for (const bool off : {true, false}) {
        Selection c({"A", "B"}, 2);
        c.addAlbum("Music/P");
        c.source->silent = true;
        c.play(Bench::track("Music/P", "P"));
        c.run();
        if (off) {
            c.settings->setInt("foo_jl_album_art.auto.mode", 0);
            c.covers->settingsChanged();
        } else c.covers->stopSelected();
        c.settle();
        CHECK_EQ(c.source->asked, off ? "P;A;" : "P;");
        CHECK_EQ(c.reports, off ? 0 : 1);
        c.answer();
        CHECK_EQ(c.cover("Music/P"), off ? "none" : "C");
        CHECK_EQ(c.cover("Music/A"), off ? "C" : "none");
    }
}

TEST(theModeChangesMeanwhile) {
    Selection b({"A", "B"}, 2);
    b.covers->playing(std::nullopt);
    b.source->silent = true;
    b.run();
    b.settings->setInt("foo_jl_album_art.auto.mode", 0);           // the selected ones don't mind
    b.covers->settingsChanged();
    b.answer();
    CHECK_EQ(b.cover("Music/A"), "C");
    b.settings->setInt("foo_jl_album_art.auto.mode", 2);
    b.addAlbum("Music/P");
    b.play(Bench::track("Music/P", "P"));                          // waits, and is off before its turn comes
    b.settings->setInt("foo_jl_album_art.auto.mode", 0);
    b.answer();
    CHECK(b.source->asked == "A;B;" && b.cover("Music/P") == "none" && b.report.saved == 2);
}

// What keeps every album from a cover ends it, and is told once.
TEST(theSelectedOnesCantGoOn) {
    const auto ended = [](Selection& b, std::string_view why, std::size_t done) {
        b.run();
        CHECK(b.report.ended.starts_with(why) && b.report.done == done && b.report.others.empty() && b.reports == 1);
    };
    Selection offline;
    offline.files->addFile(kMount + "/Music/A/cover.jpg", jpeg("Mine"));
    offline.online = false;
    ended(offline, "There is no network", 1);
    CHECK(offline.source->asked.empty() && offline.report.had == 1);

    Selection nobody;
    nobody.ids.clear();
    ended(nobody, "No source to ask", 0);

    Selection folders;
    folders.settings->setString("foo_jl_album_art.auto.skip_folders", "nonsense");
    ended(folders, "Nothing is saved: the list of folders", 0);

    Selection list;
    list.profile->addFile("/covers.json", "{}");
    list.profile->setUnreachable("/covers.json", true);
    ended(list, "Nothing is saved: the list of saved covers", 0);

    Selection blind;
    blind.blind = true;
    ended(blind, "Nothing more is saved until foobar2000 starts again: it doesn't show cover.jpg", 1);
    CHECK(blind.report.saved == 1 && blind.source->asked == "A;");
    CHECK(blind.begin());
    blind.settle();
    CHECK(blind.reports == 2 && blind.report.done == 0 && blind.report.ended.starts_with("Nothing is saved until foobar2000 starts again") && blind.source->asked == "A;");
}

TEST(quitEndsTheSelectedOnes) {
    Selection b;
    b.source->silent = true;
    b.run();
    b.covers->quit();
    b.answer();
    CHECK(b.cover("Music/A") == "none" && b.source->asked == "A;" && b.reports == 0);
    CHECK(!b.begin());

    Selection last({"A"});                                         // it has just ended
    last.source->silent = true;
    last.run();
    last.covers->stopSelected();
    last.covers->quit();
    last.settle();
    CHECK_EQ(last.reports, 0);
}

TEST(quit) {
    Bench b;
    b.source->silent = true;
    b.play();
    b.covers->quit();
    b.source->waiting(b.source->artwork, std::nullopt);
    b.play();
    b.gate.close();
    CHECK_EQ(b.cover(), "none");
    CHECK_EQ(b.source->asked, "Album;");

    Bench waits;                                                   // for its ten seconds
    waits.play(Bench::track(), 5s);
    waits.covers->quit();
    waits.executor->advance(1h);
    waits.settle();
    CHECK_EQ(waits.looks, 0);

    Bench writes;                                                  // for its turn to write
    writes.beforeLook = [&](int n) { if (n == 3) writes.executor->stallLane("files", true); };
    writes.play();
    writes.covers->quit();
    writes.executor->stallLane("files", false);
    writes.gate.close();
    writes.settle();
    CHECK_EQ(writes.cover(), "none");
}

}  // namespace
