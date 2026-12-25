#include "album_art/PanelSave.h"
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

// All that happens, in order.
struct Story final : SavePanel, SaveHost, SaveChoice, Log {
    explicit Story(path::Style s = path::Style::Posix) : style(s) { playing = info(s == path::Style::Windows ? "C:\\Music\\Album\\song.mp3" : "/Music/Album/song.mp3"); }
    TrackInfo info(const std::string& file) const { return completed({}, file, style); }
    void note(const std::string& line) { lines += line + "\n"; }

    std::optional<TrackInfo> track() override { return playing; }
    void stopSearch() override { ++searchesStopped; }
    void showSaved(const AnyPicture& p) override { note("shows " + name(p)); }
    void refresh() override { note("refresh"); }
    void forgetResults() override { note("forget"); }
    void showError(const std::string& m) override { note("error: " + m); }
    void showPassingError(const std::string& m) override { note("passing error: " + m); }
    void hideFooter() override { note("hide"); }

    void ask(SaveQuestion q, std::function<void(std::optional<std::uint64_t>)> answered) override {
        note((q.prompt.warning ? "! " : "") + q.prompt.title + ": " + q.prompt.message);
        for (const auto& t : q.ticks) note(std::string(t.on ? "[x] " : "[ ] ") + t.title + (t.enabled ? "" : " (off)"));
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
    int askAndWait(const Prompt& p) override {
        note((p.warning ? "! " : "") + p.title + ": " + p.message);
        if (meanwhile) std::exchange(meanwhile, nullptr)();
        return answer;
    }
    bool exists(const std::string& f) override { return files.contains(f); }
    bool writable(const std::string&) override { return songWritable; }
    std::optional<std::string> write(const std::string& f, ByteView data) override {
        if (refused.contains(f)) return "Reason";
        files[f] = std::string(data.begin(), data.end());
        note("file " + f + " = " + files[f]);
        return std::nullopt;
    }
    EmbedReport embed(const std::string& f, RemoteType type, ByteView data) override {
        note("tags of " + f + ": " + remoteTypeName(type) + " " + std::string(data.begin(), data.end()));
        return embedAnswers.empty() ? EmbedReport{} : std::exchange(embedAnswers.front(), {});
    }

    bool asks() override { return asking; }
    std::uint64_t options() override { return stored; }
    void remember(std::uint64_t o) override { note("remember " + std::to_string(o)); stored = o; asking = false; }
    void reset() override {}
    void line(std::string_view text) override { note("log: " + std::string(text)); }

    // On the story, which outlives the save. For the track that plays, unless another was searched for.
    void save(std::vector<ChosenPicture> pictures) {
        const std::shared_ptr<Story> self(std::shared_ptr<void>(), this);
        savePictures(std::move(pictures), searched ? *searched : playing.value(), {self, self, self, self}, style);
    }
    std::string look() { return std::exchange(lines, {}); }
    void answers(std::optional<std::uint64_t> options) { std::exchange(question, nullptr)(options); }
    void gives(std::optional<std::string> f) { std::exchange(file, nullptr)(std::move(f)); }

    path::Style style;
    std::optional<TrackInfo> playing, searched;
    int searchesStopped = 0;
    std::string lines;
    std::function<void(std::optional<std::uint64_t>)> question;
    std::function<void(std::optional<std::string>)> file;
    std::function<void()> meanwhile;
    std::optional<std::string> folder;
    int answer = 0;
    std::map<std::string, std::string> files;
    std::set<std::string> refused;
    std::vector<EmbedReport> embedAnswers;
    bool songWritable = true, asking = true;
    std::uint64_t stored = 0;
};

const std::string kTicks = "[x] Save to album folder\n[ ] Embed in audio file\n[ ] Remember my choice\n";
const std::string kEnd = "hide\nforget\n";

TEST(one) {
    Story s;
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"back.jpg\"?\n" + kTicks);
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), "file /Music/Album/back.jpg = B\nlog: Saved artwork to back.jpg\n" + kEnd + "shows B\nlog: Saved artwork to: back.jpg\nrefresh\n");

    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"back.jpg\"?\n\nA file with this name already exists and will be replaced.\n" + kTicks);
    s.answers(std::nullopt);
    CHECK_EQ(s.look(), "");                                        // the results stay
    CHECK_EQ(s.searchesStopped, 1);                                // and the search goes on, which the first save ended

    s.save({chosen(RemoteType::Other, "O")});
    s.look();
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), "file /Music/Album/artwork.jpg = O\nlog: Saved artwork to artwork.jpg\ntags of /Music/Album/song.mp3: Other O\n"
                       "log: Embedded Other artwork in song.mp3\n" + kEnd + "shows O\nlog: Saved artwork to: artwork.jpg\nrefresh\n");
    s.save({chosen(RemoteType::Front, "F")});
    s.look();
    s.answers(kSaveToTags);
    CHECK_EQ(s.look(), "tags of /Music/Album/song.mp3: Front F\nlog: Embedded Front Cover artwork in song.mp3\n" + kEnd + "shows F\nlog: Saved artwork to: front.jpg\nrefresh\n");
    s.save({chosen(RemoteType::Front, "F")});
    s.look();
    s.answers(0);
    CHECK_EQ(s.look(), kEnd);
}

