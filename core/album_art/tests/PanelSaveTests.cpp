#include "album_art/PanelSave.h"
#include "album_art/PanelSearch.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::album_art;

namespace {

std::string name(const AnyPicture& p) { return *static_cast<const std::string*>(p.get()); }
ChosenPicture chosen(RemoteType type, std::string picture, PictureFormat format = PictureFormat::Jpeg) {
    ChosenPicture c;
    c.artwork.type = type;
    c.picture.bytes = std::make_shared<const Bytes>(picture.begin(), picture.end());   // whatever it is, it is written as it is
    c.picture.format = format;
    c.shown = std::make_shared<const std::string>(std::move(picture));
    return c;
}

// A file of n bytes is n00 pixels wide.
struct Codec final : ImageCodec {
    Result<Size> readSize(ByteView file) override { return file.size() == 1 ? Result<Size>(Error{ErrorKind::Malformed}) : Size{static_cast<double>(file.size() * 100), 200}; }
    Result<Image> decode(ByteView, int) override { return Error{}; }
    Result<Bytes> encodeJpeg(const Image&, double) override { return Error{}; }
    Result<Bytes> encodePng(const Image&) override { return Error{}; }
};

// All that happens, in order.
struct Story : SavePanel, SaveHost, WriteHost, ArtHost, Log {
    explicit Story(path::Style s = path::Style::Posix)
        : style(s), files(std::make_shared<MemoryFiles>(clock, s)) {
        playing = info(s == path::Style::Windows ? "C:\\Music\\Album\\song.mp3" : "/Music/Album/song.mp3");
        files->addFolder(*playing->folder);
    }
    TrackInfo info(const std::string& file) const { return completed({}, file, style); }
    void note(const std::string& line) { lines += line + "\n"; }
    void onLane() const { CHECK(!executor->onMain()); }

    std::optional<TrackInfo> track() override { return playing; }
    void closeSearch(std::uint64_t search, bool forget) override {
        CHECK_EQ(search, 7u);
        note(forget ? "hide\nforget" : "hide");
        if (closes) closes(forget);
    }
    void showSaved(const AnyPicture& p) override { note("shows " + name(p)); }

    void ask(SaveQuestion q, std::function<void(std::optional<std::uint64_t>)> answered) override {
        CHECK(executor->onMain());
        std::string buttons;
        for (const std::string& b : q.prompt.buttons) buttons += " [" + b + "]";
        note((q.prompt.warning ? "! " : "") + q.prompt.title + ": " + q.prompt.message + buttons);
        for (const auto& t : q.ticks) {
            note(std::string(t.on ? "[x] " : "[ ] ") + t.title + (t.enabled ? "" : " (off)"));
            CHECK(t.box.x >= 0 && t.box.y >= 0 && t.box.right() <= SaveQuestion::kTicksSize.w && t.box.bottom() <= SaveQuestion::kTicksSize.h);
        }
        CHECK_EQ(q.prompt.cancel, 1);
        question = std::move(answered);
    }
    void askFile(SavePlace p, bool onWindow, std::function<void(std::optional<std::string>)> answered) override {
        note(p.title + (onWindow ? " on the window: " : " by itself: ") + p.name + " in " + p.folder.value_or("-"));
        file = std::move(answered);
    }
    std::optional<std::string> askFolder(SavePlace p) override {
        note(p.title + " in " + p.folder.value_or("-"));
        return folder;
    }
    void tell(const Prompt& p) override { note((p.warning ? "! " : "") + p.title + ": " + p.message); }

    bool hasTrash(const std::string&) override { onLane(); return trash; }
    Result<std::string> moveToTrash(const std::string& f) override {
        onLane();
        if (!trash || trashFails) return Error{ErrorKind::Failed};
        note("trash " + f);
        files->remove(f);
        return std::string("/Trash/x");
    }
    bool writable(const std::string&) override { onLane(); return songWritable; }
    bool tagsTakePictures(const std::string&) override { onLane(); return tagsTake; }
    EmbedReport embed(const std::string& f, RemoteType type, ByteView data, WriteGate::Turn& turn) override {
        onLane();
        CHECK(turn.begin());
        note("tags of " + f + ": " + remoteTypeName(type) + " " + std::string(data.begin(), data.end()));
        if (embedAnswers.empty()) return {};
        const EmbedReport first = embedAnswers.front();
        embedAnswers.erase(embedAnswers.begin());
        return first;
    }
    void artSaved(const TrackInfo& t, std::vector<SavedFile> files, std::function<void(std::vector<ShownInstead>)> answered) override {
        CHECK(executor->onMain());
        CHECK_EQ(t.location, (searched ? *searched : playing.value_or(t)).location);
        note("refresh");
        for (const SavedFile& f : files) refreshed.push_back(std::string(artworkTypeName(f.type)) + " " + f.file);
        answered(instead);
    }
    void line(std::string_view text) override { CHECK(text.find("Music") == text.npos); note("log: " + std::string(text)); }

