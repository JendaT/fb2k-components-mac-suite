//
//  BrowserLinksTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/BrowserLinks.h (unified-search design S43, K6): which columns, patterns, cells and group headers link; the key
//  and name a link leads to, and the menu item's title with its cut at 50 code points; when a click starts the wait, when
//  it is due, and each thing that cancels it or doesn't; and which jl_search element runs a navigation.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/BrowserLinks.h"
#include "TestHarness.h"

using namespace jl::simplaylist;

namespace {

using BrowserLinks::ElementPlace;
using BrowserLinks::Link;
using BrowserLinks::LinkKind;
using LocalGroups::Fields;

constexpr uint64_t kCapsLock = 1ull << 16, kNumericPad = 1ull << 21, kFn = 1ull << 23;
constexpr uint64_t kLeftMouseUp = 2, kMouseMoved = 5, kLeftMouseDragged = 6, kKeyUp = 11, kScrollWheel = 22;

Fields track(const char *albumArtist, const char *album, const char *artist) {
    Fields out;
    out.albumArtist = albumArtist;
    out.album = album;
    out.artist = artist;
    return out;
}

std::string repeated(const char *text, size_t count) {
    std::string out;
    for (size_t i = 0; i < count; i++) out += text;
    return out;
}

void testPatternLink() {
    g_context = "patternLink";
    using BrowserLinks::patternLink;
    CHECK(patternLink("%artist%") == LinkKind::Artist, "the artist");
    CHECK(patternLink("[%artist%]") == LinkKind::Artist, "in brackets");
    CHECK(patternLink("%album%") == LinkKind::Album, "the album");
    CHECK(patternLink("[%album%]") == LinkKind::Album, "in brackets");
    CHECK(patternLink("  %artist% \n") == LinkKind::Artist, "white space around it");
    CHECK(patternLink("\t[%album%]\r\n") == LinkKind::Album, "tabs and line ends too");
    for (const char *other : {"", "   ", "%album artist%", "[%album artist%]", "%artist%/%album%", "%ARTIST%", "%title%",
                              "[ %artist% ]", "[[%artist%]]", "%artist% ", "artist"}) {
        const bool trimmedArtist = std::string(other) == "%artist% ";
        CHECK((patternLink(other) == LinkKind::None) == !trimmedArtist, other);
    }
}

void testTagLinks() {  // S48
    using namespace BrowserLinks;
    g_context = "patternLink, a tag";
    for (const char *date : {"%date%", "[%date%]", "%DATE%", " %date% ", "$year(%date%)", "[$year(%date%)]", "$Year(%Date%)"}) {
        CHECK(patternLink(date) == LinkKind::Year, date);
    }
    for (const char *genre : {"%genre%", "[%genre%]", "%Genre%"}) CHECK(patternLink(genre) == LinkKind::Genre, genre);
    for (const char *bpm : {"%bpm%", "%BPM%", "[%BPM%]"}) CHECK(patternLink(bpm) == LinkKind::Bpm, bpm);
    for (const char *other : {"[[%genre%]]", "%genre% ?", "$upper(%genre%)", "$year(%genre%)", "%bpm", "[]", "[", "%key%", "%date% %bpm%"}) {
        CHECK(patternLink(other) == LinkKind::None, other);
    }

    g_context = "columnLink, a tag";
    CHECK(columnLink("builtin.date", "%date%") == LinkKind::Year, "Date");
    CHECK(columnLink("builtin.genre", "%genre%") == LinkKind::Genre, "Genre");
    CHECK(columnLink("builtin.bpm", "%BPM%") == LinkKind::Bpm, "BPM");
    CHECK(columnLink("custom.1", "%genre%") == LinkKind::Genre, "a custom column by its pattern");
    CHECK(columnLink("sdk.1", "%genre%") == LinkKind::None && columnLink("builtin.key", "%bpm%") == LinkKind::None, "no other");

    g_context = "tagKind";
    CHECK(tagKind(LinkKind::Year) == TagValues::Kind::Year && tagKind(LinkKind::Genre) == TagValues::Kind::Genre &&
              tagKind(LinkKind::Bpm) == TagValues::Kind::Bpm,
          "each its own");
    CHECK(!tagKind(LinkKind::Album) && !tagKind(LinkKind::Artist) && !tagKind(LinkKind::None), "none for the others");

    g_context = "a tag's target";
    const auto is = [](const LinkTarget &target, const char *key, const char *label) {
        return target.key == key && target.label == label;
    };
    CHECK(is(yearTarget("2001-02-03"), "2001", "2001"), "a date: its year");
    CHECK(is(yearTarget("?"), "", ""), "no year: none");
    CHECK(is(bpmTarget("127.98"), "128", "128 BPM"), "a BPM: the whole number");
    CHECK(is(bpmTarget("0"), "", ""), "0: none");
    CHECK(is(genreTarget("  Deep  House ", "deep house"), "deep house", "Deep House"), "a genre: as the track spells it");
    CHECK(is(genreTarget("House", ""), "", ""), "no key: none");
    CHECK(linkTarget(LinkKind::Year, track("a", "b", "c")).key.empty(), "not from an album's fields");

    g_context = "a tag's title";
    CHECK(goToTitle(LinkKind::Year, "2001") == "Year 2001", "a year");
    CHECK(goToTitle(LinkKind::Genre, "House") == "Genre \"House\"", "a genre");
    CHECK(goToTitle(LinkKind::Bpm, "128 BPM") == "128 BPM", "a BPM");
    CHECK(goToTitle(LinkKind::Genre, repeated("a", 51)) == "Genre \"" + repeated("a", 50) + "\xE2\x80\xA6\"", "cut as the others");
    CHECK(goToTitle(LinkKind::Genre, "").empty(), "nothing: no item");

    g_context = "sameLink";
    const Link house{LinkKind::Genre, 3, 1, "House"}, techno{LinkKind::Genre, 3, 1, "Techno"}, none;
    CHECK(house != techno && house == house, "two genres of a cell are two links");
    CHECK(sameLink(house, house), "on one of them");
    CHECK(!sameLink(house, techno), "from one to the other");
    CHECK(!sameLink(house, none) && !sameLink(none, house), "to or from a text beside it");
    CHECK(sameLink(none, Link{LinkKind::None, 5, 2, {}}), "on no link at all");
}

void testColumnLink() {
    g_context = "columnLink";
    using BrowserLinks::columnLink;
    CHECK(columnLink("builtin.artist", "[%artist%]") == LinkKind::Artist, "the built-in Artist");
    CHECK(columnLink("builtin.album", "%album%") == LinkKind::Album, "the built-in Album");
    CHECK(columnLink("builtin.artist", "") == LinkKind::Artist, "by its id alone");
    CHECK(columnLink("builtin.artist_album", "[%artist%]") == LinkKind::None, "not Artist/album");
    CHECK(columnLink("builtin.title", "%artist%") == LinkKind::None, "no other built-in, whatever its pattern");
    CHECK(columnLink("custom.1234", "%artist%") == LinkKind::Artist, "a custom column by its pattern");
    CHECK(columnLink("custom.1234", " [%album%] ") == LinkKind::Album, "trimmed");
    CHECK(columnLink("custom.1234", "%album artist%") == LinkKind::None, "not Album Artist");
    CHECK(columnLink("custom.1234", "%artist% - %album%") == LinkKind::None, "nor both");
    CHECK(columnLink("sdk.1234", "%artist%") == LinkKind::None, "not an SDK column");
    CHECK(columnLink("", "%artist%") == LinkKind::None, "nor one with no id");
    CHECK(columnLink("custom", "%artist%") == LinkKind::None, "nor a short one");
}

void testCellLinks() {
    g_context = "cellLinks";
    using BrowserLinks::cellLinks;
    CHECK(cellLinks("Artist One", "Artist One"), "a name");
    CHECK(cellLinks("?", "??"), "two marks are a name");
    CHECK(!cellLinks("", "?"), "a missing field");
    CHECK(!cellLinks("", "Artist One"), "no key");
    CHECK(!cellLinks("Artist One", ""), "no text");
    CHECK(!cellLinks("|?", "?"), "a drawn question mark");
}

void testGroupLink() {
    g_context = "groupLink";
    using BrowserLinks::groupLink;
    CHECK(groupLink({}) == LinkKind::None, "no tracks");
    const Fields one = track("Various", "First Album", "Artist One");
    const Fields two = track("Various", "First Album", "Artist Two");
    const Fields otherAlbum = track("Various", "Second Album", "Artist One");
    CHECK(groupLink({one}) == LinkKind::Album, "one track");
    CHECK(groupLink({one, two}) == LinkKind::Album, "an album of two artists");
    CHECK(groupLink({one, otherAlbum}) == LinkKind::Artist, "two albums of one artist");
    CHECK(groupLink({one, two, otherAlbum}) == LinkKind::None, "nothing shared");
    CHECK(groupLink({one, track("Other", "First Album", "Artist One")}) == LinkKind::Artist,
          "an album's name alone isn't its key");
    const Fields noAlbum = track("", "", "Artist One");
    const Fields nothing = track("", "", "");
    CHECK(groupLink({noAlbum, noAlbum}) == LinkKind::Artist, "no album: the artist");
    CHECK(groupLink({one, noAlbum}) == LinkKind::Artist, "one with none: the artist");
    CHECK(groupLink({nothing, nothing}) == LinkKind::None, "empty keys share nothing");
    CHECK(groupLink({track("", "First Album", ""), track("", "First Album", "")}) == LinkKind::Album,
          "an album with no artist");
    CHECK(groupLink(std::vector<Fields>(200, one)) == LinkKind::Album, "200 tracks");
    CHECK(groupLink(std::vector<Fields>(201, one)) == LinkKind::None, "201");
}

void testLinkTarget() {
    g_context = "linkTarget";
    using BrowserLinks::linkTarget;
    const Fields one = track("Various", "First Album", "Artist One");
    const BrowserLinks::LinkTarget album = linkTarget(LinkKind::Album, one);
    CHECK(album.key == LocalGroups::albumKey(one) && album.key == "Various|First Album", "the album's key");
    CHECK(album.label == "First Album", "its name");
    const BrowserLinks::LinkTarget artist = linkTarget(LinkKind::Artist, one);
    CHECK(artist.key == "Artist One" && artist.label == "Artist One", "the artist's");
    CHECK(linkTarget(LinkKind::Album, track("Various", "", "Artist One")).key.empty(), "no album: no key");
    CHECK(linkTarget(LinkKind::Album, track("Various", "", "Artist One")).label.empty(), "and no name");
    CHECK(linkTarget(LinkKind::Artist, track("Various", "First Album", "")).key.empty(), "no artist: no key");
    CHECK(linkTarget(LinkKind::None, one).key.empty(), "no kind: nothing");
}

void testTitles() {
    g_context = "goToTitle";
    using BrowserLinks::goToTitle;
    const std::string mark = "\xE2\x80\xA6";
    CHECK(goToTitle(LinkKind::Album, "First Album") == "Go to Album \"First Album\"", "an album");
    CHECK(goToTitle(LinkKind::Artist, "Artist One") == "Go to Artist \"Artist One\"", "an artist");
    using BrowserLinks::linkRelation;
    using BrowserLinks::sourceGoToTitle;
    CHECK(sourceGoToTitle(LinkKind::Album, "First Album", "TIDAL") == "Go to Album \"First Album\" on TIDAL", "a source's album");
    CHECK(sourceGoToTitle(LinkKind::Artist, "Artist One", "TIDAL") == "Go to Artist \"Artist One\" on TIDAL", "its artist");
    CHECK(sourceGoToTitle(LinkKind::Album, "", "TIDAL").empty() && sourceGoToTitle(LinkKind::Album, "X", "").empty(),
          "no album, or a source with no name: no item");
    CHECK(linkRelation(LinkKind::Album) == SourceRelations::Relation::Album, "an album link asks for the album");
    CHECK(linkRelation(LinkKind::Artist) == SourceRelations::Relation::Artist, "an artist link for the artist");
    CHECK(!linkRelation(LinkKind::Year) && !linkRelation(LinkKind::Genre) && !linkRelation(LinkKind::Bpm) &&
              !linkRelation(LinkKind::None), "a tag's link is Local's");
    CHECK(goToTitle(LinkKind::Album, "The \"Best\"") == "Go to Album \"The \"Best\"\"", "its own quotes kept");
    CHECK(goToTitle(LinkKind::Album, "").empty(), "no name: no item");
    CHECK(goToTitle(LinkKind::None, "First Album").empty(), "no kind: no item");
    const auto album = [](const std::string &name) { return "Go to Album \"" + name + "\""; };
    const std::string fifty(50, 'a');
    CHECK(goToTitle(LinkKind::Album, fifty) == album(fifty), "50 characters are kept");
    CHECK(goToTitle(LinkKind::Album, fifty + "b") == album(fifty + mark), "the 51st is cut");
    // A character is a code point: 2, 3 and 4 bytes of UTF-8, each at the cut's two sides.
    for (const char *character : {"\xC5\x99", "\xE3\x81\x82", "\xF0\x9F\x8E\xB5"}) {
        const std::string last = std::string(49, 'a') + character;
        CHECK(goToTitle(LinkKind::Album, last) == album(last), "it is the 50th: kept whole");
        CHECK(goToTitle(LinkKind::Album, last + "b") == album(last + mark), "and kept whole before the cut");
        CHECK(goToTitle(LinkKind::Album, fifty + character) == album(fifty + mark), "it is the 51st: cut whole");
        const std::string all = repeated(character, 50);
        CHECK(goToTitle(LinkKind::Album, all) == album(all), "50 of them");
        CHECK(goToTitle(LinkKind::Album, all + character) == album(all + mark), "51 of them");
    }
    const std::string invalid = "\xFF\xFE\x80\x80";
    CHECK(goToTitle(LinkKind::Album, invalid) == album(invalid), "bytes that aren't UTF-8 go through");
    CHECK(goToTitle(LinkKind::Album, std::string(200, '\x80')) == album(std::string(200, '\x80')),
          "continuation bytes alone count no character");
    CHECK(goToTitle(LinkKind::Album, std::string(60, '\xFF')) == album(std::string(50, '\xFF') + mark),
          "and lone bytes are cut as characters");
}

void testStartsPending() {
    g_context = "startsPending";
    using BrowserLinks::startsPending;
    const Link link{LinkKind::Album, 7, 2};
    CHECK(startsPending(link, link, false, 0, 1), "a plain single click");
    CHECK(startsPending(link, link, false, kCapsLock | kFn | kNumericPad, 1), "Caps Lock, fn and the keypad's bit are plain");
    CHECK(!startsPending(link, link, true, 0, 1), "a drag");
    for (uint64_t modifier : {BrowserLinks::kShift, BrowserLinks::kControl, BrowserLinks::kOption, BrowserLinks::kCommand}) {
        CHECK(!startsPending(link, link, false, modifier, 1), "a modifier held");
        CHECK(!startsPending(link, link, false, modifier | kCapsLock, 1), "with Caps Lock too");
    }
    CHECK(!startsPending(link, link, false, 0, 2), "a double-click's second");
    CHECK(!startsPending(link, link, false, 0, 0), "no click");
    CHECK(!startsPending(link, Link{}, false, 0, 1), "released off the link");
    CHECK(!startsPending(Link{}, link, false, 0, 1), "pressed off it");
    CHECK(!startsPending(Link{}, Link{}, false, 0, 1), "no link at all");
    CHECK(!startsPending(link, Link{LinkKind::Artist, 7, 1}, false, 0, 1), "over the row's other link");
    CHECK(!startsPending(link, Link{LinkKind::Album, 8, 2}, false, 0, 1), "over another row's");
    CHECK(!startsPending(link, Link{LinkKind::Album, 7, 3}, false, 0, 1), "over another column's");
}

void testPendingClock() {
    g_context = "the wait";
    using BrowserLinks::pendingDeadline;
    using BrowserLinks::pendingDue;
    const double deadline = pendingDeadline(1000.25, 0.5);
    CHECK_DOUBLE_EQ(deadline, 1000.75, "from the mouse-up");
    CHECK(!pendingDue(deadline, 1000.25), "not at the mouse-up");
    CHECK(!pendingDue(deadline, 1000.749), "not just before");
    CHECK(pendingDue(deadline, 1000.75), "at its edge");
    CHECK(pendingDue(deadline, 1002), "and after");
}

void testCancels() {
    g_context = "cancelsPending";
    using BrowserLinks::cancelsPending;
    for (uint64_t press : {BrowserLinks::kLeftMouseDown, BrowserLinks::kRightMouseDown, BrowserLinks::kOtherMouseDown}) {
        CHECK(cancelsPending(press, 0), "any button's press");
        CHECK(BrowserLinks::isPressOrKey(press), "is a press");
    }
    CHECK(cancelsPending(BrowserLinks::kKeyDown, 0), "a key");
    CHECK(BrowserLinks::isPressOrKey(BrowserLinks::kKeyDown), "is a key");
    for (uint64_t modifier : {BrowserLinks::kShift, BrowserLinks::kControl, BrowserLinks::kOption, BrowserLinks::kCommand}) {
        CHECK(BrowserLinks::modifierCancels(modifier), "each modifier");
        CHECK(cancelsPending(BrowserLinks::kFlagsChanged, modifier), "going down");
    }
    CHECK(!BrowserLinks::modifierCancels(0), "none");
    CHECK(!BrowserLinks::modifierCancels(kCapsLock | kFn | kNumericPad), "Caps Lock, fn and the keypad's bit");
    CHECK(!cancelsPending(BrowserLinks::kFlagsChanged, 0), "the last modifier coming up");
    CHECK(!cancelsPending(BrowserLinks::kFlagsChanged, kCapsLock), "Caps Lock going down");
    CHECK(!cancelsPending(BrowserLinks::kFlagsChanged, kFn), "fn going down");
    CHECK(!BrowserLinks::isPressOrKey(BrowserLinks::kFlagsChanged), "a modifier is no press");
    for (uint64_t other : {kLeftMouseUp, kMouseMoved, kLeftMouseDragged, kKeyUp, kScrollWheel}) {
        CHECK(!cancelsPending(other, BrowserLinks::kCommand), "nothing else, whatever is held");
    }
    g_context = "scrollCancels";
    CHECK(!BrowserLinks::scrollCancels(0, 4), "no scroll");
    CHECK(!BrowserLinks::scrollCancels(4, 4), "as far as the threshold");
    CHECK(BrowserLinks::scrollCancels(4.5, 4), "past it");
    g_context = "fireCancels";
    CHECK(!BrowserLinks::fireCancels(false, false), "nothing held or queued");
    CHECK(BrowserLinks::fireCancels(true, false), "a button held");
    CHECK(BrowserLinks::fireCancels(false, true), "a press or key queued");
    CHECK(BrowserLinks::fireCancels(true, true), "both");
}

// Every flag off but reachable, so each case sets only what it is about.
ElementPlace element(bool embedsPanel, bool holdsShow, bool inPanelWindow, bool visible) {
    ElementPlace out;
    out.reachable = true;
    out.embedsPanel = embedsPanel;
    out.holdsShow = holdsShow;
    out.inPanelWindow = inPanelWindow;
    out.visible = visible;
    return out;
}

void testPickElement() {
    g_context = "pickElement";
    using BrowserLinks::pickElement;
    constexpr bool kBrowser = true, kPlain = false;
    const ElementPlace elsewhere = element(false, false, false, true);
    const ElementPlace embeds = element(true, false, true, true);
    const ElementPlace holds = element(false, true, false, true);
    const ElementPlace seen = element(false, false, true, true);
    const ElementPlace hidden = element(false, false, true, false);
    CHECK(!pickElement({}, kBrowser) && !pickElement({}, kPlain), "no element");
    for (bool panel : {kBrowser, kPlain}) {
        CHECK_EQ(pickElement({elsewhere, hidden, seen, holds, embeds}, panel).value_or(99), 4, "the one embedding the panel");
        CHECK_EQ(pickElement({elsewhere, hidden, seen}, panel).value_or(99), 2, "the one seen in the window");
        CHECK_EQ(pickElement({elsewhere, hidden, hidden}, panel).value_or(99), 1, "the first in the window");
        CHECK_EQ(pickElement({elsewhere, elsewhere}, panel).value_or(99), 0, "the first");
        CHECK_EQ(pickElement({elsewhere, holds}, panel).value_or(99), 1, "the holder before any other window's");
        CHECK_EQ(pickElement({elsewhere, seen, seen}, panel).value_or(99), 1, "the first of two seen");
    }
    CHECK_EQ(pickElement({elsewhere, seen, holds}, kBrowser).value_or(99), 2, "the Browser's panel: the holder");
    CHECK_EQ(pickElement({elsewhere, holds, seen}, kPlain).value_or(99), 2, "another panel: its own window's, seen");
    CHECK_EQ(pickElement({elsewhere, holds, hidden}, kPlain).value_or(99), 2, "or hidden there");
    CHECK_EQ(pickElement({hidden, element(false, true, true, true)}, kPlain).value_or(99), 1,
             "a holder seen in the window is the one seen");

    ElementPlace gone = embeds;
    gone.reachable = false;
    ElementPlace goneHolder = holds;
    goneHolder.reachable = false;
    CHECK_EQ(pickElement({gone, goneHolder, elsewhere}, kBrowser).value_or(99), 2, "an unreachable one is never picked");
    CHECK(!pickElement({gone, goneHolder}, kBrowser), "nor with no other");
    CHECK(!pickElement({gone, goneHolder}, kPlain), "from any panel");
}

}  // namespace

int main() {
    testPatternLink();
    testColumnLink();
    testTagLinks();
    testCellLinks();
    testGroupLink();
    testLinkTarget();
    testTitles();
    testStartsPending();
    testPendingClock();
    testCancels();
    testPickElement();
    TEST_MAIN_END();
}