TEST(whetherTheTagsCanTakeIt) {
    Story s;
    s.songWritable = false;
    s.save({chosen(RemoteType::Back, "B")});
    CHECK(s.look().find("[ ] Embed in audio file (file not writable) (off)\n") != std::string::npos);
    s.playing = s.info("/Music/Album/song.wav");
    s.save({chosen(RemoteType::Back, "B")});
    CHECK(s.look().find("[ ] Embed in audio file (format not supported) (off)\n") != std::string::npos);
    s.asking = false;                                              // the remembered choice doesn't look
    s.stored = kSaveToTags;
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kEnd + "passing error: WAV files do not support embedded artwork\n");
}

TEST(theTicksLieInTheirBox) {
    struct Host final : SaveHost {
        void ask(SaveQuestion q, std::function<void(std::optional<std::uint64_t>)>) override { asked = std::move(q); }
        void askFile(SavePlace, bool, std::function<void(std::optional<std::string>)>) override {}
        std::optional<std::string> askFolder(SavePlace) override { return std::nullopt; }
        int askAndWait(const Prompt&) override { return 0; }
        bool exists(const std::string&) override { return false; }
        bool writable(const std::string&) override { return true; }
        std::optional<std::string> write(const std::string&, ByteView) override { return std::nullopt; }
        EmbedReport embed(const std::string&, RemoteType, ByteView) override { return {}; }
        SaveQuestion asked;
    };
    Story s;
    const auto host = std::make_shared<Host>();
    const std::shared_ptr<Story> story(std::shared_ptr<void>(), &s);
    savePictures({chosen(RemoteType::Back, "B")}, *s.playing, {story, host, story, story});
    CHECK(host->asked.prompt.buttons == (std::vector<std::string>{"Save", "Cancel"}));
    CHECK_EQ(host->asked.prompt.cancel, 1);
    CHECK_EQ(host->asked.ticks.size(), 3u);
    for (const auto& t : host->asked.ticks) CHECK(t.box.x >= 0 && t.box.y >= 0 && t.box.right() <= SaveQuestion::kTicksSize.w && t.box.bottom() <= SaveQuestion::kTicksSize.h);
}