    // On the story, which outlives the save. For the track that plays, unless another was searched for.
    void save(std::vector<ChosenPicture> pictures) {
        const std::shared_ptr<Story> self(std::shared_ptr<void>(), this);
        savePictures(std::move(pictures), searched ? *searched : playing.value(), 7,
                     {.panel = self, .host = self, .writer = self, .art = self, .files = files, .covers = covers, .codec = std::make_shared<Codec>(), .settings = settings, .executor = executor, .clock = clock, .log = self, .gate = gate}, style);
        executor->runAll();
    }
    std::string look() { return std::exchange(lines, {}); }
    void answers(std::optional<std::uint64_t> options) { std::exchange(question, nullptr)(options); executor->runAll(); }
    void gives(std::optional<std::string> f) { std::exchange(file, nullptr)(std::move(f)); executor->runAll(); }
    void remembers(SaveManual where) { storeSaveManual(*settings, where); }

    void addOld(const std::string& file, std::string_view text = "old") { files->addFile(at(file), text); }
    std::string at(const std::string& file) const { return path::join(playing->folder.value_or("/Music/Album"), file, style); }
    std::string has(const std::string& file) const { return files->textAt(at(file)).value_or("-"); }
    // Nothing can be written there.
    void lock(const std::string& f) { files->setUnreachable(f, true); }

    path::Style style;
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<MemoryFiles> files;
    std::shared_ptr<MemoryFiles> profile = std::make_shared<MemoryFiles>();
    std::shared_ptr<CoverLog> covers = std::make_shared<CoverLog>(profile, "/covers.json", executor, path::Style::Posix);
    std::shared_ptr<SettingsStore> settings = makeMemorySettings();
    WriteGate gate{executor->makeLane("files", Priority::Utility)};
    std::optional<TrackInfo> playing, searched;
    std::function<void(bool)> closes;
    std::string lines;
    std::function<void(std::optional<std::uint64_t>)> question;
    std::function<void(std::optional<std::string>)> file;
    std::optional<std::string> folder;
    std::vector<EmbedReport> embedAnswers;
    std::vector<ShownInstead> instead;
    std::vector<std::string> refreshed;
    bool songWritable = true, tagsTake = true, trash = true, trashFails = false;
};

const std::string kTicks = "[x] Save to album folder\n[ ] Embed in audio file\n[ ] Remember my choice\n";
const std::string kClosed = "hide\nforget\n";
const std::string kAskBack = "! Save picture: As \"back.jpg\" in \"Album\" [Save] [Cancel]\n" + kTicks;
const std::string kAskCover = "! Save cover: As \"cover.jpg\" in \"Album\" [Save] [Cancel]\n" + kTicks;

TEST(one) {
    Story s;
    s.save({chosen(RemoteType::Front, "F")});
    CHECK_EQ(s.look(), kAskCover);
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to cover.jpg\nshows F\nrefresh\n");
    CHECK_EQ(s.has("cover.jpg"), "F");

    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kAskBack);
    s.answers(std::nullopt);
    CHECK_EQ(s.look(), "");                                        // the results stay, and the search goes on
    CHECK_EQ(s.has("back.jpg"), "-");

    s.save({chosen(RemoteType::Back, "B")});
    s.look();
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to back.jpg\ntags of /Music/Album/song.mp3: Back B\nlog: Embedded Back Cover artwork in song.mp3\nshows B\nrefresh\n");
    s.save({chosen(RemoteType::Disc, "D")});
    s.look();
    s.answers(kSaveToTags);
    CHECK_EQ(s.look(), kClosed + "tags of /Music/Album/song.mp3: Disc D\nlog: Embedded Disc artwork in song.mp3\nshows D\nrefresh\n");
    CHECK_EQ(s.has("disc.jpg"), "-");
    s.save({chosen(RemoteType::Disc, "D")});
    s.look();
    s.answers(0);
    CHECK_EQ(s.look(), kClosed);
}

TEST(whatFoobar2000ShowsAfterIt) {
    Story s;
    s.instead = {{ArtworkType::Front, ""}};
    s.remembers(SaveManual::Folder);
    s.save({chosen(RemoteType::Front, "F")});
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to cover.jpg\nshows F\nrefresh\nArtwork Saved: Saved cover.jpg. foobar2000 still shows the picture in the file's tags.\n");
    CHECK_EQ(s.refreshed, (std::vector<std::string>{"Front Cover /Music/Album/cover.jpg"}));

    s.instead = {{ArtworkType::Back, "rear.png"}};
    s.save({chosen(RemoteType::Back, "B")});
    CHECK(s.look().ends_with("Artwork Saved: Saved back.jpg. foobar2000 still shows rear.png.\n"));

    s.instead = {{ArtworkType::Disc, ""}, {ArtworkType::Icon, "own.png"}, {ArtworkType::Artist, ""}};
    s.refreshed.clear();
    s.save({chosen(RemoteType::Disc, "D"), chosen(RemoteType::Icon, "I"), chosen(RemoteType::Artist, "A"), chosen(RemoteType::Booklet, "K")});
    CHECK(s.look().ends_with("foobar2000 still shows the pictures in the file's tags (Disc and Artist) and own.png.\n"));
    CHECK_EQ(s.refreshed.size(), 3u);                              // it shows no booklets

    // The one in the tags is the same
    Story both;
    both.remembers(SaveManual::Both);
    both.instead = {{ArtworkType::Front, ""}};
    both.save({chosen(RemoteType::Front, "F")});
    CHECK(both.look().ends_with("shows F\nrefresh\n"));
    both.embedAnswers = {{EmbedOutcome::SdkError, "Reason"}};
    both.save({chosen(RemoteType::Back, "B")});
    both.instead = {{ArtworkType::Disc, ""}};
    both.embedAnswers = {{EmbedOutcome::SdkError, "Reason"}};
    both.save({chosen(RemoteType::Disc, "D")});
    CHECK(both.look().ends_with("! Artwork Partially Saved: Saved disc.jpg. Not embedded: Reason. foobar2000 still shows the picture in the file's tags.\n"));
}

