//
//  BrowserLogicTests.cpp
//
//  Unit tests for browser panel decisions: the active-list matrix,
//  pagination gate and math, back-button routing, mode-change
//  no-op rules, and pasted-link recognition.
//

#include "tidal/BrowserLogic.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

using Texts = std::vector<std::string>;

TEST(activeListMatrix) {
    // Exactly one list is active for every (mode, searchType, section) combo
    BrowseMode modes[] = {
        BrowseMode::SearchResults, BrowseMode::AlbumTracks,
        BrowseMode::ArtistTopTracks, BrowseMode::ArtistAlbums,
        BrowseMode::LibraryList, BrowseMode::PlaylistTracks,
    };
    for (size_t m = 0; m < 6; m++) {
        for (int st = 0; st <= 2; st++) {
            for (int ls = 0; ls <= 2; ls++) {
                int active = 0;
                active += isShowingTracks(modes[m], (SearchType)st, (LibrarySection)ls) ? 1 : 0;
                active += isShowingAlbums(modes[m], (SearchType)st, (LibrarySection)ls) ? 1 : 0;
                active += isShowingArtists(modes[m], (SearchType)st) ? 1 : 0;
                active += isShowingPlaylists(modes[m], (LibrarySection)ls) ? 1 : 0;
                CHECK_EQ(active, 1);  // exactly one active list for mode=
            }
        }
    }

    // Spot-check the specific routing
    CHECK(isShowingTracks(BrowseMode::AlbumTracks, SearchType::Albums, LibrarySection::Playlists));  // album drill-down always shows tracks
    CHECK(isShowingAlbums(BrowseMode::ArtistAlbums, SearchType::Tracks, LibrarySection::FavTracks));  // artist albums drill-down always shows albums
    CHECK(isShowingTracks(BrowseMode::LibraryList, SearchType::Albums, LibrarySection::FavTracks));  // library fav-tracks shows tracks regardless of search type
    CHECK(isShowingArtists(BrowseMode::SearchResults, SearchType::Artists));  // artist search shows artists
    CHECK(isShowingPlaylists(BrowseMode::LibraryList, LibrarySection::Playlists));  // library playlists section shows playlists
}

TEST(drillDownAndRoot) {
    CHECK(!isDrillDown(BrowseMode::SearchResults));  // search results is root
    CHECK(!isDrillDown(BrowseMode::LibraryList));  // library list is root
    CHECK(isDrillDown(BrowseMode::AlbumTracks));  // album tracks is drill-down
    CHECK(isDrillDown(BrowseMode::ArtistTopTracks));  // artist top tracks is drill-down
    CHECK(isDrillDown(BrowseMode::ArtistAlbums));  // artist albums is drill-down
    CHECK(isDrillDown(BrowseMode::PlaylistTracks));  // playlist tracks is drill-down

    CHECK_EQ(rootMode(PanelMode::Search), BrowseMode::SearchResults);  // search panel roots at search results
    CHECK_EQ(rootMode(PanelMode::Library), BrowseMode::LibraryList);  // library panel roots at library list
}

TEST(rowsOfAContextMenu) {
    using Rows = std::vector<std::int64_t>;
    const Rows none, several = {2, 3, 4};
    CHECK(contextMenuRows(3, several) == several);   // a click inside the selection acts on all of it
    CHECK(contextMenuRows(7, several) == Rows{7});   // outside, on that row alone
    CHECK(contextMenuRows(0, several) == Rows{0});
    CHECK(contextMenuRows(7, none) == Rows{7});      // nothing selected, the clicked row
    CHECK(contextMenuRows(-1, several) == several);  // no clicked row, the selection
    CHECK(contextMenuRows(-1, none).empty());

    CHECK_EQ(contextMenuRow(0, 2), 0);
    CHECK_EQ(contextMenuRow(7, -1), 7);
    CHECK_EQ(contextMenuRow(-1, 2), 2);
    CHECK_EQ(contextMenuRow(-1, -1), -1);
}

TEST(endOfEditing) {
    CHECK(searchesAtEndOfEditing(true, false));   // Enter repeats the last search too
    CHECK(searchesAtEndOfEditing(true, true));
    CHECK(searchesAtEndOfEditing(false, true));   // a click before the debounce has fired
    CHECK(!searchesAtEndOfEditing(false, false));
}

TEST(loadMoreGate) {
    // Within 100pt of bottom, idle -> trigger
    CHECK(shouldLoadMore({true, false, false, 850, 100, 1000}));  // near bottom triggers
    // Exactly at threshold (offset+visible == content-100) -> trigger
    CHECK(shouldLoadMore({true, false, false, 800, 100, 1000}));  // threshold boundary triggers
    // Far from bottom -> no
    CHECK(!shouldLoadMore({true, false, false, 0, 100, 1000}));  // far from bottom does not trigger
    // Gate flags each block independently
    CHECK(!shouldLoadMore({false, false, false, 900, 100, 1000}));  // no more results blocks
    CHECK(!shouldLoadMore({true, true, false, 900, 100, 1000}));  // in-flight page blocks
    CHECK(!shouldLoadMore({true, false, true, 900, 100, 1000}));  // active search blocks
}

