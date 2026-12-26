#include "HostFakes.h"
#include "album_art/fb2k/MatchTrial.h"

namespace {

struct Codec final : ImageCodec {
    Result<Size> readSize(ByteView) override { return Size{700, 700}; }
    Result<Image> decode(ByteView, int) override { return Image{700, 700, true, {}}; }
    Result<Bytes> encodeJpeg(const Image&, double) override { return Error{}; }
    Result<Bytes> encodePng(const Image&) override { return Error{}; }
};

// Has a cover for each album named "Right", and another edition of all others.
struct Source final : ArtworkSource {
    const char* id() const override { return "s"; }
    const char* name() const override { return "Source"; }
    void search(const TrackInfo& t, Millis, Done done) override {
        RemoteArtwork a;
        a.sourceName = "Source";
        a.fullUrl = "full";
        a.claim = {.id = "1", .artist = t.artist, .album = t.album == "Right" ? t.album : t.album + " (Deluxe)"};
        done({a}, std::nullopt);
    }
    void tracks(const std::string&, TracksDone done) override { done(TrackList{{1, 1, "1", 60}, {1, 2, "2", 60}, {1, 3, "3", 60}}, std::nullopt); }
    void cancel() override {}
};

struct Quiet final : Log { void line(std::string_view) override {} };

struct Bench : World {
    std::string add(const std::string& folder, const std::string& album) {
        for (const char* n : {"1", "2", "3"}) {
            files->addFile(folder + n + ".flac", "x");
            database.knows("file://" + folder + n + ".flac", 0, {{"ARTIST", "Band"}, {"ALBUM", album}, {"TITLE", n}, {"TRACKNUMBER", n}});
        }
        return "file://" + folder;
    }
    void run() { do executor().runAll(); while (http->deliver()); }
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>([](const HttpRequest&) { return FakeHttp::text(200, std::string("\xFF\xD8\xFF\xDA\0\x02pixels\xFF\xD9", 14)); });
};

}  // namespace

TEST(theReport) {
    host();
    Bench w;
    const auto clock = std::shared_ptr<Clock>(std::shared_ptr<void>(), &executor().clock());
    const auto shared = std::shared_ptr<Executor>(std::shared_ptr<void>(), &executor());
    const auto codec = std::make_shared<Codec>();
    trial::MatchTrial trial({std::make_shared<CoverFinder>([] { return ArtworkSources{std::make_shared<Source>()}; }, std::make_shared<PictureLoader>(w.http, shared, codec), codec, shared, clock, std::make_shared<Quiet>()),
             w.files, "C:\\Profile\\foo_jl_album_art"});
    const std::string right = w.add("C:\\Music\\A\\", "Right"), other = w.add("C:\\Music\\B\\", "Tab\there"), mixed = w.add("C:\\Music\\C\\", "Right");
    w.database.knows(mixed + "2.flac", 0, {{"ARTIST", "Band"}, {"ALBUM", "Another"}});
    const std::vector<std::string> before = w.files->paths();

    metadb_handle_list tracks;
    for (const std::string& path : {right + "2.flac", right + "1.flac", std::string("http://radio.example/x"), other + "1.flac", mixed + "1.flac"}) tracks.add_item(w.track(path));
    metadb_handle_list one;
    one.add_item(w.track(mixed + "1.flac"));
    trial.start(tracks);
    trial.start(one);                                              // it goes on with the first
    w.run();
    const std::string report = "C:\\Profile\\foo_jl_album_art\\match-trial.tsv";
    CHECK_EQ(w.files->textAt(report).value_or(""),
             "Folder\tTracks\tAlbum\tVerdict\tLevel\tReason\tSource\tFound\tPicture\tSize\tAll answered\tNot taken\n"
             "C:\\Music\\A\t3\tBand - Right\tCover found\tProved\tSame artist, title and 3 tracks\tSource\tBand - Right\tfull\t700 x 700\tyes\t\n"
             "C:\\Music\\B\t3\tBand - Tab here\tNo cover\tPossible\tAnother edition: Tab here (Deluxe)\t\t\t\t\tyes\tSource: Possible, Band - Tab here (Deluxe), Another edition: Tab here (Deluxe), full\n"
             "C:\\Music\\C\t\t\tSeveral albums in this folder\t\t\t\t\t\t\t\t\n");
    std::vector<std::string> after = w.files->paths();             // nothing else was written
    std::erase_if(after, [](const std::string& p) { return p.starts_with("C:\\Profile"); });
    CHECK(after == before);

    trial.start(one);                                              // a new report
    w.run();
    CHECK_EQ(text::split(w.files->textAt(report).value_or(""), "\n").size(), 3u);

    w.files->remove(report);
    w.http->setAnswer([](const HttpRequest&) { hostShutdownGate().beginShutdown(); return FakeHttp::text(404, ""); });
    trial.start(tracks);                                           // the quit comes while the first cover loads
    w.run();
    CHECK(!w.files->exists(report));
    const std::size_t said = FakeConsole::lines.size();
    trial.start(tracks);
    CHECK_EQ(FakeConsole::lines.size(), said);
}