TEST(theListOfSavedCovers) {
    Story s;
    s.remembers(SaveManual::Both);
    s.save({chosen(RemoteType::Front, "F"), chosen(RemoteType::Back, "B")});
    const auto all = s.covers->saved();                            // the embedded ones aren't in it
    CHECK_EQ(all.size(), 2u);
    CHECK_EQ(all.at(1).file, "cover.jpg");
    CHECK_EQ(all.at(1).folder(), "/Music/Album");
    CHECK(all.at(1).by == SavedBy::Hand && all.at(1).size == 1 && all.at(1).old.empty());
    CHECK(all.at(0).type == RemoteType::Back);

    // What it replaced, where a Trash is and where none is
    s.look();
    s.save({chosen(RemoteType::Front, "G")});
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.has("cover.jpg"), "G");
    CHECK_EQ(s.covers->saved().at(0).old.size(), 1u);
    CHECK(s.covers->saved().at(0).old.at(0).trash && s.covers->saved().at(0).old.at(0).now == "/Trash/x" && s.covers->saved().at(0).old.at(0).name == "cover.jpg");
    s.trash = false;
    s.save({chosen(RemoteType::Front, "H")});
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK(!s.covers->saved().at(0).old.at(0).trash);
    CHECK_EQ(s.has(s.covers->saved().at(0).old.at(0).now), "G");

    // Not saved, and a list that can't be written, which spoils no save
    const std::size_t before = s.covers->saved().size();
    s.remembers(SaveManual::Folder);
    s.lock(*s.playing->folder);
    s.save({chosen(RemoteType::Disc, "D")});
    CHECK_EQ(s.covers->saved().size(), before);
    s.files->setUnreachable(*s.playing->folder, false);
    s.profile->setUnreachable("/", true);
    s.look();
    s.save({chosen(RemoteType::Icon, "I")});
    CHECK_EQ(s.has("icon.jpg"), "I");
    CHECK(s.look().find("log: The list of saved covers can't be written") != std::string::npos);
}

TEST(savedSomewhereElse) {
    Story s;
    s.files->addFolder("/Else");
    s.lock("/Music/Album");
    s.remembers(SaveManual::Folder);
    s.save({chosen(RemoteType::Front, "F")});
    s.gives("/Else/mine.jpg");
    CHECK(s.look().find("\nrefresh\n") != std::string::npos);
    CHECK(s.refreshed.empty());                                    // nothing in the album has changed
}

// The disk may take its time.
TEST(nothingWaitsForTheDisk) {
    Story s;
    s.executor->stallLane("files", true);
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "");
    s.executor->stallLane("files", false);
    s.executor->runAll();
    CHECK_EQ(s.look(), kAskBack);
    s.executor->stallLane("files", true);
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), kClosed);
    CHECK_EQ(s.has("back.jpg"), "-");
    s.gate.close();                                                // the quit comes first
    s.executor->stallLane("files", false);
    s.executor->runAll();
    CHECK_EQ(s.look(), "");
    CHECK_EQ(s.has("back.jpg"), "-");
}

struct SilentSearch final : OnlineSearch {
    void search(const TrackInfo&) override {}
    void setAlbum(std::optional<AlbumFacts>) override {}
    void cancel() override {}
};
struct Footer final : PanelFooter {
    void searchStarted() override { says = "started"; }
    void searching(std::optional<std::string> message) override { says = message.value_or(""); }
    void setNote(std::string) override {}
    void showThumbnails(std::vector<FooterThumbnail> thumbnails) override { says = std::to_string(thumbnails.size()) + " small pictures"; }
    void showError(std::optional<std::string>) override {}
    void showPassingError(std::optional<std::string>) override {}
    void hide() override { says = "hidden"; }
    std::string says = "hidden";
};
struct Small final : PanelSearch::Client {
    FooterThumbnail thumbnail(SharedBytes) override { return {}; }
};

struct NoAlbum final : AlbumReader {
    void read(const TrackInfo&, std::function<void(std::optional<AlbumFacts>)>) override {}
    void stop() override {}
};