TEST(remembered) {
    Story s;
    s.save({chosen(RemoteType::Back, "B")});
    s.look();
    s.answers(kSaveToFolder | kSaveRemember);
    CHECK_EQ(s.look().substr(0, 11), "remember 1\n");
    s.save({chosen(RemoteType::Disc, "D")});
    CHECK_EQ(s.look().substr(0, 5), "file ");
    CHECK(!s.question);
    s.refused = {"/Music/Album/icon.jpg"};
    s.save({chosen(RemoteType::Icon, "I")});
    CHECK_EQ(s.look(), "log: Failed to save artwork to icon.jpg: Reason\nlog: Direct save not possible, using save panel\nSave Artwork by itself: icon.jpg in /Music/Album\n");
    s.gives(std::nullopt);
    CHECK_EQ(s.look(), kEnd);
    s.stored = 8;                                                  // from a newer version
    s.save({chosen(RemoteType::Icon, "I")});
    CHECK_EQ(s.look(), kEnd);
}

TEST(aChoiceOfNothingIsNotRemembered) {
    Story s;
    s.save({chosen(RemoteType::Back, "B")});
    s.look();
    s.answers(kSaveRemember);
    CHECK_EQ(s.look(), kEnd);
    CHECK(s.asking);

    // An older version did
    s.asking = false;
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"back.jpg\"?\n" + kTicks);
    s.answer = 1;
    s.save({chosen(RemoteType::Front, "F"), chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "! Save 2 images?: front.jpg, back.jpg\n");
    CHECK(s.files.empty());
}

const std::string kReplaces = "\n\nA file with this name already exists and will be replaced.\n";

TEST(replacingAlwaysAsks) {
    Story s;
    s.asking = false;
    s.stored = kSaveToFolder | kSaveToTags;
    s.files["/Music/Album/back.jpg"] = "old";
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"back.jpg\"?" + kReplaces + "[x] Save to album folder\n[x] Embed in audio file\n[ ] Remember my choice\n");
    s.answers(std::nullopt);
    CHECK_EQ(s.files["/Music/Album/back.jpg"], "old");
    s.save({chosen(RemoteType::Back, "B")});
    s.answers(kSaveToFolder);
    CHECK_EQ(s.files["/Music/Album/back.jpg"], "B");

    s.look();
    s.stored = kSaveToTags;                                        // replaces no file
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look().substr(0, 8), "tags of ");
    s.stored = kSaveToFolder;
    s.save({chosen(RemoteType::Disc, "D")});
    CHECK_EQ(s.look().substr(0, 5), "file ");
}

TEST(anotherPlace) {
    Story s;
    s.refused = {"/Music/Album/back.jpg", "/Locked/b.jpg"};
    const auto begin = [&](std::uint64_t options) {
        s.save({chosen(RemoteType::Back, "B")});
        s.answers(options);
        CHECK(s.look().ends_with("Save Artwork on the window: back.jpg in /Music/Album\n"));
    };
    begin(kSaveToFolder);
    s.gives("/Else/b.jpg");
    CHECK_EQ(s.look(), "file /Else/b.jpg = B\nlog: Saved artwork to b.jpg\n" + kEnd + "shows B\nlog: Saved artwork to: back.jpg\nrefresh\n");
    begin(kSaveToFolder | kSaveToTags);
    s.gives("/Else/b.jpg");
    CHECK(s.look().find("tags of /Music/Album/song.mp3: Back B\n") != std::string::npos);
    begin(kSaveToFolder | kSaveToTags);
    s.gives(std::nullopt);
    CHECK_EQ(s.look(), kEnd);                                      // the tags neither
    begin(kSaveToFolder);
    s.gives("/Locked/b.jpg");
    CHECK_EQ(s.look(), "log: Failed to save artwork to b.jpg: Reason\n" + kEnd + "passing error: Failed to write image file\n");
}

TEST(theTagsFail) {
    Story s;
    s.embedAnswers = {{EmbedOutcome::SdkError, "Reason"}};
    s.save({chosen(RemoteType::Back, "B")});
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK(s.look().ends_with("tags of /Music/Album/song.mp3: Back B\n" + kEnd + "passing error: Reason\n"));
}

const std::string kElsewhere = "! Save Artwork: This track isn't in a folder on a disk, so its cover can only be saved elsewhere.\n";

