#include "biography/ShownTrack.h"
#include "common/tests/Check.h"
using namespace jl::biography;

namespace {
const std::string kA = "a0000000-0000-0000-0000-000000000000", kB = "b0000000-0000-0000-0000-000000000000";

// "A a0000000 + B", with the first part of the IDs.
std::string artists(const ArtistQuery& q) {
    std::string out;
    for (const auto& a : q.artists) out += (out.empty() ? "" : " + ") + a.name + (a.mbid ? " " + a.mbid->substr(0, 8) : "");
    return out;
}
std::string artists(std::vector<Tag> tags) { return artists(artistQuery(readerOf(std::move(tags)))); }
}

TEST(the_track) {
    struct Case { Follow follow; bool selected, playing, newer; Shown shown; };
    const Case cases[] = {
        {Follow::Last, false, false, false, Shown::Nothing}, {Follow::Last, false, false, true, Shown::Nothing},
        {Follow::Last, false, true, false, Shown::Playing}, {Follow::Last, false, true, true, Shown::Playing},
        {Follow::Last, true, false, false, Shown::Selection}, {Follow::Last, true, false, true, Shown::Selection},
        {Follow::Last, true, true, false, Shown::Playing}, {Follow::Last, true, true, true, Shown::Selection},
        {Follow::Playing, false, false, false, Shown::Nothing}, {Follow::Playing, false, false, true, Shown::Nothing},
        {Follow::Playing, false, true, false, Shown::Playing}, {Follow::Playing, false, true, true, Shown::Playing},
        {Follow::Playing, true, false, false, Shown::Nothing}, {Follow::Playing, true, false, true, Shown::Nothing},
        {Follow::Playing, true, true, false, Shown::Playing}, {Follow::Playing, true, true, true, Shown::Playing},
        {Follow::SelectionFirst, false, false, false, Shown::Nothing}, {Follow::SelectionFirst, false, false, true, Shown::Nothing},
        {Follow::SelectionFirst, false, true, false, Shown::Playing},
        {Follow::SelectionFirst, false, true, true, Shown::Playing},
        {Follow::SelectionFirst, true, false, false, Shown::Selection}, {Follow::SelectionFirst, true, false, true, Shown::Selection},
        {Follow::SelectionFirst, true, true, false, Shown::Selection}, {Follow::SelectionFirst, true, true, true, Shown::Selection}};
    for (const Case& c : cases) CHECK_EQ(static_cast<int>(shownTrack(c.follow, c.selected, c.playing, c.newer)), static_cast<int>(c.shown));
}

TEST(the_name) {
    std::vector<Tag> tags{{"COMPOSER", {"E"}}, {"PERFORMER", {"D"}}, {"ALBUM ARTIST", {"B"}}, {"ARTIST", {"A"}}};
    CHECK_EQ(artists(tags), "A");
    tags[3].values = {""};
    CHECK_EQ(artists(tags), "B");
    tags[2] = {"AlbumArtist", {"C"}};
    CHECK_EQ(artists(tags), "C");
    tags[2].values = {" "};
    CHECK_EQ(artists(tags), "D");
    CHECK_EQ(artists({{"COMPOSER", {"E"}}}), "");
    CHECK_EQ(artists({{"ALBUM ARTIST", {""}}, {"ALBUMARTIST", {"C"}}}), "C");
    CHECK_EQ(artists({{"ARTIST", {"A", "", "B"}}}), "A + B");
}

TEST(names_that_stand_for_nobody) {
    CHECK_EQ(artists({{"ARTIST", {"Various Artists"}}, {"ALBUM ARTIST", {"[unknown]"}}, {"PERFORMER", {"D"}}}), "D");
    CHECK_EQ(artists({{"ARTIST", {"VA", "A"}}}), "A");
    CHECK_EQ(artists({{"ARTIST", {"Various Artists"}}, {"ALBUM ARTIST", {"VA"}}}), "Various Artists");
}

TEST(ids) {
    for (const char* tag : {"MUSICBRAINZ_ARTISTID", "MusicBrainz Artist Id", "musicbrainz_artist_id"}) {
        CHECK_EQ(artists({{"ARTIST", {"A"}}, {tag, {kA}}}), "A a0000000");
        CHECK_EQ(artists({{"ARTIST", {""}}, {"ALBUM ARTIST", {"B"}}, {tag, {kA}}}), "B");
        CHECK_EQ(artists({{"PERFORMER", {"D"}}, {tag, {kA}}}), "D");
    }
    for (const char* tag : {"MUSICBRAINZ_ALBUMARTISTID", "MusicBrainz Album Artist Id"}) {
        CHECK_EQ(artists({{"ALBUM ARTIST", {"B"}}, {tag, {kB}}}), "B b0000000");
        CHECK_EQ(artists({{"ALBUMARTIST", {"B"}}, {tag, {kB}}}), "B b0000000");
        CHECK_EQ(artists({{"ARTIST", {"A"}}, {"ALBUM ARTIST", {"B"}}, {tag, {kB}}}), "A");
    }
    for (const char* tag : {"MUSICBRAINZ_ALBUMID", "MusicBrainz Album Id"}) CHECK(artistQuery(readerOf({{tag, {kA}}})).releaseId == kA);
    CHECK_EQ(artists({{"ARTIST", {"A", "B"}}, {"MUSICBRAINZ_ARTISTID", {kA, kB}}}), "A a0000000 + B b0000000");
    CHECK_EQ(artists({{"ARTIST", {"VA", "B"}}, {"MUSICBRAINZ_ARTISTID", {kA, kB}}}), "B b0000000");   // by position
    CHECK_EQ(artists({{"ARTIST", {"A feat. B"}}, {"MUSICBRAINZ_ARTISTID", {kA, kB}}}), "A feat. B");
    CHECK_EQ(artists({{"ARTIST", {"A", "B"}}, {"MUSICBRAINZ_ARTISTID", {kA}}}), "A + B");
    CHECK_EQ(artists({{"ARTIST", {"A", "B"}}, {"MUSICBRAINZ_ARTISTID", {"none", kB}}}), "A + B b0000000");
    CHECK_EQ(artists({{"ARTIST", {"A"}}, {"MUSICBRAINZ_ARTISTID", {" A0000000-0000-0000-0000-000000000000 "}}}), "A a0000000");
    CHECK(!artistQuery(readerOf({{"MUSICBRAINZ_ALBUMID", {"x"}}})).releaseId);
}

TEST(album_and_title) {
    const ArtistQuery q = artistQuery(readerOf({{"Album", {"Floods"}}, {"title", {"Rain"}}}));
    CHECK_EQ(q.album, "Floods");
    CHECK_EQ(q.title, "Rain");
}

TEST(what_a_stream_says) {
    const auto stream = [](std::vector<Tag> tags) { const ArtistQuery q = streamQuery(readerOf(std::move(tags))); return artists(q) + " | " + q.title; };
    CHECK_EQ(stream({{"TITLE", {"Singer - A Song - Live"}}}), "Singer | A Song - Live");
    CHECK_EQ(stream({{"TITLE", {"Singer - A Song"}}, {"ARTIST", {"Other"}}}), "Other | Singer - A Song");
    CHECK_EQ(stream({{"TITLE", {"Jay-Z"}}}), " | Jay-Z");
    CHECK_EQ(stream({{"TITLE", {" - A Song"}}}), " |  - A Song");
    CHECK_EQ(artists(artistQuery(readerOf({{"TITLE", {"Singer - A Song"}}}))), "");
}