// A search in the panel that may start while a save waits for the disk
struct Searched : Story {
    Searched() {
        http->setAnswer([](const HttpRequest&) -> Result<HttpResponse> { return Error{ErrorKind::Failed}; });   // that is shown too
        search = std::make_unique<PanelSearch>([this](SearchEvents e) { events = std::move(e); return std::make_shared<SilentSearch>(); },
                                               std::make_shared<PictureLoader>(http, executor, std::make_shared<Codec>()), footer, std::make_shared<Small>(), std::make_shared<NoAlbum>());
    }
    void find(const std::string& album) {
        TrackInfo t;
        t.artist = "x";
        t.album = album;
        search->start(t);
        RemoteArtwork a;
        a.thumbnailUrl = "https://a.example/" + album;
        events.found({a});
        http->deliverAll();
        executor->runMain();
    }
    std::string panel() const { return search->track().album + ": " + std::to_string(search->results().size()) + ", " + footer.says; }
    void savesFromIt() {
        closes = [this, id = search->id()](bool forget) { search->close(id, forget); };
        save({chosen(RemoteType::Back, "B")});
    }
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    Footer footer;
    SearchEvents events;
    std::unique_ptr<PanelSearch> search;
};

TEST(anotherSearchDuringTheSave) {
    Searched s;
    s.find("Album");
    CHECK_EQ(s.panel(), "Album: 1, 1 small pictures");
    s.savesFromIt();
    CHECK_EQ(s.panel(), "Album: 1, 1 small pictures");
    s.executor->stallLane("files", true);
    s.answers(kSaveToFolder);
    CHECK_EQ(s.panel(), "Album: 0, hidden");                       // nothing to choose from twice
    s.find("Next");
    s.executor->stallLane("files", false);
    s.executor->runAll();
    CHECK_EQ(s.has("back.jpg"), "B");
    CHECK_EQ(s.panel(), "Next: 1, 1 small pictures");
}

TEST(anotherSearchBeforeTheQuestion) {
    Searched s;
    s.find("Album");
    s.executor->stallLane("files", true);
    s.savesFromIt();
    s.find("Next");
    s.executor->stallLane("files", false);
    s.executor->runAll();
    s.answers(kSaveToFolder);
    CHECK_EQ(s.has("back.jpg"), "B");
    CHECK_EQ(s.panel(), "Next: 1, 1 small pictures");
}

TEST(theNameIsASetting) {
    Story s;
    s.settings->setInt("foo_jl_album_art.save.name", 2);
    s.save({chosen(RemoteType::Front, "F")});
    CHECK(s.look().starts_with("! Save cover: As \"folder.jpg\" in \"Album\""));
    s.answers(kSaveToFolder);
    CHECK_EQ(s.has("folder.jpg"), "F");
}

TEST(whetherTheTagsCanTakeIt) {
    Story s;
    s.songWritable = false;
    s.save({chosen(RemoteType::Back, "B")});
    CHECK(s.look().find("[ ] Embed in audio file (file not writable) (off)\n") != std::string::npos);
    s.songWritable = true;
    s.save({chosen(RemoteType::Booklet, "B")});
    CHECK(s.look().find("[ ] Embed in audio file (no place in tags) (off)\n") != std::string::npos);
    s.tagsTake = false;
    s.save({chosen(RemoteType::Back, "B")});
    CHECK(s.look().find("[ ] Embed in audio file (format not supported) (off)\n") != std::string::npos);
    s.tagsTake = true;
    s.playing = s.info("/Music/Album/song.wav");                   // foobar2000 says it, not the name
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kAskBack);
}

// They used to go over the front cover.
TEST(noBookletInTheTags) {
    Story s;
    s.remembers(SaveManual::Both);
    s.save({chosen(RemoteType::Booklet, "K")});
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to booklet.jpg\nshows K\nrefresh\n! Artwork Partially Saved: Saved booklet.jpg. Not embedded: tags have no place for it.\n");
    s.remembers(SaveManual::Tags);
    s.save({chosen(RemoteType::Other, "O")});
    CHECK_EQ(s.look(), kClosed + "! Artwork Not Saved: Not embedded: tags have no place for it.\n");
}

TEST(remembered) {
    Story s;
    s.save({chosen(RemoteType::Back, "B")});
    s.answers(kSaveToFolder | kSaveRemember);
    CHECK_EQ(s.settings->getInt("foo_jl_album_art.save.manual", -1), 1);
    s.look();
    s.save({chosen(RemoteType::Disc, "D")});
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to disc.jpg\nshows D\nrefresh\n");
    CHECK(!s.question);
    s.save({chosen(RemoteType::Front, "F"), chosen(RemoteType::Icon, "I")});
    CHECK_EQ(s.look(), "hide\nlog: Saved artwork to cover.jpg\nlog: Saved artwork to icon.jpg\nrefresh\nArtwork Saved: Saved cover.jpg and icon.jpg.\n");
    s.lock("/Music/Album");
    s.save({chosen(RemoteType::Artist, "A")});
    CHECK_EQ(s.look(), kClosed + "log: Failed to save artwork to artist.jpg: the folder can't be reached\nSave Artwork by itself: artist.jpg in /Music/Album\n");
    s.gives(std::nullopt);
    CHECK_EQ(s.look(), "");
}

TEST(aChoiceOfNothingIsNotRemembered) {
    Story s;
    s.save({chosen(RemoteType::Back, "B")});
    s.look();
    s.answers(kSaveRemember);
    CHECK_EQ(s.look(), kClosed);
    CHECK(storedSaveManual(*s.settings) == SaveManual::Ask);
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kAskBack);
}

