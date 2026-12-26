#include "album_art/PanelSearch.h"
#include "common/tests/Check.h"
#include "PictureSamples.h"

using namespace jl;
using namespace jl::album_art;

namespace {

RemoteArtwork artwork(const std::string& name, RemoteType type = RemoteType::Front) {
    return {.sourceId = "s", .sourceName = "S", .thumbnailUrl = "https://a.example/small/" + name, .fullUrl = "https://a.example/" + name, .resolution = {}, .type = type, .imageHash = {}, .variants = {}};
}
TrackInfo track(std::string album = "Album") {
    TrackInfo t;
    t.artist = "Artist";
    t.album = std::move(album);
    return t;
}

struct Search final : OnlineSearch {
    explicit Search(std::string& log) : story(log) {}
    void search(const TrackInfo& t) override { story += "search " + t.album + "|"; }
    void setAlbum(std::optional<AlbumFacts> album) override { story += "album " + (album ? album->album : "-") + "|"; }
    void cancel() override { story += "cancel|"; }
    std::string& story;
};
struct Footer final : PanelFooter {
    explicit Footer(std::string& log) : story(log) {}
    void searchStarted() override { story += "started|"; }
    void searching(std::optional<std::string> message) override { story += *message + "|"; }
    void setNote(std::string note) override { story += "note " + note + "|"; }
    void showThumbnails(std::vector<FooterThumbnail> thumbnails) override {
        story += "shows";
        spoken.clear();
        for (const FooterThumbnail& t : thumbnails) spoken += t.spoken + "|";
        for (const FooterThumbnail& t : thumbnails) story += " " + t.label.value_or("?") + ":" + *static_cast<const std::string*>(t.picture.get()) + ":" + std::to_string(static_cast<int>(t.size.w));
        story += "|";
    }
    void showError(std::optional<std::string> message) override { story += "error " + *message + "|"; }
    void showPassingError(std::optional<std::string> message) override { story += "passing error " + *message + "|"; }
    void hide() override { story += "hides|"; }
    std::string& story;
    std::string spoken;
};
struct Pictures final : PanelSearch::Client {
    FooterThumbnail thumbnail(SharedBytes bytes) override {
        const std::string text = bytes ? samples::nameOf(*bytes) : "-";
        return {.picture = std::make_shared<const std::string>(text), .size = {static_cast<double>(text.size()), 1}, .label = {}};
    }
};

struct Folder final : AlbumReader {
    void read(const TrackInfo& t, std::function<void(std::optional<AlbumFacts>)> done) override {
        reads = t.album;
        answer = std::move(done);
    }
    void stop() override { reads.clear(); }
    std::string reads;
    std::function<void(std::optional<AlbumFacts>)> answer;
};

struct Panel {
    Panel() {
        http->setAnswer([](const HttpRequest& r) -> Result<HttpResponse> { return FakeHttp::text(200, samples::jpeg(r.url.substr(r.url.rfind('/') + 1))); });
        search = std::make_unique<PanelSearch>([this](SearchEvents e) { events = std::move(e); return std::make_shared<Search>(story); }, std::make_shared<PictureLoader>(http, executor, std::make_shared<samples::FakeCodec>()), footer, std::make_shared<Pictures>(), folder);
    }
    std::string look() { return std::exchange(story, {}); }
    void deliverAll() {
        http->deliverAll();
        executor->runMain();
    }
    std::string story;
    Footer footer{story};
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    SearchEvents events;
    std::shared_ptr<Folder> folder = std::make_shared<Folder>();
    std::unique_ptr<PanelSearch> search;
};

TEST(aSearch) {
    Panel p;
    p.search->start(track());
    CHECK_EQ(p.look(), "search Album|");                           // the footer waits for its start
    p.events.started();
    p.events.progress("Searching S");
    p.events.found({artwork("one"), artwork("three", RemoteType::Booklet)});
    CHECK_EQ(p.look(), "started|Searching S|");
    p.deliverAll();
    CHECK_EQ(p.look(), "shows Front:one:3|shows Front:one:3 Booklet:three:5|");
    CHECK_EQ(p.search->results().size(), 2u);
    CHECK_EQ(p.search->results()[1].fullUrl.value_or(""), "https://a.example/three");
    CHECK_EQ(p.search->resultAt(1), std::optional<std::size_t>(1));
    p.events.failed({ArtworkError::Timeout, "S didn't answer in time."});
    CHECK_EQ(p.look(), "note S didn't answer in time.|");          // the pictures stay
}

TEST(theNextWordKeepsTheSmallPictures) {
    Panel p;
    p.search->start(track());
    p.events.started();
    p.events.progress("Searching S, T");
    p.events.found({artwork("one")});
    p.events.progress("Searching T");                              // none has come yet
    p.deliverAll();
    p.look();
    p.events.found({artwork("one"), artwork("two")});
    p.events.progress("2 images found");
    CHECK_EQ(p.look(), "shows Front:one:3|");
    p.search->start(track("Next"));
    p.look();
    p.events.progress("Searching S, T");                           // of a new search
    CHECK_EQ(p.look(), "Searching S, T|");
}

// The folder is read beside the search, and for no other one.
TEST(theAlbumOfTheFolder) {
    Panel p;
    const AlbumFacts facts{.artist = "Artist", .album = "From the folder"};
    p.search->start(track());
    CHECK_EQ(p.folder->reads, "Album");
    p.folder->answer(facts);
    CHECK_EQ(p.look(), "search Album|album From the folder|");
    p.search->start(track());
    p.folder->answer(std::nullopt);
    CHECK_EQ(p.look(), "search Album|album -|");

    const auto late = p.folder->answer;
    p.search->start(track("Next"));
    late(facts);
    CHECK_EQ(p.look(), "search Next|");
    CHECK_EQ(p.folder->reads, "Next");
    p.search->cancel();
    CHECK_EQ(p.folder->reads, "");
    p.search->start(track());
    p.search->close(p.search->id(), false);
    CHECK_EQ(p.folder->reads, "");
    p.search->start(track());
    p.search->clear();
    CHECK_EQ(p.folder->reads, "");
    p.search->start(track());
    p.look();
    const auto answer = p.folder->answer;
    p.search.reset();
    CHECK_EQ(p.folder->reads, "");
    answer(facts);
    CHECK_EQ(p.look(), "");
}

// Whatever the panel shows by now.
TEST(whatTheResultsAreFor) {
    Panel p;
    CHECK_EQ(p.search->track().album, "");
    p.search->start(track());
    p.events.found({artwork("one")});
    p.search->start(track(""));
    p.search->start(std::nullopt);
    CHECK_EQ(p.search->track().album, "Album");
    p.search->start(track("Next"));
    CHECK_EQ(p.search->track().album, "Next");
}

// After a save of several pictures the results stay.
TEST(aSaveClosesTheSearch) {
    for (const bool ended : {false, true}) {                       // the download has come, and only waits for the main thread
        Panel p;
        p.events.found({artwork("one"), artwork("two")});
        p.http->deliver(1);
        p.executor->runMain();
        p.look();
        if (ended) p.http->deliverAll();
        p.search->close(p.search->id(), false);
        CHECK_EQ(p.look(), "cancel|hides|");
        p.deliverAll();
        CHECK_EQ(p.look(), "");
        CHECK_EQ(p.search->results().size(), 2u);
    }
}

TEST(aSaveClosesOnlyItsOwnSearch) {
    Panel p;
    p.search->start(track());
    p.events.found({artwork("one")});
    const PanelSearch::Id first = p.search->id();
    p.search->start(track("Next"));
    p.events.found({artwork("two")});
    p.look();
    p.search->close(first, true);
    CHECK_EQ(p.look(), "");
    p.deliverAll();
    CHECK_EQ(p.look(), "shows Front:two:3|");
    const PanelSearch::Id second = p.search->id();
    p.search->clear();                                             // the track has changed, and nothing is searched for
    p.look();
    p.search->close(second, true);
    CHECK_EQ(p.look(), "");
}

TEST(whatCannotBeSearchedFor) {
    Panel p;
    p.events.found({artwork("one")});
    p.deliverAll();
    p.look();
    p.search->start(std::nullopt);
    CHECK_EQ(p.look(), "");
    p.search->start(track(""));
    CHECK_EQ(p.look(), "error Insufficient metadata for search|");
    CHECK_EQ(p.search->results().size(), 1u);                      // the old ones stay
    p.search->start(track());
    CHECK_EQ(p.look(), "search Album|");
    CHECK(p.search->results().empty());
    p.events.failed({ArtworkError::NoResults, "No cover found."});
    CHECK_EQ(p.look(), "passing error No cover found.|");
}

// Whether by "Cancel" or by closing what was found.
TEST(cancelled) {
    for (const bool ended : {false, true}) {                       // the download has come, and only waits for the main thread
        Panel p;
        p.events.found({artwork("one"), artwork("two")});
        p.http->deliver(0);
        p.executor->runMain();
        CHECK_EQ(p.look(), "shows Front:one:3|");
        if (ended) p.http->deliverAll();
        p.search->cancel();
        CHECK_EQ(p.look(), "cancel|hides|");
        p.deliverAll();
        CHECK_EQ(p.look(), "");
        CHECK_EQ(p.search->results().size(), 2u);
    }
}

TEST(whatAScreenReaderSays) {
    Panel p;
    RemoteArtwork vinyl = artwork("one"), unknown = artwork("two", RemoteType::Booklet);
    vinyl.resolution = {1400, 1399.6};
    vinyl.variants = {"Vinyl"};
    p.events.found({vinyl, unknown});
    p.deliverAll();
    CHECK_EQ(p.footer.spoken, "Front Cover (Vinyl), S, 1400 by 1400|Booklet, S|");
}

TEST(clearForgetsThem) {
    Panel p;
    p.events.found({artwork("one")});
    p.search->clear();
    CHECK_EQ(p.look(), "cancel|hides|");
    CHECK(p.search->results().empty());
    p.deliverAll();
    CHECK_EQ(p.look(), "");
    CHECK(!p.search->resultAt(0));

    p.events.found({artwork("one")});
    p.search->clear();
    p.events.found({artwork("one")});                              // the same album again
    CHECK_EQ(p.http->requests().size(), 3u);                       // the ended download doesn't count
}

TEST(forgottenAfterASave) {
    Panel p;
    p.search->start(track());
    p.events.found({artwork("one")});
    p.search->close(p.search->id(), true);
    CHECK_EQ(p.look(), "search Album|cancel|hides|");
    CHECK(p.search->results().empty());
    p.events.found({artwork("one"), artwork("two")});              // the same album again
    p.deliverAll();
    CHECK_EQ(p.look(), "shows Front:one:3|shows Front:one:3 Front:two:3|");
}

// What the search has still under way finds nobody.
TEST(thePanelHasGone) {
    Panel p;
    p.search->start(track());
    p.events.found({artwork("one")});
    p.look();
    p.search.reset();
    CHECK_EQ(p.look(), "");
    p.events.started();
    p.events.progress("Searching S");
    p.events.found({artwork("two")});
    p.events.failed({});
    p.deliverAll();
    CHECK_EQ(p.look(), "");
}

}  // namespace
