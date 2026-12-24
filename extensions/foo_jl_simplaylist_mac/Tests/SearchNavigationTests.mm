//
//  SearchNavigationTests.mm
//  foo_simplaylist_mac
//
//  src/Core/SearchNavigation.h (unified-search design S43, K6): a navigation's next step from each fact alone and in
//  order (dropped, one more resolve and only one, nothing found, the page asked for and not come, the same target held,
//  the Show); where the track it came from is among the tracks, by handle and through the other Unicode form of its path;
//  and which Shows are of the same target. A whole navigation is walked through too, as Integration/SourceHost.mm runs it.
//  Standalone; run by Scripts/build.sh.
//

#include "../src/Core/SearchNavigation.h"
#include "TestHarness.h"

#include <vector>

namespace {

using SearchNavigation::Facts;
using SearchNavigation::nextStep;
using SearchNavigation::Step;

// An answer with nothing in its way: 12 tracks, the source's among them, a Browser panel on screen.
Facts found() {
    Facts now;
    now.tracks = 12;
    now.hasSource = true;
    now.browserVisible = true;
    return now;
}

void testNextStep() {
    g_context = "nextStep";
    CHECK(nextStep(found()) == Step::Show, "found, a Browser panel on screen");
    Facts held = found();
    held.held = true;
    CHECK(nextStep(held) == Step::Focus, "the same target held: no write");
    Facts lacks = found();
    lacks.hasSource = false;
    CHECK(nextStep(lacks) == Step::Show, "the source track missing from a fresh corpus's answer: taken as it is");
    Facts none = found();
    none.tracks = 0;
    none.hasSource = false;
    CHECK(nextStep(none) == Step::Nothing, "no tracks");

    g_context = "one more resolve";
    Facts staleButWhole = found();
    staleButWhole.corpusStale = true;
    CHECK(nextStep(staleButWhole) == Step::Show, "an old corpus that has the source track serves");
    for (Facts now : {lacks, none}) {
        now.corpusStale = true;
        CHECK(nextStep(now) == Step::ResolveAgain, "an old corpus without it: once more");
        now.browserVisible = false;
        CHECK(nextStep(now) == Step::ResolveAgain, "before any page is asked for");
        now.resolvedAgain = true;
        CHECK(nextStep(now) != Step::ResolveAgain, "and only once");
    }

    g_context = "the page";
    Facts hidden = found();
    hidden.browserVisible = false;
    CHECK(nextStep(hidden) == Step::AskForPage, "no Browser panel on screen: the shell is asked");
    hidden.held = true;
    CHECK(nextStep(hidden) == Step::AskForPage, "for the same target too");
    hidden.pageAsked = true;
    CHECK(nextStep(hidden) == Step::NoPanel, "asked, and none came");
    hidden.browserVisible = true;
    CHECK(nextStep(hidden) == Step::Focus, "it came: on with it");
    hidden.held = false;
    CHECK(nextStep(hidden) == Step::Show, "or the write");
    none.browserVisible = false;
    CHECK(nextStep(none) == Step::Nothing, "nothing found never asks for a page");

    g_context = "another provider";
    for (Facts now : {lacks, none}) {
        now.provider = true;
        now.corpusStale = true;
        CHECK(nextStep(now) == (now.tracks == 0 ? Step::Nothing : Step::Show), "never Local's second resolve");
    }
    Facts repeated = held;
    repeated.provider = true;
    CHECK(nextStep(repeated) == Step::Show, "a repeat is written again");
    repeated.browserVisible = false;
    CHECK(nextStep(repeated) == Step::AskForPage, "the page first, as Local's");

    g_context = "dropped";
    for (Facts now : {found(), held, lacks, none, hidden, staleButWhole, repeated}) {
        now.wanted = false;
        CHECK(nextStep(now) == Step::Drop, "whatever was found");
    }
}

void testGoesOnToLocal() {
    g_context = "goesOnToLocal";
    using SearchNavigation::goesOnToLocal;
    using SearchSession::Status;
    for (const Status out : {Status::Offline, Status::Timeout}) {
        CHECK(goesOnToLocal(out, "key"), "a link whose source is out of reach");
        CHECK(!goesOnToLocal(out, ""), "never a radio, nor an item that names the source");
    }
    for (const Status answer : {Status::Ok, Status::Cancelled, Status::Failed, Status::QueryError, Status::SignedOut,
                                Status::RateLimited}) {
        CHECK(!goesOnToLocal(answer, "key"), "any other end is the source's");
    }
}

struct TestTrack {
    const char *path;
    uint32_t subsong;
};

// placeOf over tracks, the handle being the track at place `same` (none: SIZE_MAX).
std::optional<size_t> place(const std::vector<TestTrack> &tracks, size_t same, const char *path, uint32_t subsong,
                            size_t *pathsRead = nullptr) {
    return SearchNavigation::placeOf(
        tracks.size(), [&](size_t i) { return i == same; },
        [&](size_t i) {
            if (pathsRead) (*pathsRead)++;
            return tracks[i].path;
        },
        [&](size_t i) { return tracks[i].subsong; }, path, subsong);
}

void testPlaceOf() {
    g_context = "placeOf";
    const char *composed = "file:///music/T\xC3\xBCr.flac";
    const char *decomposed = "file:///music/Tu\xCC\x88r.flac";
    const std::vector<TestTrack> tracks = {
        {"file:///music/a.flac", 0}, {composed, 1}, {composed, 0}, {"file:///music/b.flac", 0}};
    CHECK(!place({}, SIZE_MAX, "file:///music/a.flac", 0), "no tracks");
    CHECK_EQ(place(tracks, 3, "file:///music/b.flac", 0).value_or(99), 3, "by its handle");
    CHECK_EQ(place(tracks, 2, composed, 0).value_or(99), 2, "a path past ASCII too");
    CHECK_EQ(place(tracks, SIZE_MAX, decomposed, 0).value_or(99), 2, "the other Unicode form, the same subsong");
    CHECK_EQ(place(tracks, SIZE_MAX, decomposed, 1).value_or(99), 1, "another subsong");
    CHECK(!place(tracks, SIZE_MAX, decomposed, 2), "a subsong that isn't there");
    CHECK(!place(tracks, SIZE_MAX, "file:///music/To\xCC\x88r.flac", 0), "another file");
    size_t read = 0;
    CHECK(!place(tracks, SIZE_MAX, "file:///music/c.flac", 0, &read), "an ASCII path that isn't there");
    CHECK_EQ(read, 0, "has no other form: no path is read");
}

void testHoldsTarget() {
    g_context = "holdsTarget";
    using SearchNavigation::holdsTarget;
    const uint32_t album = 1, artist = 2;
    ShowKey key;
    key.what = ShowKey::What::Container;
    key.kind = album;
    key.id = "Various|First Album";
    simplaylist::TrackSet set;
    for (uint64_t track : {11, 22, 33}) set.add(track);
    const std::optional<simplaylist::ShowHold> hold = simplaylist::showHoldOf(5, 3, 3, set.hash, 1);
    CHECK(holdsTarget(key, hold, ShowKey::What::Container, album, key.id, set), "the same album, the same tracks");
    CHECK(!holdsTarget(std::nullopt, hold, ShowKey::What::Container, album, key.id, set), "no Show before");
    CHECK(!holdsTarget(key, std::nullopt, ShowKey::What::Container, album, key.id, set), "nothing left in the Browser");
    CHECK(!holdsTarget(key, hold, ShowKey::What::Container, artist, key.id, set), "another kind");
    CHECK(!holdsTarget(key, hold, ShowKey::What::Container, album, "Various|Second Album", set), "another album");
    CHECK(!holdsTarget(key, hold, ShowKey::What::Container, album, key.id, std::nullopt), "a set not hashed");
    simplaylist::TrackSet more = set;
    more.add(44);
    CHECK(!holdsTarget(key, hold, ShowKey::What::Container, album, key.id, more), "a track more");
    simplaylist::TrackSet other;
    for (uint64_t track : {11, 22, 34}) other.add(track);
    CHECK(!holdsTarget(key, hold, ShowKey::What::Container, album, key.id, other), "as many, another among them");
    const std::optional<simplaylist::ShowHold> unhashed = simplaylist::showHoldOf(5, 3, 3, std::nullopt, 1);
    CHECK(!holdsTarget(key, unhashed, ShowKey::What::Container, album, key.id, set), "a hold with no hash");
    for (ShowKey::What what : {ShowKey::What::Results, ShowKey::What::Rows}) {
        ShowKey notContainer = key;
        notContainer.what = what;
        CHECK(!holdsTarget(notContainer, hold, ShowKey::What::Container, album, key.id, set), "a Show of something else");
    }
    // S48: a year, genre or BPM, whose kinds are numbers of their own.
    ShowKey tag = key;
    tag.what = ShowKey::What::Tag;
    CHECK(holdsTarget(tag, hold, ShowKey::What::Tag, tag.kind, tag.id, set), "the same tag");
    CHECK(!holdsTarget(tag, hold, ShowKey::What::Container, tag.kind, tag.id, set), "a container of the same kind and id");
    CHECK(!holdsTarget(key, hold, ShowKey::What::Tag, key.kind, key.id, set), "nor the other way");
}

// What SourceHost.mm does with the steps: the facts change as it says, until a step ends the navigation.
void testWholeNavigation() {
    g_context = "a track just added, from the Playlist page";
    Facts now;
    now.tracks = 4;
    now.corpusStale = true;
    CHECK(nextStep(now) == Step::ResolveAgain, "the old corpus's answer lacks the track");
    now.resolvedAgain = true;
    now.tracks = 5;
    now.hasSource = true;
    CHECK(nextStep(now) == Step::AskForPage, "the rebuilt one's has it, and no Browser panel is on screen");
    now.pageAsked = true;
    Facts cancelled = now;
    cancelled.wanted = false;
    CHECK(nextStep(cancelled) == Step::Drop, "a key between the page and the write drops it");
    Facts drawer = now;
    CHECK(nextStep(drawer) == Step::NoPanel, "a page the shell didn't bring up");
    now.browserVisible = true;
    CHECK(nextStep(now) == Step::Show, "the page is up");

    g_context = "a track in no playlist and no library";
    Facts gone;
    gone.corpusStale = true;
    CHECK(nextStep(gone) == Step::ResolveAgain, "once more");
    gone.resolvedAgain = true;
    CHECK(nextStep(gone) == Step::Nothing, "then nothing, the page as it was");
}

}  // namespace

int main() {
    testNextStep();
    testGoesOnToLocal();
    testPlaceOf();
    testHoldsTarget();
    testWholeNavigation();
    TEST_MAIN_END();
}