const std::string kToTrash = "\n\nThe old picture goes to the Trash. [Replace] [Cancel]\n";

TEST(replacingAlwaysAsks) {
    Story s;
    s.remembers(SaveManual::Both);
    s.addOld("back.jpg");
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "! Save picture: As \"back.jpg\" in \"Album\"\n\nThis folder already has back.jpg (300 x 200). Replace it?" + kToTrash +
                       "[x] Save to album folder\n[x] Embed in audio file\n[ ] Remember my choice\n");
    s.answers(std::nullopt);
    CHECK_EQ(s.look(), "");
    CHECK_EQ(s.has("back.jpg"), "old");
    s.save({chosen(RemoteType::Back, "B")});
    s.look();
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), kClosed + "trash /Music/Album/old-back.jpg\nlog: Saved artwork to back.jpg\nshows B\nrefresh\n");   // as it was said
    CHECK_EQ(s.has("back.jpg"), "B");

    s.remembers(SaveManual::Tags);                                 // replaces no file
    s.save({chosen(RemoteType::Back, "B")});
    CHECK(s.look().starts_with(kClosed + "tags of "));
    s.remembers(SaveManual::Folder);
    s.save({chosen(RemoteType::Disc, "D")});
    CHECK(!s.question);
    CHECK_EQ(s.has("disc.jpg"), "D");
}

// Of all names and kinds, as foobar2000 might show them.
TEST(allThatGoAreNamed) {
    Story s;
    s.remembers(SaveManual::Folder);
    s.addOld("cover.png");
    s.addOld("Folder.jpg", "xxxxxx");
    s.save({chosen(RemoteType::Front, "F")});
    CHECK_EQ(s.look(), "! Save cover: As \"cover.jpg\" in \"Album\"\n\nThis folder already has Folder.jpg (600 x 200) and cover.png (300 x 200). Replace both?\n\n"
                       "The old pictures go to the Trash. [Replace] [Cancel]\n" + kTicks);
    s.addOld("front.gif", "x");                                    // it can't be read
    s.save({chosen(RemoteType::Front, "F")});
    CHECK(s.look().find("This folder already has Folder.jpg (600 x 200), cover.png (300 x 200) and front.gif. Replace all?") != std::string::npos);
    s.answers(kSaveToFolder);
    CHECK_EQ(s.has("cover.jpg"), "F");
    CHECK_EQ(s.files->paths().size(), 3u);                         // with the folders
}

TEST(aDriveWithoutATrash) {
    Story s;
    s.trash = false;
    s.addOld("cover.jpg");
    s.addOld("old-cover.jpg", "older");
    s.save({chosen(RemoteType::Front, "F")});
    CHECK(s.look().find("This drive has no Trash: the old picture stays in the folder as old-cover-2.jpg. [Replace]") != std::string::npos);
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK(s.look().ends_with("shows F\nrefresh\nArtwork Saved: Saved cover.jpg. The old picture was kept as old-cover-2.jpg. Embedded in \"song.mp3\".\n"));
    CHECK_EQ(s.has("old-cover-2.jpg"), "old");
    CHECK_EQ(s.has("old-cover.jpg"), "older");

    s.addOld("front.png");
    s.save({chosen(RemoteType::Front, "G")});
    CHECK(s.look().find("the old pictures stay in the folder as old-cover-3.jpg and old-cover.png.") != std::string::npos);
    s.embedAnswers = {{EmbedOutcome::FileNotWritable, "the file is read-only"}};
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK(s.look().ends_with("! Artwork Partially Saved: Saved cover.jpg. The old pictures were kept as old-cover-3.jpg and old-cover.png. Not embedded: the file is read-only.\n"));
}

TEST(theTrashRefusesAfterAll) {
    Story s;
    s.trashFails = true;
    s.addOld("cover.jpg");
    s.save({chosen(RemoteType::Front, "F")});
    CHECK(s.look().find("goes to the Trash") != std::string::npos);
    s.answers(kSaveToFolder);
    CHECK(s.look().ends_with("Artwork Saved: Saved cover.jpg. The old picture was kept as old-cover.jpg.\n"));
}

TEST(anEmptyOne) {
    Story s;
    s.trash = false;
    s.addOld("cover.jpg", "");
    s.save({chosen(RemoteType::Front, "F")});
    CHECK_EQ(s.look(), "! Save cover: As \"cover.jpg\" in \"Album\"\n\ncover.jpg is empty. Replace it? [Replace] [Cancel]\n" + kTicks);
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to cover.jpg\nshows F\nrefresh\n");
    CHECK_EQ(s.has("old-cover.jpg"), "-");
    s.addOld("cover.jpg", "");
    s.addOld("front.jpg");
    s.save({chosen(RemoteType::Front, "F")});
    CHECK(s.look().find("already has cover.jpg (empty) and front.jpg (300 x 200). Replace both?\n\nThis drive has no Trash: the old picture stays in the folder as ") != std::string::npos);
}

