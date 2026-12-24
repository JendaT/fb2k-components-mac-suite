//
//  SourceWalkTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/SourceWalk.h (unified-search design S49) over a SearchSession: Down through the sources and on to the tracks,
//  the mark from before the walk put back, chosen or not; Up back and at the first source; one source, no text and no
//  session; held and modified keys, and an input method composing; what a walk's end leaves; Tab, and Up in the Browser.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/SourceWalk.h"
#include "TestHarness.h"

using namespace jl::simplaylist;

using SearchSession::Session;
using SearchSession::Source;

namespace {

constexpr size_t kLocal = 0, kTidal = 1, kCloud = 2;
constexpr SourceKey kHeld{true, false, false};
constexpr SourceKey kModified{false, true, false};
constexpr SourceKey kComposing{false, false, true};

Session typedSession() {
    Session s({Source{"Local", 0, false, true, 0}, Source{"TIDAL", 0, false, false, 0},
               Source{"SoundCloud", 0, false, false, 0}});
    s.typed(0, "astral", false);
    return s;
}

void testDown() {
    g_context = "Down";
    Session s = typedSession();
    SourceWalk walk;
    CHECK(walk.key(1, {}, 3, &s) == SourceMove::Stepped && s.marked() == kTidal, "to the second source");
    CHECK(walk.walking(), "a walk");
    CHECK(walk.key(1, {}, 3, &s) == SourceMove::Stepped && s.marked() == kCloud, "to the last");
    CHECK(walk.key(1, {}, 3, &s) == SourceMove::Tracks, "on to the tracks");
    CHECK(s.marked() == kCloud && walk.walking(), "the mark still there, for the element to read");
    walk.putBack(s);
    CHECK(s.marked() == kLocal && !walk.walking(), "then back where it was");
    s.typed(1, "astral p", false);
    CHECK(s.marked() == kLocal, "for the next text too");
    walk.putBack(s);
    CHECK(s.marked() == kLocal, "with no walk nothing is put back");
}

void testPutBackKeepsChoice() {
    g_context = "the mark put back";
    Session s = typedSession();
    SourceWalk walk;
    s.markSource(kTidal, true);
    walk.key(1, {}, 3, &s);
    walk.putBack(s);
    s.typed(1, "astral p", false);
    CHECK(s.marked() == kTidal, "a chosen source is chosen again");
    s.markSource(kTidal, false);
    walk.key(1, {}, 3, &s);
    walk.putBack(s);
    CHECK(s.marked() == kTidal, "one marked by a row's focus is back");
    s.typed(2, "astral pr", false);
    CHECK(s.marked() == kLocal, "and the next text forgets it");

    s.markSource(kCloud, true);
    CHECK(walk.key(1, {}, 3, &s) == SourceMove::Tracks && !walk.walking(), "from the last source: no walk");
    walk.putBack(s);
    CHECK(s.marked() == kCloud, "and it stays marked");
}

void testUp() {
    g_context = "Up";
    Session s = typedSession();
    SourceWalk walk;
    CHECK(walk.key(-1, {}, 3, &s) == SourceMove::AppKit, "at the first source: AppKit's");
    s.markSource(kCloud, true);
    CHECK(walk.key(-1, {}, 3, &s) == SourceMove::Stepped && s.marked() == kTidal, "back with no walk");
    CHECK(!walk.walking(), "which starts none");
    walk.key(1, {}, 3, &s);
    CHECK(walk.key(-1, {}, 3, &s) == SourceMove::Stepped && walk.walking(), "back within one, which goes on");
    walk.key(-1, {}, 3, &s);
    walk.key(1, {}, 3, &s);
    walk.key(1, {}, 3, &s);
    walk.putBack(s);
    CHECK(s.marked() == kTidal, "the mark from before its first Down");
}

void testOneSource() {
    g_context = "one source or none";
    Session s = typedSession();
    SourceWalk walk;
    CHECK(walk.key(1, {}, 1, &s) == SourceMove::Tracks && s.marked() == kLocal, "one: the tracks");
    CHECK(walk.key(1, {}, 0, &s) == SourceMove::Tracks, "no text: the same");
    CHECK(walk.key(1, {}, 0, (Session *)nullptr) == SourceMove::Tracks, "no session: the same");
    CHECK(walk.key(-1, {}, 1, &s) == SourceMove::AppKit, "Up is AppKit's");
    CHECK(walk.key(-1, {}, 0, (Session *)nullptr) == SourceMove::AppKit, "with no session too");
    CHECK(!walk.walking(), "never a walk");
    s.hide(kTidal);
    CHECK(walk.key(1, {}, 2, &s) == SourceMove::Stepped && s.marked() == kCloud, "a hidden source is skipped");
}

void testOtherKeys() {
    g_context = "held, modified, composing";
    Session s = typedSession();
    s.markSource(kTidal, true);
    SourceWalk walk;
    CHECK(walk.key(1, kHeld, 3, &s) == SourceMove::Nothing, "a held Down does nothing");
    CHECK(walk.key(-1, kHeld, 3, &s) == SourceMove::Nothing, "a held Up neither");
    for (SourceKey key : {kModified, kComposing}) {
        CHECK(walk.key(1, key, 3, &s) == SourceMove::AppKit, "Down is AppKit's");
        CHECK(walk.key(-1, key, 3, &s) == SourceMove::AppKit, "Up too");
        CHECK(walk.key(1, key, 1, &s) == SourceMove::AppKit, "with one source as well");
    }
    CHECK(s.marked() == kTidal && !walk.walking(), "the mark never moved");
    s.markSource(kCloud, true);
    CHECK(walk.key(1, kHeld, 3, &s) == SourceMove::Nothing, "held on the last source: not to the tracks");
    CHECK(walk.key(1, kHeld, 1, &s) == SourceMove::Nothing, "nor with one source");
    CHECK(walk.key(-1, kHeld, 1, &s) == SourceMove::AppKit, "a held Up with one source is AppKit's");
}

void testEnd() {
    g_context = "a walk ended";
    Session s = typedSession();
    SourceWalk walk;
    walk.key(1, {}, 3, &s);
    walk.end();
    CHECK(!walk.walking() && s.marked() == kTidal, "the mark stays");
    s.typed(1, "astral p", false);
    CHECK(s.marked() == kTidal, "chosen: through a longer text");
    walk.key(1, {}, 3, &s);
    walk.putBack(s);
    CHECK(s.marked() == kTidal, "the next walk starts from it");
}

void testTracksKeys() {
    g_context = "Tab, and Up in the Browser";
    CHECK(tabGoesToTracks({}), "Tab");
    CHECK(!tabGoesToTracks(kHeld) && !tabGoesToTracks(kModified) && !tabGoesToTracks(kComposing), "not held or modified");
    CHECK(upGoesToField({}, 0), "Up on the first track");
    CHECK(!upGoesToField({}, 1) && !upGoesToField({}, -1), "not on another, nor with none");
    CHECK(!upGoesToField(kHeld, 0) && !upGoesToField(kModified, 0), "not held or modified");
}

}  // namespace

int main() {
    testDown();
    testPutBackKeepsChoice();
    testUp();
    testOneSource();
    testOtherKeys();
    testEnd();
    testTracksKeys();
    TEST_MAIN_END();
}
