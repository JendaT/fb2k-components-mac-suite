#include "album_art/AlbumMatch.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::album_art;

namespace {

FileFact file(int number, std::string album = "Album", std::string artist = "Artist", std::string albumArtist = {}, int disc = 1) {
    FileFact f;
    f.readable = true;
    f.number = number;
    f.disc = disc;
    f.seconds = 100;
    f.year = 1980;
    f.info.album = std::move(album);
    f.info.artist = std::move(artist);
    f.info.albumArtist = albumArtist.empty() ? f.info.artist : std::move(albumArtist);   // as TrackInfo does it
    f.info.title = "Song " + std::to_string(number);
    return f;
}
FolderVerdict judge(std::vector<FileFact> files) {
    FolderFacts folder;
    folder.listed = true;
    folder.files = std::move(files);
    return judgeFolder(folder);
}
std::string why(std::vector<FileFact> files) { return judge(std::move(files)).why; }

const std::string kSeveral = "Several albums in this folder";

}  // namespace

TEST(oneAlbum) {
    std::vector<FileFact> files{file(1), file(2), file(3)};
    for (FileFact& f : files) f.info.releaseId = "R", f.info.releaseGroupId = "g";
    files[1].info.releaseId = "r";
    FolderVerdict v = judge(files);
    CHECK(v.oneAlbum && v.why.empty());
    CHECK_EQ(v.album.artist + "/" + v.album.album, "Artist/Album");
    CHECK_EQ(v.album.year, 1980);
    CHECK_EQ(v.album.tracks.size(), 3u);
    CHECK(v.album.tracks[2].title == "Song 3" && v.album.tracks[2].number == 3 && v.album.tracks[2].seconds == 100);
    CHECK_EQ(v.album.releaseId.value_or("-"), "R");
    // An id counts only if all have it.
    files[1].info.releaseId = "other";
    files[2].info.releaseGroupId.reset();
    files[2].year = 1990;
    v = judge(files);
    CHECK(v.oneAlbum && !v.album.releaseId && !v.album.releaseGroupId && v.album.year == 0);
}

TEST(sameNamesInOtherWords) {
    CHECK_EQ(why({file(1, "The Album"), file(2, "album"), file(3, "Album (Remastered 2011)")}), "");
    CHECK_EQ(why({file(1, "Album (Disc 1)"), file(1, "Album (Disc 2)", "Artist", {}, 2)}), "");
}

TEST(severalAlbums) {
    CHECK_EQ(why({file(1), file(2, "Another")}), kSeveral);
    CHECK_EQ(why({file(1), file(2, "Album (Live)")}), kSeveral);
    CHECK_EQ(why({file(1), file(1)}), kSeveral);                   // one of them is of another, or in another format
    CHECK_EQ(why({file(1, "Greatest Hits", "A", "A band"), file(2, "Greatest Hits", "B", "B band")}), kSeveral);
    CHECK_EQ(why({file(0), file(0)}), "");
}

TEST(compilations) {
    FolderVerdict v = judge({file(1, "Album", "A"), file(2, "Album", "B"), file(3, "Album", "C")});
    CHECK(v.oneAlbum && v.album.various && v.album.artist.empty());
    v = judge({file(1, "Album", "A", "Various Artists"), file(2, "Album", "B", "Various Artists")});
    CHECK(v.oneAlbum && v.album.various);
    // Guests don't make one.
    v = judge({file(1, "Album", "Band"), file(2, "Album", "Band & Guest"), file(3, "Album", "Band feat. Guest"), file(4, "Album", "Band")});
    CHECK(v.oneAlbum && !v.album.various);
    CHECK_EQ(v.album.artist, "Band");
}

TEST(whatCannotBeJudged) {
    CHECK_EQ(judgeFolder({}).why, "No album folder");
    CHECK_EQ(why({}), "No album folder");
    CHECK_EQ(why({file(1), file(2, "")}), "The tags name no album");
    FileFact image = file(1), broken = file(2);
    image.tracks = 12;
    broken.readable = false;
    CHECK_EQ(why({image}), "Several tracks in one file");
    CHECK_EQ(why({file(1), broken}), "Some files can't be read");
    FolderFacts folder;
    folder.listed = true;
    folder.files = {file(1), file(2)};
    CHECK(judgeFolder(folder).oneAlbum);                           // a cue sheet beside them isn't among the files
    folder.fromCueSheet = true;
    CHECK_EQ(judgeFolder(folder).why, "Several tracks in one file");
    folder = {};
    folder.listed = folder.tooMany = true;
    CHECK_EQ(judgeFolder(folder).why, "Too many files in this folder");
}