// It is there since the question.
TEST(aPictureThatCameMeanwhile) {
    Story s;
    s.save({chosen(RemoteType::Front, "F")});
    s.look();
    s.addOld("front.png");
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), kClosed + "log: Failed to save artwork to cover.jpg: there is a picture already\n"
                       "! Save cover: As \"cover.jpg\" in \"Album\"\n\nThis folder already has front.png (300 x 200). Replace it?" + kToTrash);   // without the ticks
    s.answers(0);
    CHECK_EQ(s.look(), "trash /Music/Album/old-cover.png\nlog: Saved artwork to cover.jpg\ntags of /Music/Album/song.mp3: Front F\n"
                       "log: Embedded Front Cover artwork in song.mp3\nshows F\nrefresh\n");

    s.save({chosen(RemoteType::Back, "B")});
    s.addOld("back.png");
    s.answers(kSaveToFolder);
    s.look();
    s.answers(std::nullopt);
    CHECK_EQ(s.look(), "");
    CHECK_EQ(s.has("back.jpg"), "-");
    CHECK_EQ(s.has("back.png"), "old");
}

TEST(anotherPlace) {
    Story s;
    s.files->addFolder("/Else");
    s.lock("/Locked");
    const auto begin = [&](std::uint64_t options) {
        s.save({chosen(RemoteType::Back, "B")});
        s.lock("/Music/Album");
        s.answers(options);
        CHECK(s.look().ends_with("log: Failed to save artwork to back.jpg: the folder can't be reached\nSave Artwork on the window: back.jpg in /Music/Album\n"));
    };
    begin(kSaveToFolder);
    s.gives("/Else/b.jpg");
    CHECK_EQ(s.look(), "log: Saved artwork to b.jpg\nshows B\nrefresh\n");
    CHECK_EQ(s.files->textAt("/Else/b.jpg").value_or(""), "B");
    begin(kSaveToFolder | kSaveToTags);
    s.gives("/Else/b.jpg");
    CHECK(s.look().find("tags of /Music/Album/song.mp3: Back B\n") != std::string::npos);
    begin(kSaveToFolder | kSaveToTags);
    s.gives(std::nullopt);
    CHECK_EQ(s.look(), "");                                        // the tags neither
    begin(kSaveToFolder);
    s.gives("/Locked/b.jpg");
    CHECK_EQ(s.look(), "log: Failed to save artwork to b.jpg: the folder can't be reached\n! Artwork Not Saved: Not saved: b.jpg (the folder can't be reached).\n");
}

// A folder that can't be read isn't an empty one, but the question comes all the same: the write says why it can't.
TEST(aFolderThatHasGone) {
    Story s;
    s.addOld("back.jpg");
    s.lock("/Music/Album");
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kAskBack);
    s.files->setUnreachable("/Music/Album", false);
    s.answers(kSaveToFolder);
    CHECK(s.look().find("Replace it?") != std::string::npos);      // it is back, and nothing is replaced unasked
    CHECK_EQ(s.has("back.jpg"), "old");
}

// The old one lies under another name. Then no other place is asked for, as the user has to know that first.
TEST(theOldOneCantGetItsNameBack) {
    Story s;
    s.addOld("cover.png");
    s.save({chosen(RemoteType::Front, "F")});
    s.look();
    s.files->failCall(5, Error{ErrorKind::NoSpace});               // two lists, the hidden file, the old name, the new one
    s.files->failCall(6, Error{ErrorKind::Denied});
    s.answers(kSaveToFolder);
    CHECK(s.look().ends_with("\n! Artwork Not Saved: Not saved: cover.jpg (there is no space left; cover.png is called old-cover.png now).\n"));
}

TEST(theTagsFail) {
    Story s;
    s.embedAnswers = {{EmbedOutcome::SdkError, "Reason."}};
    s.save({chosen(RemoteType::Back, "B")});
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK(s.look().ends_with("tags of /Music/Album/song.mp3: Back B\nlog: Embedding Back Cover artwork failed: Reason.\n"
                             "shows B\nrefresh\n! Artwork Partially Saved: Saved back.jpg. Not embedded: Reason.\n"));
}

// The name follows the picture, for the question too.
TEST(aPngStaysOne) {
    Story s;
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    CHECK_EQ(s.look(), "! Save picture: As \"back.png\" in \"Album\" [Save] [Cancel]\n" + kTicks);
    s.answers(kSaveToFolder);
    CHECK_EQ(s.has("back.png"), "B");
    s.playing = s.info("http://radio.example/x");
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    s.answers(0);
    CHECK(s.look().ends_with("Save Artwork on the window: cover.png in -\n"));
}

// Its old one goes: foobar2000 might have gone on showing it.
TEST(oneOfAnotherKindIsReplaced) {
    Story s;
    s.addOld("back.jpg");
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    CHECK(s.look().find("This folder already has back.jpg (300 x 200). Replace it?") != std::string::npos);
    s.answers(kSaveToFolder);
    CHECK_EQ(s.has("back.jpg"), "-");
    CHECK_EQ(s.has("back.png"), "B");
}

