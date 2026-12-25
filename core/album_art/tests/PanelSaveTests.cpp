#include "album_art/PanelSave.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::album_art;

namespace {

std::string name(const AnyPicture& p) { return *static_cast<const std::string*>(p.get()); }
ChosenPicture chosen(RemoteType type, std::string picture) {
    ChosenPicture c;
    c.artwork.type = type;
    c.picture = std::make_shared<const std::string>(std::move(picture));
    return c;
}

// All that happens, in order.
struct Story final : SavePanel, SaveHost, SaveChoice, Log {
    explicit Story(path::Style s = path::Style::Posix) : style(s) { playing = info(s == path::Style::Windows ? "C:\\Music\\Album\\song.mp3" : "/Music/Album/song.mp3"); }
    TrackInfo info(const std::string& file) const { return completed({}, file, style); }
    void note(const std::string& line) { lines += line + "\n"; }

    std::optional<TrackInfo> track() override { return playing; }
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
    Bytes jpeg(const AnyPicture& p, double quality) override {
        const std::string text = name(p) == "broken" ? "" : name(p) + (quality == 0.9 ? "@90" : quality == 0.92 ? "@92" : "@?");
        return Bytes(text.begin(), text.end());
    }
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

    // On the story, which outlives the save
    void save(std::vector<ChosenPicture> pictures) {
        const std::shared_ptr<Story> self(std::shared_ptr<void>(), this);
        savePictures(std::move(pictures), {self, self, self, self}, style);
    }
    std::string look() { return std::exchange(lines, {}); }
    void answers(std::optional<std::uint64_t> options) { std::exchange(question, nullptr)(options); }
    void gives(std::optional<std::string> f) { std::exchange(file, nullptr)(std::move(f)); }

    path::Style style;
    std::optional<TrackInfo> playing;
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
    CHECK_EQ(s.look(), "file /Music/Album/back.jpg = B@90\nlog: Saved artwork to back.jpg\n" + kEnd + "shows B\nlog: Saved artwork to: back.jpg\nrefresh\n");

    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"back.jpg\"?\n\nA file with this name already exists and will be replaced.\n" + kTicks);
    s.answers(std::nullopt);
    CHECK_EQ(s.look(), "");                                        // the results stay

    s.save({chosen(RemoteType::Other, "O")});
    s.look();
    s.answers(kSaveToFolder | kSaveToTags);
    CHECK_EQ(s.look(), "file /Music/Album/artwork.jpg = O@90\nlog: Saved artwork to artwork.jpg\ntags of /Music/Album/song.mp3: Other O@92\n"
                       "log: Embedded Other artwork in song.mp3\n" + kEnd + "shows O\nlog: Saved artwork to: artwork.jpg\nrefresh\n");
    s.save({chosen(RemoteType::Front, "F")});
    s.look();
    s.answers(kSaveToTags);
    CHECK_EQ(s.look(), "tags of /Music/Album/song.mp3: Front F@92\nlog: Embedded Front Cover artwork in song.mp3\n" + kEnd + "shows F\nlog: Saved artwork to: front.jpg\nrefresh\n");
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
        Bytes jpeg(const AnyPicture&, double) override { return {}; }
        std::optional<std::string> write(const std::string&, ByteView) override { return std::nullopt; }
        EmbedReport embed(const std::string&, RemoteType, ByteView) override { return {}; }
        SaveQuestion asked;
    };
    Story s;
    const auto host = std::make_shared<Host>();
    const std::shared_ptr<Story> story(std::shared_ptr<void>(), &s);
    savePictures({chosen(RemoteType::Back, "B")}, {story, host, story, story});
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

// Not as it should be: one picture asks, and several go to the folder.
TEST(nothingRemembered) {
    Story s;
    s.save({chosen(RemoteType::Back, "B")});
    s.answers(kSaveRemember);
    CHECK(s.look().ends_with("remember 0\n" + kEnd));
    s.save({chosen(RemoteType::Back, "B")});
    CHECK(s.question != nullptr);
    s.look();
    s.save({chosen(RemoteType::Front, "F"), chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.files.size(), 2u);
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
    CHECK_EQ(s.look(), "file /Else/b.jpg = B@90\nlog: Saved artwork to b.jpg\n" + kEnd + "shows B\nlog: Saved artwork to: back.jpg\nrefresh\n");
    begin(kSaveToFolder | kSaveToTags);
    s.gives("/Else/b.jpg");
    CHECK(s.look().find("tags of /Music/Album/song.mp3: Back B@92\n") != std::string::npos);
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
    CHECK(s.look().ends_with("tags of /Music/Album/song.mp3: Back B@92\n" + kEnd + "passing error: Reason\n"));
    s.save({chosen(RemoteType::Back, "broken")});
    s.answers(kSaveToTags);
    CHECK(s.look().ends_with(kEnd + "passing error: Failed to encode image as JPEG\n"));
    s.save({chosen(RemoteType::Back, "broken")});
    s.look();
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), "log: Failed to convert image to JPEG\nlog: Direct save not possible, using save panel\nSave Artwork on the window: back.jpg in /Music/Album\n");
}