// The name follows the picture, for the question too.
TEST(aPngStaysOne) {
    Story s;
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"back.png\"?\n" + kTicks);
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), "file /Music/Album/back.png = B\nlog: Saved artwork to back.png\ntags of /Music/Album/song.mp3: Back B\n"
                       "log: Embedded Back Cover artwork in song.mp3\n" + kEnd + "shows B\nlog: Saved artwork to: back.png\nrefresh\n");
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    CHECK(s.look().find("already exists") != std::string::npos);
    s.save({chosen(RemoteType::Front, "F"), chosen(RemoteType::Back, "B", PictureFormat::Png)});
    CHECK(s.look().starts_with("! Save 2 images?: front.jpg, back.png (replaces the existing file)\nfile /Music/Album/front.jpg = F\n"));

    s.playing = s.info("http://radio.example/x");
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    s.answers(0);
    CHECK(s.look().ends_with("Save Artwork on the window: cover.png in -\n"));
}

// The old one stays, and foobar2000 may prefer it: so this asks as replacing does.
TEST(besideOneOfAnotherKindAlwaysAsks) {
    const std::string stays = "\n\nThe folder already has back.jpg, which will stay. foobar2000 may keep showing it.\n";
    Story s;
    s.asking = false;
    s.stored = kSaveToFolder;
    s.files["/Music/Album/back.jpg"] = "old";
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"back.png\"?" + stays + kTicks);
    s.answers(std::nullopt);
    CHECK_EQ(s.files.size(), 1u);
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    s.answers(kSaveToFolder);
    CHECK_EQ(s.files["/Music/Album/back.jpg"], "old");
    CHECK_EQ(s.files["/Music/Album/back.png"], "B");
    s.look();
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"back.png\"?\n\nA file with this name already exists and will be replaced." + stays + kTicks);

    s.answer = 1;
    const std::vector<ChosenPicture> two{chosen(RemoteType::Front, "F", PictureFormat::Png), chosen(RemoteType::Back, "B", PictureFormat::Png)};
    s.save(two);
    CHECK_EQ(s.look(), "! Save 2 images?: front.png, back.png (replaces the existing file, back.jpg will stay)\n");
    s.files = {{"/Music/Album/front.jpeg", "old"}};
    s.save(two);
    CHECK_EQ(s.look(), "! Save 2 images?: front.png (front.jpeg will stay), back.png\n");
    s.files = {{"/Music/Album/disc.png", "old"}};                  // the other way round
    s.save({chosen(RemoteType::Disc, "D")});
    CHECK(s.look().find("The folder already has disc.png, which will stay.") != std::string::npos);

    s.files = {{"/Else/back.jpg", "old"}};                         // in the folder for the rest too
    s.refused = {"/Music/Album/front.png", "/Music/Album/back.png"};
    s.folder = "/Else";
    s.save(two);
    CHECK(s.look().find("! Save 2 images?: front.png, back.png (back.jpg will stay)\n") != std::string::npos);
    CHECK_EQ(s.files.size(), 1u);

    s.stored = kSaveToTags;                                        // no file is written
    s.files["/Music/Album/back.jpg"] = "old";
    s.save({chosen(RemoteType::Back, "B", PictureFormat::Png)});
    CHECK_EQ(s.look().substr(0, 8), "tags of ");
}

TEST(aTrackWithoutAFolder) {
    Story s;
    s.playing = s.info("http://radio.example/x");
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kElsewhere);                                // and no ticks
    s.answers(std::nullopt);
    CHECK_EQ(s.look(), "");
    s.save({chosen(RemoteType::Back, "B")});
    s.look();
    s.answers(0);
    CHECK_EQ(s.look(), "log: Direct save not possible, using save panel\nSave Artwork on the window: cover.jpg in -\n");
    s.gives("/Else/mine.jpg");
    CHECK_EQ(s.look(), "file /Else/mine.jpg = B\nlog: Saved artwork to mine.jpg\n" + kEnd + "shows B\nlog: Saved artwork to: mine.jpg\nrefresh\n");
    s.asking = false;                                              // to the album folder: there is none
    s.stored = kSaveToFolder;
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "log: Direct save not possible, using save panel\nSave Artwork by itself: cover.jpg in -\n");
    s.stored = kSaveToTags;
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kEnd + "passing error: No file URL available\n");
}