TEST(paginationMath) {
    CHECK_EQ(offsetAfterSearchPage(0, 50), 50);  // first page offset
    CHECK_EQ(offsetAfterSearchPage(50, 37), 87);  // short page offset
    CHECK_EQ(offsetAfterSearchPage(100, 0), 100);  // empty page keeps offset

    CHECK(hasMorePages(50, 50));  // full page -> more
    CHECK(hasMorePages(51, 50));  // overfull page -> more
    CHECK(!hasMorePages(49, 50));  // short page -> done
    CHECK(!hasMorePages(0, 50));  // empty page -> done
}

TEST(backRouting) {
    CHECK(backReturnsToArtistAlbums(BrowseMode::ArtistTopTracks, true));  // top tracks with artist goes back to artist albums
    CHECK(!backReturnsToArtistAlbums(BrowseMode::ArtistTopTracks, false));  // top tracks without artist collapses to root
    // Was asserted the other way round, which is the bug: opening an album from
    // an artist and pressing back dropped the whole artist context.
    CHECK(backReturnsToArtistAlbums(BrowseMode::AlbumTracks, true));  // album tracks opened from an artist goes back to that artist's albums
    CHECK(!backReturnsToArtistAlbums(BrowseMode::AlbumTracks, false));  // album tracks opened from a search collapses to root
    CHECK(!backReturnsToArtistAlbums(BrowseMode::ArtistAlbums, true));  // artist albums is the top of the artist path, so back leaves it
    CHECK(!backReturnsToArtistAlbums(BrowseMode::PlaylistTracks, true));  // playlist tracks ignores stale artist context
    CHECK(!backReturnsToArtistAlbums(BrowseMode::PlaylistTracks, false));  // playlist tracks collapses to root
}

TEST(modeChangeNoOps) {
    CHECK(isSearchTypeChangeNoOp(SearchType::Tracks, SearchType::Tracks, BrowseMode::SearchResults));  // same type at search results is no-op
    CHECK(!isSearchTypeChangeNoOp(SearchType::Tracks, SearchType::Albums, BrowseMode::SearchResults));  // different type is not no-op
    CHECK(!isSearchTypeChangeNoOp(SearchType::Tracks, SearchType::Tracks, BrowseMode::AlbumTracks));  // same type inside drill-down still exits drill-down

    CHECK(isLibrarySectionChangeNoOp(LibrarySection::Playlists, LibrarySection::Playlists, BrowseMode::LibraryList));  // same section at library list is no-op
    CHECK(!isLibrarySectionChangeNoOp(LibrarySection::Playlists, LibrarySection::FavTracks, BrowseMode::LibraryList));  // different section is not no-op
    CHECK(!isLibrarySectionChangeNoOp(LibrarySection::Playlists, LibrarySection::Playlists, BrowseMode::PlaylistTracks));  // same section inside drill-down still reloads
}

// The list must not promise a quality playback cannot deliver: audioQuality
// carries the release's nominal quality, mediaMetadata.tags what really exists.
TEST(qualityBadge) {
    std::optional<std::string> q;

    q = displayQuality("LOSSLESS", Texts{"LOSSLESS"});
    CHECK(q == "LOSSLESS");  // lossless tag keeps Lossless

    q = displayQuality("HI_RES_LOSSLESS", Texts{"HIRES_LOSSLESS", "LOSSLESS"});
    CHECK(q == "HI_RES_LOSSLESS");  // hi-res tag keeps Hi-Res

    // The reported bug: advertised LOSSLESS, but no lossless master exists.
    q = displayQuality("LOSSLESS", Texts{});
    CHECK(q == "HIGH");  // empty tags caps the claim at High

    q = displayQuality("LOSSLESS", Texts{"DOLBY_ATMOS"});
    CHECK(q == "HIGH");  // tags without a lossless format cap at High

    q = displayQuality("HI_RES_LOSSLESS", Texts{});
    CHECK(q == "HIGH");  // hi-res claim without tags caps at High

    // MQA counts as lossless-bearing.
    q = displayQuality("HI_RES", Texts{"MQA"});
    CHECK(q == "HI_RES");  // MQA tag keeps the hi-res claim

    // No mediaMetadata in the response: nothing better to go on, leave as-is.
    q = displayQuality("LOSSLESS", {});
    CHECK(q == "LOSSLESS");  // absent tags leave audioQuality alone

    // Lossy claims are never rewritten, and a missing one stays missing.
    q = displayQuality("HIGH", Texts{});
    CHECK(q == "HIGH");  // High claim untouched
    CHECK(displayQuality({}, Texts{}) == std::nullopt);  // no quality stays none
}