TEST(aTrackWithoutAFolder) {
    const std::string elsewhere = "! Save picture: This track isn't in a folder on a disk, so its cover can only be saved elsewhere. [Save As...] [Cancel]\n";
    Story s;
    s.files->addFolder("/Else");
    s.playing = s.info("http://radio.example/x");
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), elsewhere);                                 // and no ticks
    s.answers(std::nullopt);
    CHECK_EQ(s.look(), "");
    s.save({chosen(RemoteType::Back, "B")});
    s.look();
    s.answers(0);
    CHECK_EQ(s.look(), kClosed + "Save Artwork on the window: cover.jpg in -\n");
    s.gives("/Else/mine.jpg");
    CHECK_EQ(s.look(), "log: Saved artwork to mine.jpg\nshows B\nrefresh\n");
    s.remembers(SaveManual::Both);                                 // to the album folder: there is none, and no file for the tags
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kClosed + "Save Artwork by itself: cover.jpg in -\n");
    s.gives("/Else/mine.jpg");
    CHECK(s.look().find("tags of") == std::string::npos);
    s.remembers(SaveManual::Tags);
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), elsewhere);

    s.folder = "/Else";
    s.save({chosen(RemoteType::Front, "F"), chosen(RemoteType::Back, "B")});
    CHECK(s.look().starts_with("! Save 2 pictures: This track isn't in a folder on a disk, so its pictures can only be saved elsewhere."));
    s.answers(0);
    CHECK_EQ(s.look(), "hide\nChoose folder for 2 remaining images in -\nlog: Saved artwork to cover.jpg\nlog: Saved artwork to back.jpg\nrefresh\nArtwork Saved: Saved cover.jpg and back.jpg.\n");
}

// mac-volume:// is what foobar2000 calls it, and the disk another name.
TEST(onAVolumeThatTheHostNames) {
    Story s;
    s.playing = completed({}, "mac-volume://ABC/Album/song.mp3", path::Style::Posix, "/Volumes/music/Album/song.mp3");
    s.files->addFolder("/Volumes/music/Album");
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kAskBack);
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to back.jpg\ntags of mac-volume://ABC/Album/song.mp3: Back B\nlog: Embedded Back Cover artwork in song.mp3\nshows B\nrefresh\n");
    CHECK_EQ(s.files->textAt("/Volumes/music/Album/back.jpg").value_or(""), "B");
}

TEST(nothingChosen) {
    Story s;
    s.save({});
    CHECK_EQ(s.look(), "");
}

// The panel shows another track by now, or none.
TEST(intoTheAlbumThatWasSearchedFor) {
    Story s;
    s.searched = s.playing;
    s.playing = s.info("/Music/Next/song.mp3");
    s.files->addFolder("/Music/Next");
    s.save({chosen(RemoteType::Back, "B")});
    s.look();
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to back.jpg\ntags of /Music/Album/song.mp3: Back B\nlog: Embedded Back Cover artwork in song.mp3\nrefresh\n");   // the picture isn't the other one's
    CHECK_EQ(s.files->textAt("/Music/Album/back.jpg").value_or(""), "B");
    CHECK_EQ(s.has("back.jpg"), "-");
    s.playing.reset();
    s.save({chosen(RemoteType::Disc, "D")});
    s.look();
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to disc.jpg\nrefresh\n");
}

const std::vector<ChosenPicture> kTwo{chosen(RemoteType::Front, "F"), chosen(RemoteType::Back, "B")};
const std::string kAskTwo = "! Save 2 pictures: As \"cover.jpg\" and \"back.jpg\" in \"Album\"";
const std::string kWroteTwo = "log: Saved artwork to cover.jpg\nlog: Saved artwork to back.jpg\n";

TEST(several) {
    Story s;
    s.save(kTwo);
    CHECK_EQ(s.look(), kAskTwo + " [Save] [Cancel]\n" + kTicks);
    s.answers(std::nullopt);
    CHECK_EQ(s.look(), "");
    s.save(kTwo);
    s.look();
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), "hide\n" + kWroteTwo + "refresh\nArtwork Saved: Saved cover.jpg and back.jpg.\n");   // the results stay
}

TEST(severalReplaceOnlyWhenAsked) {
    Story s;
    s.remembers(SaveManual::Both);
    s.addOld("back.jpg");
    s.save(kTwo);
    CHECK(s.look().starts_with(kAskTwo + "\n\nThis folder already has back.jpg (300 x 200). Replace it?" + kToTrash));
    s.answers(std::nullopt);
    CHECK_EQ(s.has("cover.jpg"), "-");
    s.save(kTwo);
    s.look();
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), "hide\ntrash /Music/Album/old-back.jpg\n" + kWroteTwo + "tags of /Music/Album/song.mp3: Front F\nlog: Embedded Front Cover artwork in song.mp3\n"
                       "tags of /Music/Album/song.mp3: Back B\nlog: Embedded Back Cover artwork in song.mp3\nrefresh\n"
                       "Artwork Saved: Saved cover.jpg and back.jpg. Embedded in \"song.mp3\".\n");
    s.remembers(SaveManual::Tags);
    s.save(kTwo);
    CHECK(s.look().starts_with("hide\ntags of "));                 // replaces no file
}