// mac-volume:// is what foobar2000 calls it, and the disk another name.
TEST(onAVolumeThatTheHostNames) {
    Story s;
    s.playing = completed({}, "mac-volume://ABC/Album/song.mp3", path::Style::Posix, "/Volumes/music/Album/song.mp3");
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"back.jpg\"?\n" + kTicks);
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), "file /Volumes/music/Album/back.jpg = B\nlog: Saved artwork to back.jpg\ntags of mac-volume://ABC/Album/song.mp3: Back B\n"
                       "log: Embedded Back Cover artwork in song.mp3\n" + kEnd + "shows B\nlog: Saved artwork to: back.jpg\nrefresh\n");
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
    s.save({chosen(RemoteType::Back, "B")});
    s.look();
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), "file /Music/Album/back.jpg = B\nlog: Saved artwork to back.jpg\ntags of /Music/Album/song.mp3: Back B\n"
                       "log: Embedded Back Cover artwork in song.mp3\n" + kEnd + "log: Saved artwork to: back.jpg\nrefresh\n");   // the picture isn't the other one's
    s.playing.reset();
    s.save({chosen(RemoteType::Disc, "D")});
    s.look();
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), "file /Music/Album/disc.jpg = D\nlog: Saved artwork to disc.jpg\n" + kEnd + "log: Saved artwork to: disc.jpg\nrefresh\n");
}

const std::vector<ChosenPicture> kTwo{chosen(RemoteType::Front, "F"), chosen(RemoteType::Back, "B")};
const std::string kAskTwo = "! Save 2 images?: front.jpg, back.jpg\n";

TEST(several) {
    Story s;
    s.answer = 1;
    s.save(kTwo);
    CHECK_EQ(s.look(), kAskTwo);
    CHECK_EQ(s.searchesStopped, 0);
    s.answer = 0;
    s.save(kTwo);
    CHECK_EQ(s.searchesStopped, 1);
    CHECK_EQ(s.look(), kAskTwo + "file /Music/Album/front.jpg = F\nlog: Saved artwork to front.jpg\nfile /Music/Album/back.jpg = B\nlog: Saved artwork to back.jpg\n"
                                 "Artwork Saved: Saved 2 images: front.jpg, back.jpg\nrefresh\nhide\n");
}

TEST(severalReplaceOnlyWhenAsked) {
    Story s;
    s.asking = false;
    s.stored = kSaveToFolder | kSaveToTags;
    s.files["/Music/Album/back.jpg"] = "old";
    s.answer = 1;
    s.save(kTwo);
    CHECK_EQ(s.look(), "! Save 2 images?: front.jpg, back.jpg (replaces the existing file)\n");
    CHECK_EQ(s.files.size(), 1u);
    s.answer = 0;
    s.save(kTwo);
    CHECK(s.look().find("tags of /Music/Album/song.mp3: Back B\n") != std::string::npos);   // the choice still counts
    CHECK_EQ(s.files["/Music/Album/back.jpg"], "B");
    s.stored = kSaveToTags;
    s.save(kTwo);
    CHECK_EQ(s.look().substr(0, 8), "tags of ");                   // replaces no file
}

