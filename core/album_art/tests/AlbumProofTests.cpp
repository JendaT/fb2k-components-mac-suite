#include "SourceFixtures.h"
#include "album_art/AlbumProof.h"

using namespace fixtures;

namespace {

struct Lists final : ArtworkSource {
    const char* id() const override { return "s"; }
    const char* name() const override { return "S"; }
    void search(const TrackInfo&, Millis, Done) override {}
    void tracks(const std::string& albumId, TracksDone done) override {
        asked += albumId + " ";
        const auto list = lists.find(albumId);
        const std::optional<SourceError> failed = error;
        if (once) error.reset();
        done(list == lists.end() ? std::nullopt : std::optional(list->second), failed);
    }
    void cancel() override {}
    std::map<std::string, TrackList> lists;
    std::optional<SourceError> error;
    bool once = false;
    std::string asked;
};

TrackList tracks(int n) {
    TrackList out;
    for (int i = 1; i <= n; ++i) out.push_back({1, i, "Song " + std::to_string(i), 100.0 + i});
    return out;
}
RemoteArtwork offer(std::string id, int count, int year = 0, std::string album = "Album") {
    RemoteArtwork a;
    a.claim = {.id = std::move(id), .artist = "Artist", .album = std::move(album), .year = year, .trackCount = count};
    return a;
}
const AlbumFacts kMine{.artist = "Artist", .album = "Album", .year = 1980, .tracks = tracks(10)};

struct Run { Lists source; std::string levels; std::optional<SourceError> error; int calls = 0; };
void prove(Run& r, std::vector<RemoteArtwork> artwork, const AlbumFacts& mine = kMine) {
    r.levels.clear();
    proveAlbum(r.source, mine, std::move(artwork), [&r](std::vector<RemoteArtwork> out, std::optional<SourceError> e) {
        ++r.calls;
        for (const RemoteArtwork& a : out) r.levels += "EPLOW"[static_cast<int>(a.match.level)];
        r.error = std::move(e);
    });
}

TEST(theTwoLikeliest) {
    Run r;
    r.source.lists = {{"near", tracks(10)}, {"exact", tracks(11)}};
    prove(r, {offer("unknown", 0), offer("near", 9), offer("deluxe", 10, 1980, "Album (Deluxe)"), offer("far", 14), offer("late", 10, 2011), offer("exact", 10, 1980), offer("", 10, 1980)});
    CHECK_EQ(r.source.asked, "exact late ");
    CHECK_EQ(r.levels, "LLOOLLL");
    CHECK_EQ(r.calls, 1);
    r.source.asked.clear();
    prove(r, {offer("unknown", 0), offer("near", 9)});
    CHECK_EQ(r.source.asked, "unknown near ");
    CHECK_EQ(r.levels, "LP");
}

TEST(allPicturesOfOneAlbum) {
    Run r;
    r.source.lists = {{"a", tracks(10)}};
    prove(r, {offer("a", 10), offer("a", 10)});
    CHECK_EQ(r.source.asked, "a ");
    CHECK_EQ(r.levels, "PP");
}

TEST(noQuestionWithoutNeed) {
    Run r;
    AlbumFacts tagged = kMine;
    tagged.releaseId = "r";
    RemoteArtwork named = offer("r", 0);
    named.claim.byReleaseId = true;
    prove(r, {named, offer("a", 10)}, tagged);
    CHECK_EQ(r.levels, "EL");
    AlbumFacts noTracks = kMine;
    noTracks.tracks.clear();
    prove(r, {offer("a", 10)}, noTracks);
    CHECK_EQ(r.levels, "L");
    prove(r, {});
    CHECK_EQ(r.source.asked, "");
    CHECK_EQ(r.calls, 3);

    named.type = RemoteType::Back;                                 // the release has no front cover, another may
    prove(r, {named, offer("a", 10)}, tagged);
    CHECK_EQ(r.source.asked, "a ");
}

TEST(errors) {
    Run r;
    r.source.lists = {{"b", tracks(10)}};
    r.source.error = SourceError{ArtworkError::Timeout, "x"};
    prove(r, {offer("a", 10), offer("b", 10)});
    CHECK_EQ(r.source.asked, "a ");
    CHECK(r.error && r.error->code == ArtworkError::Timeout);
    r.source.error = SourceError{ArtworkError::ApiError, "404"};
    r.source.once = true;
    prove(r, {offer("a", 10), offer("b", 10)});
    CHECK_EQ(r.levels, "LP");
    CHECK(r.error && r.error->message == "404");

    // One list fails and the other is of another edition: the likeliest album was never compared.
    r.source.lists = {{"b", tracks(11)}};
    r.source.error = SourceError{ArtworkError::ApiError, "500"};
    r.source.asked.clear();
    prove(r, {offer("a", 10), offer("b", 10)});
    CHECK_EQ(r.source.asked, "a b ");
    CHECK_EQ(r.levels, "LL");
    CHECK(r.error && r.error->message == "500");
}

}  // namespace