TEST(severalOfWhichSomeFail) {
    const std::string wrote = "hide\nlog: Saved artwork to cover.jpg\nlog: Failed to save artwork to back.jpg: something else has this name\nChoose folder for 1 remaining images in /Music/Album\n",
                      partly = "refresh\n! Artwork Partially Saved: Saved cover.jpg. Not saved: back.jpg (something else has this name).\n";
    const auto begin = [](Story& s) {
        s.files->addFolder("/Music/Album/back.jpg");               // so there is no such file
        s.remembers(SaveManual::Folder);
        s.save(kTwo);
    };
    {
        Story s;
        begin(s);
        CHECK_EQ(s.look(), wrote + partly);
    }
    {
        Story s;
        s.folder = "/Else";
        s.files->addFolder("/Else/back.jpg");
        begin(s);
        CHECK_EQ(s.look(), wrote + "log: Failed to save artwork to back.jpg: something else has this name\n" + partly);
    }
    {
        Story s;
        s.folder = "/Other";
        s.files->addFile("/Other/back.png", "old");
        begin(s);
        CHECK_EQ(s.look(), wrote + "! Save 2 pictures: As \"back.jpg\" in \"Other\"\n\nThis folder already has back.png (300 x 200). Replace it?" + kToTrash);
        s.answers(std::nullopt);
        CHECK_EQ(s.look(), partly);
        CHECK_EQ(s.files->textAt("/Other/back.png").value_or(""), "old");
        begin(s);                                                  // the cover is there by now
        s.answers(kSaveToFolder);
        s.look();
        s.answers(0);
        CHECK_EQ(s.look(), "trash /Other/old-back.png\nlog: Saved artwork to back.jpg\nrefresh\nArtwork Saved: Saved cover.jpg. Saved back.jpg in \"Other\".\n");
    }
}

TEST(severalOfWhichAllFail) {
    Story s;
    s.remembers(SaveManual::Both);
    s.lock("/Music/Album");
    s.save(kTwo);
    CHECK(s.look().ends_with("Choose folder for 2 remaining images in /Music/Album\n"));   // cancelled, so nothing is embedded either
    s.folder = "/Music/Album";                                     // still not there
    s.save(kTwo);
    CHECK(s.look().find("Not saved: cover.jpg (the folder can't be reached) and back.jpg (the folder can't be reached). Embedded in \"song.mp3\".") != std::string::npos);
}

TEST(severalIntoTheTags) {
    Story s;
    s.remembers(SaveManual::Tags);
    const std::string tags = "hide\ntags of /Music/Album/song.mp3: Front F\n", back = "tags of /Music/Album/song.mp3: Back B\n";
    s.save(kTwo);
    CHECK_EQ(s.look(), tags + "log: Embedded Front Cover artwork in song.mp3\n" + back + "log: Embedded Back Cover artwork in song.mp3\nrefresh\nArtwork Saved: Embedded in \"song.mp3\".\n");
    s.embedAnswers = {{EmbedOutcome::SdkError, "Reason"}};
    s.save(kTwo);
    CHECK_EQ(s.look(), tags + "log: Embedding Front Cover artwork failed: Reason\n" + back + "log: Embedded Back Cover artwork in song.mp3\nrefresh\n"
                       "! Artwork Partially Saved: Embedded Back in \"song.mp3\". Not embedded: Front (Reason).\n");
    s.embedAnswers = {{EmbedOutcome::SdkError, "Reason"}, {EmbedOutcome::SdkError, "Reason"}};
    s.save(kTwo);
    CHECK(s.look().ends_with("failed: Reason\n! Artwork Not Saved: Not embedded: Reason.\n"));

    s.remembers(SaveManual::Both);                                 // with the folder too
    s.embedAnswers = {{EmbedOutcome::SdkError, "One"}, {EmbedOutcome::SdkError, "Two"}};
    s.save(kTwo);
    CHECK(s.look().ends_with("! Artwork Partially Saved: Saved cover.jpg and back.jpg. Not embedded: Front (One) and Back (Two).\n"));
    s.remembers(SaveManual::Tags);
    s.save({chosen(RemoteType::Front, "F"), chosen(RemoteType::Booklet, "K")});
    CHECK(s.look().ends_with("! Artwork Partially Saved: Embedded Front in \"song.mp3\". Not embedded: Booklet (tags have no place for it).\n"));
}

TEST(aCrashsLeftoversGo) {
    Story s;
    s.addOld(".jl-1a2b3c4d-5e6f-4a7b.tmp");
    s.clock->advance(std::chrono::hours(25));
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.has(".jl-1a2b3c4d-5e6f-4a7b.tmp"), "old");          // not before something is written
    s.answers(kSaveToFolder);
    CHECK_EQ(s.has(".jl-1a2b3c4d-5e6f-4a7b.tmp"), "-");
}

TEST(windowsPaths) {
    Story s(path::Style::Windows);
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kAskBack);
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), kClosed + "log: Saved artwork to back.jpg\ntags of C:\\Music\\Album\\song.mp3: Back B\nlog: Embedded Back Cover artwork in song.mp3\nshows B\nrefresh\n");
    CHECK_EQ(s.files->textAt("C:\\Music\\Album\\back.jpg").value_or(""), "B");
}

}  // namespace
