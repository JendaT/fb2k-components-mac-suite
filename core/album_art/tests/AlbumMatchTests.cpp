#include "SourceFixtures.h"
#include "album_art/AlbumMatch.h"
#include "album_art/Deezer.h"
#include "album_art/ITunes.h"
#include "album_art/MusicBrainz.h"
#include "common/Text.h"

#include <map>
#include <set>

using namespace fixtures;

namespace {

char letter(MatchLevel level) { return "EPLOW"[static_cast<int>(level)]; }   // Possible is "O"

// Of the names alone.
char names(const std::string& myArtist, const std::string& myAlbum, const std::string& artist, const std::string& album) {
    return letter(matchAlbum({.artist = myArtist, .album = myAlbum}, {.artist = artist, .album = album}).level);
}
char titles(const std::string& mine, const std::string& theirs) { return names("X", mine, "X", theirs); }

TEST(keys) {
    CHECK_EQ(matchKey("The Dark Side Of The Moon"), "dark side of the moon");
    CHECK_EQ(matchKey("\xC3\x81g\xC3\xA6tis byrjun"), "ag\xC3\xA6tis byrjun");
    CHECK_EQ(matchKey("Sgt. Pepper\xE2\x80\x99s"), matchKey("sgt pepper's"));
    CHECK_EQ(matchKey("Simon & Garfunkel"), "simon and garfunkel");
    CHECK_EQ(matchKey("Another Brick in the Wall, Pt. 2"), "another brick in the wall part 2");
    CHECK_EQ(matchKey("Another Brick In The Wall (Part II) [2011 Remastered Version]"), "another brick in the wall part 2");
    CHECK_EQ(matchKey("Shine On You Crazy Diamond (Parts I\xE2\x80\x93V)"), matchKey("Shine On You Crazy Diamond, Pts. 1-5"));
    CHECK_EQ(matchKey("Song (feat. Somebody)"), "song");
    CHECK_EQ(matchKey("Song feat. Somebody"), "song");
    CHECK_EQ(matchKey("Song - 2011 Remaster"), "song");
    CHECK_EQ(matchKey("Song - Live at Wembley"), "song live at wembley");
    CHECK_EQ(matchKey("Song (Original Mix)"), "song");
    CHECK_EQ(matchKey("(What's the Story) Morning Glory?"), "whats the story morning glory");
    CHECK_EQ(matchKey("Song (unclosed"), "song unclosed");
    CHECK_EQ(matchKey("Up - Down"), "up down");
    for (const char* sign : {"\xC3\xB7", "+", "=", "?", "!!!", "The"}) CHECK(!matchKey(sign).empty());
    CHECK(matchKey("\xC3\xB7") != matchKey("+"));
    CHECK_EQ(matchKey(""), "");
}

TEST(titlesForASecondSearch) {
    const auto plain = [](const char* title) { return withoutEdition(title).value_or("-"); };
    CHECK_EQ(plain("Album (Deluxe Edition)"), "album");
    CHECK_EQ(plain("The Wall (2011 Remastered)"), "wall");
    CHECK_EQ(plain("Some Album - EP"), "some album");
    for (const char* title : {"The Wall", "Hits, Vol. II", "1984", "Live", "", "Up - Down"}) CHECK_EQ(plain(title), "-");
}

TEST(sameNames) {
    CHECK_EQ(titles("The Wall", "THE WALL"), 'L');
    CHECK_EQ(titles("The Wall", "The Wall (2011 Remastered)"), 'L');
    CHECK_EQ(titles("The Wall", "The Wall [Remastered]"), 'L');
    CHECK_EQ(titles("The Wall", "The Wall - Remastered 2011"), 'L');
    CHECK_EQ(titles("The Wall", "The Wall Remastered"), 'L');
    CHECK_EQ(titles("The Wall (CD 1)", "The Wall"), 'L');
    CHECK_EQ(titles("Kindred EP", "Kindred - EP"), 'L');
    CHECK_EQ(titles("Album (Deluxe Edition)", "Album [Deluxe]"), 'L');
    CHECK_EQ(titles("Hits, Vol. II", "Hits Volume 2"), 'L');
    CHECK_EQ(names("AC/DC", "x", "ACDC", "x"), 'L');
    CHECK_EQ(names("JAY-Z & Kanye West", "x", "Kanye West, Jay-Z", "x"), 'L');
    CHECK_EQ(names("The Beatles", "x", "Beatles", "x"), 'L');
    CHECK_EQ(names("A feat. B", "x", "A", "x"), 'L');
    CHECK_EQ(names("V\xC3\xA1rious", "x", "Various Artists", "x"), 'L');
}

TEST(otherEditions) {
    for (const char* other : {"Album (Deluxe)", "Album Deluxe Edition", "Album - EP", "Album (Remixes)", "Album (Super Deluxe) [2019 Remaster]", "Album (25th Anniversary Edition)", "Album (Blue Album)"}) CHECK_EQ(titles("Album", other), 'O');
    CHECK_EQ(titles("Album (25th Anniversary)", "Album (30th Anniversary)"), 'O');
}

TEST(otherAlbums) {
    CHECK_EQ(names("Pink Floyd", "The Wall", "Roger Waters", "The Wall"), 'W');
    CHECK_EQ(names("Pink Floyd", "The Wall", "Pink Floyd", "The Dark Side of the Moon"), 'W');
    CHECK_EQ(names("Artist", "x", "Various Artists", "x"), 'W');
    CHECK_EQ(names("Various Artists", "x", "Artist", "x"), 'W');
    for (const char* other : {"Album (Live)", "Album Live", "Album (Karaoke Version)", "Album - Live at Leeds", "A Tribute to Album", "Album (Tribute)", "Album, Vol. 2", "Album (Volume 2)", "Album 2"}) CHECK_EQ(titles("Album", other), 'W');
    CHECK_EQ(titles("Album (Live)", "Album"), 'W');
    CHECK_EQ(titles("Hits, Vol. 1", "Hits, Vol. 2"), 'W');
    CHECK_EQ(titles("Weezer (Blue Album)", "Weezer (Green Album)"), 'W');
    CHECK_EQ(titles("\xC3\xB7 (Deluxe)", "= (Deluxe)"), 'W');
}

TEST(whatCannotBeCompared) {
    const Match unknown = matchAlbum({.artist = "X", .album = "Y"}, {});
    CHECK(unknown.level == MatchLevel::Possible && unknown.reason.empty());
    CHECK_EQ(names("X", "Y", "X", ""), 'O');
    CHECK_EQ(names("X", "Y", "Z", ""), 'W');
    CHECK_EQ(names("", "Y", "X", "Y"), 'O');
    const std::string kino = "\xD0\x9A\xD0\xB8\xD0\xBD\xD0\xBE", blood = "\xD0\x93\xD1\x80\xD1\x83\xD0\xBF\xD0\xBF\xD0\xB0 \xD0\xBA\xD1\x80\xD0\xBE\xD0\xB2\xD0\xB8";
    CHECK_EQ(names(kino, blood, kino, blood), 'L');
    CHECK_EQ(names(kino, blood, "Kino", "Gruppa krovi"), 'O');
    CHECK_EQ(names("Kino", blood, "Kino", "Gruppa krovi"), 'O');
    CHECK_EQ(names(kino, blood, "Akvarium", blood), 'O');
    CHECK_EQ(names("Akvarium", blood, "Kino", blood), 'W');
}

// The tracks

TrackList tracks(int n, int disc = 1) {
    TrackList out;
    for (int i = 1; i <= n; ++i) out.push_back({disc, i, "Song " + std::string(static_cast<std::size_t>(i), 'a'), 100.0 + i});
    return out;
}
TrackList both(TrackList a, const TrackList& b) {
    a.insert(a.end(), b.begin(), b.end());
    return a;
}
AlbumFacts mine(TrackList list) { return {.artist = "X", .album = "Album", .tracks = std::move(list)}; }
AlbumClaim claim(int count = 0) { return {.id = "1", .artist = "X", .album = "Album", .trackCount = count}; }
Match against(TrackList my, const TrackList& theirs, int count = 0) { return matchAlbum(mine(std::move(my)), claim(count), &theirs); }

TEST(proved) {
    const Match m = against(tracks(10), tracks(10), 14);           // the count was wrong
    CHECK(m.level == MatchLevel::Proved);
    CHECK_EQ(m.reason, "Same artist, title and 10 tracks");
    CHECK(against(tracks(9, 2), both(tracks(12), tracks(9, 2))).level == MatchLevel::Proved);   // one disc of a set
    CHECK(against(tracks(3), tracks(3)).level == MatchLevel::Proved);
    CHECK(against(tracks(2), tracks(2)).level == MatchLevel::Likely);
}

TEST(notProved) {
    const auto level = [](const std::function<void(TrackList&)>& change) {
        TrackList theirs = tracks(10);
        change(theirs);
        return letter(against(tracks(10), theirs).level);
    };
    CHECK_EQ(level([](TrackList& t) { t[4].seconds += 3; }), 'P');
    // One of ten may have another length, if the others are equal
    CHECK_EQ(level([](TrackList& t) { t[4].seconds += 90; }), 'P');
    CHECK_EQ(level([](TrackList& t) { t[4].seconds += 90; t[5].seconds -= 1.1; }), 'P');
    CHECK_EQ(level([](TrackList& t) { t[4].seconds += 3.1; t[5].seconds += 1.3; }), 'L');
    CHECK_EQ(level([](TrackList& t) { t[4].seconds += 3.1; t[5].seconds += 3.1; }), 'L');
    CHECK_EQ(level([](TrackList& t) { t[4].seconds = 0; }), 'L');
    CHECK_EQ(level([](TrackList& t) { t[4].number = 11; }), 'L');
    CHECK_EQ(level([](TrackList& t) { t[4].number = 4; }), 'L');
    CHECK_EQ(level([](TrackList& t) { t.pop_back(); }), 'L');
    CHECK_EQ(level([](TrackList& t) { t.push_back({1, 11, "Bonus", 5}); }), 'L');
    CHECK_EQ(level([](TrackList& t) { t.resize(7); }), 'O');
    // Two of ten titles may differ, but no recording
    CHECK_EQ(level([](TrackList& t) { t[0].title = t[1].title = "Otherwise"; }), 'P');
    CHECK_EQ(level([](TrackList& t) { t[0].title = t[1].title = t[2].title = "Otherwise"; }), 'L');
    CHECK_EQ(level([](TrackList& t) { t[0].title += " (2011 Remastered)"; }), 'P');
    for (const char* other : {" (Live)", " - Live at Wembley", " (Someone Remix)", " (Instrumental)", " (Demo)", " [Karaoke]", " (Acoustic)"}) CHECK_EQ(level([&](TrackList& t) { t[0].title += other; }), 'L');
    TrackList seven = tracks(7);
    seven[6].seconds += 3.1;
    CHECK(against(tracks(7), seven).level == MatchLevel::Likely);
    // A mix is a remix, but not the song itself
    TrackList mixes = tracks(10), remixes = tracks(10);
    for (std::size_t i = 0; i < 10; ++i) {
        mixes[i].title += " (Mad Professor mix)";
        remixes[i].title += " (Mad Professor remix)";
    }
    CHECK(against(mixes, remixes).level == MatchLevel::Proved);
    CHECK(against(tracks(10), remixes).level == MatchLevel::Likely);
    TrackList four = tracks(4);
    four[0].title = "Otherwise";
    CHECK(against(tracks(4), four).level == MatchLevel::Likely);
    CHECK_EQ(against(tracks(10), four).reason, "Same artist and title, but 4 tracks instead of 10");
    four = tracks(4);
    four[0].number = 0;
    CHECK(against(four, tracks(4)).level == MatchLevel::Likely);
    // The track list doesn't prove another name.
    const TrackList same = tracks(10);
    CHECK(matchAlbum(mine(tracks(10)), {.id = "1", .artist = "X", .album = "Album (Deluxe)"}, &same).level == MatchLevel::Possible);
    CHECK(matchAlbum(mine(tracks(10)), {.id = "1", .artist = "Y", .album = "Album"}, &same).level == MatchLevel::Wrong);
}

TEST(theClaimedCount) {
    const auto level = [](int count) { return letter(matchAlbum(mine(tracks(10)), claim(count)).level); };
    CHECK_EQ(level(0), 'L');
    CHECK_EQ(level(12), 'L');
    CHECK_EQ(level(13), 'O');
    CHECK_EQ(level(7), 'O');
    const auto worth = [](TrackList my, int count) { return mayBeProved(mine(std::move(my)), claim(count)); };
    CHECK(worth(tracks(10), 0) && worth(tracks(10), 12) && worth(tracks(10), 8));
    CHECK(worth(tracks(10), 25));                                  // maybe the other disc is missing
    CHECK(!worth(tracks(10), 7));
    TrackList gap = tracks(10);
    gap.erase(gap.begin() + 3);
    CHECK(!worth(gap, 25) && worth(gap, 10));
    gap[0].seconds = 0;
    CHECK(!worth(gap, 10));
    CHECK(!worth(tracks(2), 2));
    AlbumClaim c = claim(10);
    c.id.clear();
    CHECK(!mayBeProved(mine(tracks(10)), c));
    c = claim(10);
    c.album = "Album (Deluxe)";
    CHECK(!mayBeProved(mine(tracks(10)), c));
}

TEST(idsInTheTags) {
    AlbumFacts my = mine(tracks(2));
    my.releaseId = "ABC";
    my.releaseGroupId = "g";
    AlbumClaim release{.id = "abc", .byReleaseId = true}, group{.id = "1", .artist = "Z", .album = "Z", .byGroupId = true};
    CHECK(matchAlbum(my, release).level == MatchLevel::Exact);
    CHECK_EQ(matchAlbum(my, release).reason, "The tags name this release");
    CHECK(matchAlbum(my, group).level == MatchLevel::Likely);
    release.id = "other";
    CHECK(matchAlbum(my, release).level == MatchLevel::Likely);
    release.id = "abc";
    my.tracks.clear();                                             // the folder isn't known
    CHECK(matchAlbum(my, release).level == MatchLevel::Likely);
    my = mine(tracks(4));                                          // not all files of the folder have them
    CHECK(matchAlbum(my, release).level == MatchLevel::Likely);
    CHECK(matchAlbum(my, group).level == MatchLevel::Wrong);
    my.releaseGroupId = "g";
    const TrackList same = tracks(4);
    CHECK(mayBeProved(my, group) && matchAlbum(my, group, &same).level == MatchLevel::Proved);
}

TEST(factsOfOneTrack) {
    TrackInfo t;
    t.artist = "Guest";
    t.album = "Album";
    CHECK_EQ(factsOf(t).artist, "Guest");
    t.albumArtist = "Various Artists";
    t.releaseId = "r";
    const AlbumFacts facts = factsOf(t);
    CHECK(facts.various && facts.tracks.empty() && facts.releaseId == "r");
}

// Real albums

// What the three services answered in December 2026 when asked for well-known albums, cut to the fields that are read. lists: the
// tracks of the releases that carry the album's name, [disc, number, milliseconds, title]; those of more than 45 are left out.
struct Album { std::string artist, album; std::vector<AlbumClaim> claims; std::map<std::string, TrackList> lists; };
std::vector<Album> recorded() {
    std::ifstream file(JL_FIXTURES "/albums.json", std::ios::binary);
    const std::string s{std::istreambuf_iterator<char>(file), {}};
    const Json json = parseJson(s).value();
    std::vector<Album> out;
    for (const Json& one : *json.asArray()) {
        Album a{one.stringOr("artist"), one.stringOr("album"), {}, {}};
        for (const Release& r : musicBrainzReleases(writeJson(*one.find("musicbrainz")))) a.claims.push_back({.id = r.id, .artist = r.artist, .album = r.album, .year = r.year, .trackCount = r.trackCount});
        for (const RemoteArtwork& r : deezerArtwork(writeJson(*one.find("deezer")))) a.claims.push_back(r.claim);
        for (const RemoteArtwork& r : iTunesArtwork(writeJson(*one.find("itunes")))) a.claims.push_back(r.claim);
        for (const auto& [id, rows] : *one.find("lists")->asObject()) {
            for (const Json& row : *rows.asArray()) {
                const auto& t = *row.asArray();
                a.lists[id].push_back({static_cast<int>(*t[0].asInt()), static_cast<int>(*t[1].asInt()), *t[3].asString(), *t[2].asDouble() / 1000});
            }
        }
        out.push_back(std::move(a));
    }
    return out;
}

// Each release with a track list is the user's album once, and is held against everything that was found for any album.
// More than in a real search, where each source hands over two releases at most: this tells what can be proved, not how often it is.
TEST(realAlbums) {
    const auto albums = recorded();
    CHECK_EQ(albums.size(), 22u);
    std::size_t compared = 0;
    std::string never;
    std::set<std::string> otherNames, sameNames;
    for (const Album& mine : albums) {
        bool found = false;
        for (const AlbumClaim& my : mine.claims) {
            const auto myTracks = mine.lists.find(my.id);
            if (myTracks == mine.lists.end()) continue;
            const AlbumFacts facts{.artist = my.artist, .album = my.album, .tracks = myTracks->second};
            for (const Album& theirs : albums) {
                for (const AlbumClaim& c : theirs.claims) {
                    if (c.id == my.id) continue;
                    const auto tracks = theirs.lists.find(c.id);
                    ++compared;
                    if (matchAlbum(facts, c, tracks == theirs.lists.end() ? nullptr : &tracks->second).level > MatchLevel::Proved) continue;
                    CHECK_EQ(theirs.album, mine.album);
                    if (my.artist == mine.artist) found = true;     // not a tribute that is offered twice
                    if (text::lower(c.album) != text::lower(my.album)) otherNames.insert(std::min(my.album, c.album) + " = " + std::max(my.album, c.album));
                    if (mine.album == "Weezer" || (mine.album == "The Wall" && std::min(c.trackCount, my.trackCount) < 26)) sameNames.insert(std::min(my.id, c.id) + " = " + std::max(my.id, c.id));
                }
            }
        }
        if (!found) never += mine.album + ", ";
    }
    CHECK(compared > 20000);
    // Nothing equals these within 3 s a track: they are other masterings. The other 17 albums are proved by at least one release.
    CHECK_EQ(never, "The Dark Side of the Moon, Группа крови, First Love, Greatest Hits II, Nevermind, ");
    // Looked at one by one: the same recordings under another name
    CHECK_EQ(text::join(std::vector<std::string>(otherNames.begin(), otherNames.end()), "\n"),
             "Abbey Road (Remastered 2009) = Abbey Road (Remastered)\n"
             "Abbey Road = Abbey Road (Remastered 2009)\n"
             "Abbey Road = Abbey Road (Remastered)\n"
             "Led Zeppelin IV (Remaster) = Led Zeppelin IV (Remastered)\n"
             "Led Zeppelin IV = Led Zeppelin IV (Remaster)\n"
             "Led Zeppelin IV = Led Zeppelin IV (Remastered)\n"
             "Rumours (Live) = Rumours Live\n"
             "Weezer = Weezer (2024 Remaster)");
    // Of ten albums called "Weezer" the one of 2026 is found twice, the first one of 2004 is that of 2024, and "The Wall" of 2023 with its two tracks is none of the others.
    CHECK_EQ(text::join(std::vector<std::string>(sameNames.begin(), sameNames.end()), "\n"), "049f9c4c-a4a6-48c0-8ab4-34660cdfe525 = 6772364953\n"
             "1890580956 = 2279443f-991e-3f3e-9705-861d0aba339d");
}

}  // namespace
