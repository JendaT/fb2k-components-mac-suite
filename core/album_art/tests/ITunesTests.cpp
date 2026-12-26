#include "SourceFixtures.h"
#include "album_art/ITunes.h"

using namespace fixtures;

namespace {

TEST(replies) { checkArtwork("itunes", 13, iTunesArtwork); }
TEST(addresses) { checkUrls("itunes", iTunesUrl); }
TEST(searches) { checkSearches("itunes", 10, [](Bench& b) { return std::make_shared<AlbumSearchSource>(kITunes, b.http, b.executor, b.clock); }); }

}  // namespace
