#include "album_art/SelectedCovers.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::album_art;

namespace {

TrackInfo track(const std::string& location) { return completed({.album = "Album"}, location, path::Style::Posix); }

SelectedAlbums pick(const std::vector<std::string>& locations, int* read = nullptr) {
    return selectedAlbums(locations.size(), [&](std::size_t i) { return locations[i]; }, [&](std::size_t i) {
        if (read) ++*read;
        return std::optional(track(locations[i]));
    }, path::Style::Posix);
}

struct Asked final : Prompts {
    void ask(Prompt p, std::function<void(int)> answered) override {
        prompt = std::move(p);
        answer = std::move(answered);
        ++count;
    }
    Prompt prompt;
    std::function<void(int)> answer;
    int count = 0;
};

// Every album has a cover.
struct Covered final : AutoHost {
    explicit Covered(Executor& e) : executor(e) {}
    void look(const TrackInfo& t, bool, std::function<void(AlbumLook)> done) override {
        looked += t.location + ";";
        executor.postMain([done = std::move(done)] { done({CoverState::Has, {}}); });
    }
    void stop() override {}
    std::string nativeFolder(const std::string&) override { return ""; }
    Executor& executor;
    std::string looked;
};

struct Bench {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<Covered> host = std::make_shared<Covered>(*executor);
    std::shared_ptr<Asked> prompts = std::make_shared<Asked>();
    WriteGate gate{executor->makeLane("files", Priority::Utility)};
    std::shared_ptr<AutoCovers> automatic = std::make_shared<AutoCovers>(
        AutoParts{.host = host, .covers = std::make_shared<CoverLog>(std::make_shared<MemoryFiles>(), "/covers.json", executor, path::Style::Posix),
                  .shown = std::make_shared<CoverCache>(std::make_shared<MemoryFiles>(), "/covers", std::make_shared<ManualClock>(), path::Style::Posix), .settings = makeMemorySettings(), .executor = executor, .gate = gate}, path::Style::Posix);
    std::vector<TrackInfo> opened;
    void find(SelectedAlbums albums) { findSelected(std::move(albums), {automatic, prompts, [this](std::vector<TrackInfo> t) { opened = std::move(t); }}); }
};

TEST(eachFolderOnce) {
    int read = 0;
    const SelectedAlbums a = pick({"file:///m/A/1.flac", "file:///m/A/2.flac", "http://radio/x", "file:///m/B/1.flac", "file:///m/A/3.flac", "file:///m/B/CD2/1.flac"}, &read);
    std::string locations;
    for (const TrackInfo& t : a.tracks) locations += t.location + ";";
    CHECK_EQ(locations, "file:///m/A/1.flac;file:///m/B/1.flac;file:///m/B/CD2/1.flac;");
    CHECK(!a.more && read == 4);
}

TEST(notMoreThan200) {
    std::vector<std::string> many;
    for (int i = 0; i < 200; ++i) many.push_back("file:///m/" + std::to_string(i) + "/1.flac");
    many.push_back("http://radio/x");
    CHECK(pick(many).tracks.size() == 200 && !pick(many).more);
    many.insert(many.end(), {"file:///m/200/1.flac", "file:///m/201/1.flac"});
    int read = 0;
    const SelectedAlbums a = pick(many, &read);
    CHECK(a.tracks.size() == 200 && a.more && read == 202);
    CHECK_EQ(selectedQuestion(a).title, "Look for covers for the first 200 albums?");
    CHECK_EQ(selectedQuestion(a).message, "Covers are saved to the album folders. Nothing is replaced. No more than 200 albums can be done at a time.");
}

TEST(theResult) {
    const Prompt all = selectedResult({.all = 30, .done = 30, .saved = 21, .had = 9});
    CHECK_EQ(all.title, "Saved 21 covers");
    CHECK_EQ(all.message, "9 had one already.");
    CHECK_EQ(all.buttons.size(), 1u);
    const Prompt some = selectedResult({.all = 34, .done = 6, .saved = 1, .had = 1, .unsure = {track("file:///m/A/1.flac")},
                                        .others = {{"Several albums in this folder", 2}, {"A cover was undone here. Try Find Cover...", 1}}, .ended = "Stopped"});
    CHECK_EQ(some.title, "Saved 1 cover");
    CHECK_EQ(some.message, "Ended after 6 of 34 albums. Stopped.\n1 had one already, 1 had no certain match.\n1 album left out: A cover was undone here. Try Find Cover...\n"
                           "2 albums left out: Several albums in this folder.\nThose without a certain match can be opened in a playlist, for Find Cover in the Album Art panel.");
    CHECK(some.buttons == (std::vector<std::string>{"OK", "Open in Playlist"}));
}

TEST(asksFirst) {
    Bench b;
    const SelectedAlbums albums = pick({"file:///m/A/1.flac", "file:///m/B/1.flac"});
    b.find(albums);
    CHECK_EQ(b.prompts->prompt.title, "Look for covers for 2 albums?");
    CHECK_EQ(b.prompts->prompt.message, "Covers are saved to the album folders. Nothing is replaced.");
    CHECK(b.prompts->prompt.buttons == (std::vector<std::string>{"Start", "Cancel"}) && b.prompts->prompt.cancel == 1);
    b.executor->runAll();
    CHECK(b.host->looked.empty());
    b.prompts->answer(1);
    b.executor->runAll();
    CHECK(b.host->looked.empty() && b.prompts->count == 1);

    b.find(albums);
    b.prompts->answer(0);
    b.find(albums);                                                // meanwhile
    CHECK_EQ(b.prompts->prompt.message, "Still at work: 0 of 2, 0 saved.");
    b.executor->runAll();
    CHECK_EQ(b.host->looked, "file:///m/A/1.flac;file:///m/B/1.flac;");
    CHECK_EQ(b.prompts->prompt.title, "Saved 0 covers");
    CHECK_EQ(b.prompts->prompt.message, "2 had one already.");
}

TEST(nothingToLookFor) {
    Bench b;
    b.find(pick({"http://radio/x"}));
    CHECK_EQ(b.prompts->prompt.message, "None of these tracks is in a folder where a cover could be saved.");
    CHECK(b.prompts->prompt.buttons.size() == 1);
}

}  // namespace
