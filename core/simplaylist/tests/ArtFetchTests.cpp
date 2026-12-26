//
//  ArtFetchTests.cpp
//  foo_simplaylist_mac
//
//  Where a cover is looked for and what an answer is: cover files beside the track before the host, one that can't be used
//  against a not-found, what's encoded, and what an abort or a quit in the middle makes of it.
//

#include "TestHarness.h"
#include "ArtFakes.h"
#include "simplaylist/ArtFetch.h"
#include "simplaylist/ArtImageRules.h"

#include <stdexcept>

using namespace art_fakes;

namespace {

struct Box {
    std::shared_ptr<SlashFiles> files = std::make_shared<SlashFiles>();
    std::shared_ptr<FakePictures> pictures = std::make_shared<FakePictures>();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    jl::ShutdownGate gate;
    QuitGateOf<jl::ShutdownGate> quit{gate};
    FakeHost host;
    ArtPlatform platform;
    std::unique_ptr<ArtFetcher> fetcher;

    Box() {
        platform.files = files;
        platform.log = log;
        platform.pictures = pictures;
        platform.folders = std::make_shared<FakeFolders>(files);
        make();
    }
    void make() { fetcher = std::make_unique<ArtFetcher>(platform, quit); }
    ArtAsked ask(const std::string &path, std::optional<uint64_t> skip = std::nullopt) {
        FakeTrack track(host, path);
        return fetcher->ask(track, skip);
    }
};

uint64_t hashOf(std::string_view text) { return artSourceHash(text.data(), text.size()); }

void testCoverFiles() {
    g_context = "cover files";
    Box box;
    const std::string track = "file:///m/a/1.flac";
    box.host.image(track, "img:host").tags = {"Tide", "Vale"};
    CHECK(textOf(box.ask(track).payload) == "img:host", "none there: the host");
    box.files->addFile("/m/a/folder.jpg", "img:folder");
    ArtAsked asked = box.ask(track);
    CHECK(textOf(asked.payload) == "img:folder" && asked.answer == ArtAnswer::Image && asked.kind == ArtKind::Jpeg, "one there");
    CHECK(asked.hash == hashOf("img:folder"), "with its bytes' hash");
    box.files->addFile("/m/a/cover.jpg", "img:cover");
    CHECK(textOf(box.ask(track).payload) == "img:cover", "a better name");
    box.files->addFile("/m/a/Vale - Tide.png", "img:both");
    CHECK(textOf(box.ask(track).payload) == "img:both", "the tags' names first");
    box.files->addFile("/m/a/Tide.jpeg", "img:album");
    CHECK(textOf(box.ask(track).payload) == "img:album", "the album's before the artist's");
    CHECK_EQ(box.host.asked.size(), 1, "and the host isn't asked");
    box.files->addFolder("/m/a/Tide.jpg");
    CHECK(textOf(box.ask(track).payload) == "img:album", "a folder in a cover's name is passed over");
    Box pipes;
    pipes.host.none(track);
    pipes.files->addFile("/m/a/cover.jpg", "img:pipe");
    pipes.files->setInfo("/m/a/cover.jpg", [](jl::FileInfo &info) { info.type = jl::FileInfo::Type::Other; });
    CHECK(pipes.ask(track).answer == ArtAnswer::NotFound, "and so is a FIFO or device");

    box.pictures->opened = 0;
    asked = box.ask(track, hashOf("img:album"));
    CHECK(asked.answer == ArtAnswer::Image && !asked.payload && asked.hash == hashOf("img:album"), "the same bytes as before");
    CHECK_EQ(box.pictures->opened, 0, "aren't rendered");
    asked = box.ask(track, 1);
    CHECK(textOf(asked.payload) == "img:album", "others are");
    CHECK_EQ(box.pictures->opened, 1, "once");
    CHECK(box.log->lines.empty(), "with nothing to log");

    box.host.none("mac-volume://A1/m/a/1.flac");
    CHECK(box.ask("mac-volume://A1/m/a/1.flac").answer == ArtAnswer::NotFound, "only the host reads other schemes");
    box.host.tracks["file:///m/a/2.flac"].tags = {"bad", ""};
    CHECK(textOf(box.ask("file:///m/a/2.flac").payload) == "img:cover", "a name no file can have is passed over");
}

void testUnusable() {
    g_context = "one that can't be used";
    const std::string track = "file:///m/a/1.flac";
    const struct {
        const char *file;       // cover.jpg
        ArtHostAnswer host;
        ArtAnswer want;
        const char *what;
    } kRows[] = {
        {"cut:x", {ArtAnswer::NotFound, nullptr}, ArtAnswer::Failed, "a cover that won't render outweighs a not-found"},
        {"cut:x", {ArtAnswer::Image, sharedBytes("text")}, ArtAnswer::Failed, "and bytes that are no image"},
        {"cut:x", {ArtAnswer::Image, sharedBytes("img:host")}, ArtAnswer::Image, "but not an image"},
        {"text", {ArtAnswer::NotFound, nullptr}, ArtAnswer::NotFound, "text in a cover's name is no cover"},
        {"text", {ArtAnswer::Image, sharedBytes("text")}, ArtAnswer::NotFound, "nor is it from the host"},
        {"text", {ArtAnswer::Image, sharedBytes("cut:host")}, ArtAnswer::Failed, "the host's that won't render"},
        {"text", {ArtAnswer::Image, sharedBytes("raw:host")}, ArtAnswer::Failed, "or encode"},
        {"text", {ArtAnswer::Failed, nullptr}, ArtAnswer::Failed, "an error is an error"},
        {"text", {ArtAnswer::Aborted, nullptr}, ArtAnswer::Failed, "an abort nobody here sent says as little"},
    };
    for (const auto &row : kRows) {
        Box box;
        box.files->addFile("/m/a/cover.jpg", row.file);
        box.host.tracks[track].answer = row.host;
        const ArtAsked asked = box.ask(track);
        CHECK(asked.answer == row.want, row.what);
        CHECK((asked.payload != nullptr) == (row.want == ArtAnswer::Image), row.what);
    }

    Box box;
    box.files->addFile("/m/a/cover.jpg", "cut:x");
    box.files->addFile("/m/a/folder.jpg", "img:folder");
    CHECK(textOf(box.ask(track).payload) == "img:folder", "the next name has its turn");

    Box large;
    large.host.none(track);
    large.files->addFile("/m/a/cover.jpg", "img:x");
    large.files->setInfo("/m/a/cover.jpg", [](jl::FileInfo &info) { info.size = kMaxCoverFileBytes + 1; });
    CHECK(large.ask(track).answer == ArtAnswer::Failed && large.ask(track).answer == ArtAnswer::Failed, "one that's too large");
    CHECK(large.log->lines == std::vector<std::string>{"Cover file over 128 MiB, not read: <cover.jpg>"}, "said once");
    large.files->setInfo("/m/a/cover.jpg", [](jl::FileInfo &info) { info.size = kMaxCoverFileBytes; });
    CHECK(large.ask(track).answer == ArtAnswer::Image, "that much is read");
    large.files->addFile("/m/a/cover.png", "img:y");
    large.files->setInfo("/m/a/cover.jpg", [](jl::FileInfo &info) { info.size = kMaxCoverFileBytes + 1; });
    large.files->setInfo("/m/a/cover.png", [](jl::FileInfo &info) { info.size = kMaxCoverFileBytes + 1; });
    CHECK(large.ask(track).answer == ArtAnswer::Failed && large.log->lines.size() == 2, "another file is said too");

    Box vast;
    vast.host.none(track);
    vast.files->addFile("/m/a/cover.jpg", "vast:x");
    CHECK(vast.ask(track).answer == ArtAnswer::Failed && vast.ask(track).answer == ArtAnswer::Failed, "one of too many pixels");
    CHECK(vast.log->lines == std::vector<std::string>{"Cover over 100 megapixels, not shown: <cover.jpg>"}, "said once");
    vast.files->addFile("/m/a/folder.jpg", "img:folder");
    CHECK(textOf(vast.ask(track).payload) == "img:folder", "the next name has its turn then too");
    const std::string other = "mac-volume://A1/m/b/1.flac";
    vast.host.image(other, "vast:host");
    CHECK(vast.ask(other).answer == ArtAnswer::Failed && vast.ask(other).answer == ArtAnswer::Failed, "the host's");
    CHECK(vast.log->lines.size() == 2 && vast.log->lines.back() == "Cover over 100 megapixels, not shown: " + other, "said once by its track");

    Box unread;
    unread.host.none(track);
    unread.files->addFile("/m/a/cover.jpg", "img:x");
    unread.files->failCall(3);  // After a look at the folder and one at the file.
    CHECK(unread.ask(track).answer == ArtAnswer::Failed, "one that can't be read");

    Box throws;
    struct Broken final : ArtFolders {
        std::optional<std::string> resolve(const std::string &) override { throw std::runtime_error("no luck"); }
        std::optional<File> file(const std::string &, const std::string &) override { return std::nullopt; }
    };
    throws.platform.folders = std::make_shared<Broken>();
    throws.make();
    throws.host.none(track);
    CHECK(throws.ask(track).answer == ArtAnswer::Failed, "a throw is an error");
    CHECK(throws.log->lines == std::vector<std::string>{"Album art file load error: no luck"}, "and says so");
}

void testReachable() {
    g_context = "whether a not-found holds";
    Box box;
    const std::string track = "mac-volume://A1/1.flac";
    box.host.none(track);
    CHECK(box.ask(track).reachable, "the track is there");
    box.host.tracks[track].reachable = false;
    const ArtAsked asked = box.ask(track);
    CHECK(asked.answer == ArtAnswer::NotFound && !asked.reachable, "it isn't");
    box.host.tracks[track].noPath = true;
    CHECK(box.ask(track).answer == ArtAnswer::NotFound, "no path to look beside");
}

void testCutShort() {
    g_context = "cut short";
    const std::string track = "file:///m/a/1.flac";
    Box box;
    box.host.none(track).during = [](ArtTrack &t) { t.abort(); };
    CHECK(box.ask(track).answer == ArtAnswer::Aborted, "aborted, a not-found says nothing");
    box.host.image(track, "img:host").during = [](ArtTrack &t) { t.abort(); };
    CHECK(box.ask(track).answer == ArtAnswer::Image, "an image still counts");

    box.files->addFile("/m/a/cover.jpg", "img:cover");
    FakeTrack aborted(box.host, track);
    aborted.abort();
    CHECK(textOf(box.fetcher->ask(aborted, std::nullopt).payload) == "img:host", "one that's aborted looks at no file");

    Box quits;
    quits.host.image(track, "img:host").during = [&](ArtTrack &) { quits.gate.beginShutdown(); };
    CHECK(quits.ask(track).answer == ArtAnswer::Aborted, "at a quit, nothing counts");
    quits.files->addFile("/m/a/cover.jpg", "img:cover");
    const int calls = quits.files->calls();
    CHECK(quits.ask(track).answer == ArtAnswer::Aborted, "still not");
    CHECK_EQ(quits.files->calls(), calls + 1, "and past its folder no file is looked at");
}

void testProbe() {
    g_context = "the probe's";
    struct Marks final : ArtTrace {
        std::vector<std::pair<ArtMark, int32_t>> seen;
        void mark(ArtMark what, int32_t a, int32_t, int32_t) override { seen.emplace_back(what, a); }
    };
    Box box;
    const std::string track = "mac-volume://A1/1.flac";
    box.host.none(track);
    const auto marks = std::make_shared<Marks>();
    box.platform.trace = marks;
    std::optional<ArtAnswer> answer;
    box.platform.beforeFetch = [&](const ArtTrack &) { return answer; };
    box.make();
    CHECK(box.ask(track).answer == ArtAnswer::NotFound, "asked");
    const std::vector<std::pair<ArtMark, int32_t>> want = {
        {ArtMark::HostBegin, 0}, {ArtMark::HostEnd, 0}, {ArtMark::HostBegin, 0}, {ArtMark::HostEnd, 1}};
    CHECK(marks->seen == want, "the host's part, and the check of the track");
    answer = ArtAnswer::Failed;
    CHECK(box.ask(track).answer == ArtAnswer::Failed && box.host.asked.size() == 1, "an answer in the host's place");
}

}  // namespace

int main() {
    testCoverFiles();
    testUnusable();
    testReachable();
    testCutShort();
    testProbe();
    TEST_MAIN_END();
}
