#include "album_art/EmbedRules.h"
#include "common/tests/Check.h"

using namespace jl::album_art;

namespace {

TEST(placesInTheTags) {
    CHECK(embeddedAs(RemoteType::Front) == ArtworkType::Front);
    CHECK(embeddedAs(RemoteType::Back) == ArtworkType::Back);
    CHECK(embeddedAs(RemoteType::Disc) == ArtworkType::Disc);
    CHECK(embeddedAs(RemoteType::Icon) == ArtworkType::Icon);
    CHECK(embeddedAs(RemoteType::Artist) == ArtworkType::Artist);
    // Never over the front cover
    CHECK(!embeddedAs(RemoteType::Booklet));
    CHECK(!embeddedAs(RemoteType::Other));
}

}  // namespace