// mediaTags describes what Tidal actually holds, so it decides in both
// directions -- not only as a downward cap.
TEST(qualityBadgeFromTags) {
    const Texts hiResTags = Texts{"LOSSLESS", "HIRES_LOSSLESS"};
    const Texts losslessTags = Texts{"LOSSLESS"};
    const Texts lossyTags = Texts{"SONY_360RA"};
    std::optional<std::string> q;

    // Tags ahead of audioQuality: believe the tags.
    q = displayQuality("LOSSLESS", hiResTags);
    CHECK_EQ(q, "HI_RES_LOSSLESS");  // HIRES_LOSSLESS tag raises the badge

    q = displayQuality("HIGH", losslessTags);
    CHECK_EQ(q, "LOSSLESS");  // a lossless tag raises a HIGH claim

    // Tags behind the claim: cap it.
    q = displayQuality("LOSSLESS", lossyTags);
    CHECK_EQ(q, "HIGH");  // unbacked lossless claim is capped

    // Nothing to go on: leave it alone.
    q = displayQuality("LOSSLESS", {});
    CHECK_EQ(q, "LOSSLESS");  // absent mediaMetadata leaves audioQuality untouched

    q = displayQuality("HIGH", Texts{});
    CHECK_EQ(q, "HIGH");  // an empty tag list does not invent a quality
}

static void checkLink(std::string_view query, PastedLinkKind kind, std::string_view trackId, std::string_view albumId) {
    const auto link = pastedLink(query);
    CHECK(link.has_value());  // link recognised
    if (!link) return;
    CHECK_EQ(link->kind, kind);  // kind for
    CHECK_EQ(link->trackId, trackId);  // trackID for
    CHECK_EQ(link->albumId, albumId);  // albumID for
}

TEST(pastedLinkOrdinaryText) {
    const Texts texts = Texts{
        "", "   ", "\n\t", "daft punk", "tidal", "track/123",
        "https://example.com/track/123", "http://tidal.com/track/123",
        "see https://tidal.com/browse/track/123",
    };
    for (const std::string &text : texts) {
        CHECK(!pastedLink(text));  // ordinary text is not a link: '
    }
    CHECK(!pastedLink({}));  // no query is not a link
}

TEST(pastedTrackAndAlbumLinks) {
    typedef PastedLinkKind K;
    const K track = PastedLinkKind::Track;
    const K album = PastedLinkKind::Album;

    checkLink("tidal://track/123", track, "123", "");
    checkLink("  tidal://track/123\n", track, "123", "");
    checkLink("tidal://track/123?q=LOSSLESS", track, "123", "");
    checkLink("tidal://album/456", album, "", "456");

    // Share links end in "?u" or "/u"
    checkLink("https://tidal.com/browse/track/123", track, "123", "");
    checkLink("https://tidal.com/browse/track/123?u", track, "123", "");
    checkLink("https://tidal.com/browse/track/123/u", track, "123", "");
    checkLink("https://listen.tidal.com/track/123", track, "123", "");
    checkLink("https://www.tidal.com/album/456", album, "", "456");
    checkLink("https://tidal.com/browse/album/456/u", album, "", "456");

    // Album + track: a track link with both IDs known
    checkLink("https://listen.tidal.com/album/456/track/123", track, "123", "456");
    checkLink("https://tidal.com/browse/album/456/track/123?u", track, "123", "456");
    checkLink("https://tidal.com/browse/album/456/track/123/u", track, "123", "456");

    // A malformed track segment costs the link its track, not its album
    checkLink("https://listen.tidal.com/album/456/track/12x", album, "", "456");
    checkLink("https://listen.tidal.com/album/456/track/", album, "", "456");
}

TEST(pastedUnsupportedLinks) {
    const PastedLinkKind unsupported = PastedLinkKind::Unsupported;
    checkLink("https://tidal.com/browse/playlist/0d5165ae-81e3-4864-ab7c-2cd0b03f3d4d",
              unsupported, "", "");
    checkLink("tidal://playlist/0d5165ae-81e3", unsupported, "", "");
    checkLink("https://tidal.com/browse/artist/789", unsupported, "", "");
    checkLink("https://listen.tidal.com/artist/789/u", unsupported, "", "");

    // TIDAL addresses the parser does not read are links all the same
    checkLink("https://tidal.com/browse/mix/0123abcdef", unsupported, "", "");
    checkLink("https://tidal.com/browse/track/abc", unsupported, "", "");
    checkLink("https://tidal.com/", unsupported, "", "");

    // An ID smuggling a path never yields an ID to request
    checkLink("tidal://track/1%2F..%2Fusers", unsupported, "", "");
}