// Not as it should be: "(null)", and "Save to album folder" for a track without one.
TEST(noFile) {
    Story s;
    s.playing = s.info("http://radio.example/x");
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "! Save Artwork: Save Back artwork as \"(null)\"?\n[x] Save to album folder\n[ ] Embed in audio file (format not supported) (off)\n[ ] Remember my choice\n");
    s.answers(kSaveToFolder);
    CHECK_EQ(s.look(), "log: Direct save not possible, using save panel\nSave Artwork on the window: cover.jpg in -\n");
    s.gives("/Else/b.jpg");
    CHECK(s.look().find("log: Saved artwork to: (null)\n") != std::string::npos);
    s.asking = false;
    s.stored = kSaveToTags;
    s.save({chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), kEnd + "passing error: No file URL available\n");
}

TEST(noTrack) {
    Story s;
    s.playing.reset();
    s.save({chosen(RemoteType::Back, "B")});
    s.save({chosen(RemoteType::Front, "F"), chosen(RemoteType::Back, "B")});
    CHECK_EQ(s.look(), "error: Cannot save: no track metadata\nerror: Cannot save: no track metadata\n");
    s.save({});
    CHECK_EQ(s.look(), "");
}

const std::vector<ChosenPicture> kTwo{chosen(RemoteType::Front, "F"), chosen(RemoteType::Back, "B")};
const std::string kAskTwo = "! Save 2 images?: front.jpg, back.jpg\n";

TEST(several) {
    Story s;
    s.answer = 1;
    s.save(kTwo);
    CHECK_EQ(s.look(), kAskTwo);
    s.answer = 0;
    s.save(kTwo);
    CHECK_EQ(s.look(), kAskTwo + "file /Music/Album/front.jpg = F@90\nlog: Saved artwork to front.jpg\nfile /Music/Album/back.jpg = B@90\nlog: Saved artwork to back.jpg\n"
                                 "Artwork Saved: Saved 2 images: front.jpg, back.jpg\nrefresh\nhide\n");
}

TEST(severalOfWhichSomeFail) {
    Story s;
    s.refused = {"/Music/Album/back.jpg", "/Else/back.jpg"};
    const std::string begin = kAskTwo + "file /Music/Album/front.jpg = F@90\nlog: Saved artwork to front.jpg\nlog: Failed to save artwork to back.jpg: Reason\n",
                      choose = "Choose folder for 1 remaining images in /Music/Album\n", partly = "! Artwork Partially Saved: Saved 1 images, 1 failed.\nSaved: front.jpg\nrefresh\nhide\n";
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + choose + partly);
    s.folder = "/Else";
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + choose + "log: Failed to save artwork to back.jpg: Reason\n" + partly);
    s.folder = "/Other";
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + choose + "file /Other/back.jpg = B@90\nlog: Saved artwork to back.jpg\nArtwork Saved: Saved 2 images: front.jpg, back.jpg\nrefresh\nhide\n");
    s.meanwhile = [&] { s.playing.reset(); };
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + "! Artwork Partially Saved: Saved 1 images. The track is no longer available, so 1 could not be saved.\nhide\n");
    s.playing = s.info("/Music/Album/song.mp3");
    s.folder.reset();
    s.meanwhile = [&] { s.playing = s.info("/Music/Next/song.mp3"); };   // the panel begins where the track is that plays by now
    s.save(kTwo);
    CHECK_EQ(s.look(), begin + "Choose folder for 1 remaining images in /Music/Next\n" + partly);
}

// Not as it should be: the error is hidden at once.
TEST(severalOfWhichAllFail) {
    Story s;
    s.refused = {"/Music/Album/front.jpg", "/Music/Album/back.jpg"};
    s.save(kTwo);
    CHECK(s.look().ends_with("Choose folder for 2 remaining images in /Music/Album\nerror: Failed to save images\nhide\n"));
    s.meanwhile = [&] { s.playing.reset(); };
    s.save(kTwo);
    CHECK(s.look().ends_with("log: Failed to save artwork to back.jpg: Reason\nerror: Track is no longer available\nhide\n"));
}

TEST(severalIntoTheTags) {
    Story s;
    s.asking = false;
    s.stored = kSaveToTags;
    const std::string tags = "tags of /Music/Album/song.mp3: Front F@92\n", back = "tags of /Music/Album/song.mp3: Back B@92\n", done = "log: Embedded Front Cover artwork in song.mp3\n";
    s.save(kTwo);
    CHECK_EQ(s.look(), tags + done + back + "log: Embedded Back Cover artwork in song.mp3\nArtwork Saved: Embedded 2 images in the current track.\nrefresh\nhide\n");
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
    CHECK_EQ(s.look(), "file C:\\Music\\Album\\back.jpg = B@90\nlog: Saved artwork to back.jpg\ntags of C:\\Music\\Album\\song.mp3: Back B@92\n"
                       "log: Embedded Back Cover artwork in song.mp3\n" + kEnd + "shows B\nlog: Saved artwork to: back.jpg\nrefresh\n");
    s.refused = {"C:\\Music\\Album\\front.jpg", "C:\\Music\\Album\\back.jpg"};
    s.folder = "D:\\";
    s.save(kTwo);
    CHECK_EQ(s.files.count("D:\\front.jpg"), 1u);
}

}  // namespace