TEST(severalOfWhichSomeFail) {
    Story s;
    s.refused = {"/Music/Album/back.jpg", "/Else/back.jpg"};
    const std::string wrote = "file /Music/Album/front.jpg = F\nlog: Saved artwork to front.jpg\nlog: Failed to save artwork to back.jpg: Reason\n",
                      begin = "! Save 2 images?: front.jpg (replaces the existing file), back.jpg\n" + wrote,
                      choose = "Choose folder for 1 remaining images in /Music/Album\n", partly = "! Artwork Partially Saved: Saved 1 images, 1 failed.\nSaved: front.jpg\nrefresh\nhide\n",
                      all = "file /Other/back.jpg = B\nlog: Saved artwork to back.jpg\nArtwork Saved: Saved 2 images: front.jpg, back.jpg\nrefresh\nhide\n";
    s.save(kTwo);
    CHECK_EQ(s.look(), kAskTwo + wrote + choose + partly);
    s.folder = "/Else";
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + choose + "log: Failed to save artwork to back.jpg: Reason\n" + partly);
    s.folder = "/Other";
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + choose + all);
    const std::string replace = "! Save 1 images?: back.jpg (replaces the existing file)\n";   // it is there now
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + choose + replace + all);
    s.meanwhile = [&] { s.meanwhile = [&] { s.answer = 1; }; };    // the second question is answered with Cancel
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + choose + replace + partly);
    s.answer = 0;
    s.searched = s.playing;
    s.meanwhile = [&] { s.playing = s.info("/Music/Next/song.mp3"); };   // the album stays the one that was searched for
    s.folder.reset();
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + choose + partly);
}

// Not as it should be: the error is hidden at once.
TEST(severalOfWhichAllFail) {
    Story s;
    s.refused = {"/Music/Album/front.jpg", "/Music/Album/back.jpg"};
    s.save(kTwo);
    CHECK(s.look().ends_with("Choose folder for 2 remaining images in /Music/Album\nerror: Failed to save images\nhide\n"));
}

TEST(severalIntoTheTags) {
    Story s;
    s.asking = false;
    s.stored = kSaveToTags;
    const std::string tags = "tags of /Music/Album/song.mp3: Front F\n", back = "tags of /Music/Album/song.mp3: Back B\n", done = "log: Embedded Front Cover artwork in song.mp3\n";
    s.save(kTwo);
    CHECK_EQ(s.look(), tags + done + back + "log: Embedded Back Cover artwork in song.mp3\nArtwork Saved: Embedded 2 images in \"song.mp3\".\nrefresh\nhide\n");
    s.playing->title = "Song";
    s.save(kTwo);
    CHECK(s.look().ends_with("Artwork Saved: Embedded 2 images in \"Song\".\nrefresh\nhide\n"));
    s.embedAnswers = {{EmbedOutcome::SdkError, "Reason"}};
    s.save(kTwo);
    CHECK_EQ(s.look(), tags + "log: Embed failed for Front: Reason\n" + back + "log: Embedded Back Cover artwork in song.mp3\n! Artwork Partially Saved: Embedded 1 images, 1 failed.\nrefresh\nhide\n");
    s.playing = s.info("/Music/Album/song.wav");
    s.save(kTwo);
    CHECK(s.look().ends_with("error: Failed to embed images\nhide\n"));

    // Not as it should be: with the folder too, nobody hears of it.
    s.stored = kSaveToTags | kSaveToFolder;
    s.save(kTwo);
    CHECK(s.look().ends_with("Artwork Saved: Saved 2 images: front.jpg, back.jpg\nrefresh\nhide\n"));
}

TEST(windowsPaths) {
    Story s(path::Style::Windows);
    s.save({chosen(RemoteType::Back, "B")});
    CHECK(s.look().starts_with("! Save Artwork: Save Back artwork as \"back.jpg\"?\n"));
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), "file C:\\Music\\Album\\back.jpg = B\nlog: Saved artwork to back.jpg\ntags of C:\\Music\\Album\\song.mp3: Back B\n"
                       "log: Embedded Back Cover artwork in song.mp3\n" + kEnd + "shows B\nlog: Saved artwork to: back.jpg\nrefresh\n");
    s.refused = {"C:\\Music\\Album\\front.jpg", "C:\\Music\\Album\\back.jpg"};
    s.folder = "D:\\";
    s.save(kTwo);
    CHECK_EQ(s.files.count("D:\\front.jpg"), 1u);
}

}  // namespace
