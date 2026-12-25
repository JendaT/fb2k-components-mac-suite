//
//  KindMarksTests.cpp
//  foo_simplaylist_mac
//
//  Core/KindMarks.h: the linked set from the kinds key (other families ignored, an unknown detail counted, either case);
//  the reader's map (first read, same text, another text with the same set, a changed set); and a saved radio's mark.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/KindMarks.h"
#include "TestHarness.h"

#include <string>

using namespace simplaylist;

namespace {

const PlaylistRef kA = *PlaylistRef::parse("11111111-2222-3333-4444-555555555555");
const PlaylistRef kB = *PlaylistRef::parse("AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE");
const PlaylistRef kC = *PlaylistRef::parse("01234567-89AB-CDEF-0123-456789ABCDEF");

void testLinkedSet() {
    g_context = "markedPlaylists";
    const std::string text = "11111111-2222-3333-4444-555555555555 linked:traktor\n"
                             "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee linked:somethingnew\n"
                             "01234567-89AB-CDEF-0123-456789ABCDEF other:thing\n"
                             "# a comment\n"
                             "not a line\n";
    const auto linked = markedPlaylists(text).linked;
    CHECK_EQ(linked.size(), 2, "two linked marks");
    CHECK(linked.count(kA) == 1, "linked:traktor");
    CHECK(linked.count(kB) == 1, "an unknown detail, lower case GUID");
    CHECK(linked.count(kC) == 0, "another family is ignored");
    CHECK(markedPlaylists(text).radio.empty(), "no radio among them");
    CHECK(markedPlaylists("") == MarkedPlaylists{}, "no marks");
    const auto radios = markedPlaylists("01234567-89AB-CDEF-0123-456789ABCDEF radio:tidal\n");
    CHECK(radios.radio.count(kC) == 1 && radios.linked.empty(), "radio:tidal (S50)");

    g_context = "KindsMap";
    KindsMap map;
    CHECK(!map.read(), "nothing read yet");
    CHECK(map.take("") == KindsMap::Take::First, "the first read");
    CHECK(map.read() && map.kindOf(kA) == PlaylistKind::Main, "read, nothing linked");
    CHECK(map.take("") == KindsMap::Take::Same, "the same text");
    CHECK(map.take(text) == KindsMap::Take::Changed, "marks came");
    CHECK(map.kindOf(kA) == PlaylistKind::Linked && map.kindOf(kB) == PlaylistKind::Linked && map.kindOf(kC) == PlaylistKind::Main, "A and B linked");
    CHECK(map.take(text) == KindsMap::Take::Same, "the same text again");
    CHECK(map.take(text + "# another comment\n") == KindsMap::Take::Unchanged, "another text, the same set");
    CHECK(map.take("11111111-2222-3333-4444-555555555555 linked:traktor\n") == KindsMap::Take::Changed, "B unmarked");
    CHECK(map.kindOf(kB) == PlaylistKind::Main, "B no longer linked");
    CHECK(map.take("") == KindsMap::Take::Changed, "cleared");
    CHECK_EQ(map.linkedCount(), 0, "none linked");
    CHECK(map.take("11111111-2222-3333-4444-555555555555 radio:tidal\n") == KindsMap::Take::Changed, "a radio saved");
    CHECK(map.kindOf(kA) == PlaylistKind::Radio, "Radio");
    CHECK(map.take("11111111-2222-3333-4444-555555555555 linked:tidal\n"
                   "11111111-2222-3333-4444-555555555555 radio:tidal\n") == KindsMap::Take::Changed, "and linked since");
    CHECK(map.kindOf(kA) == PlaylistKind::Linked, "Linked wins over Radio");
}

// The mark a saved radio gets (S50).
void testRadioMark() {
    g_context = "withRadioMark";
    const std::string a = kA.toString() + " radio:tidal\n";
    CHECK(withRadioMark("", kA, "radio:tidal") == a, "the first one");
    const std::string linked = kB.toString() + " linked:tidal\n";
    const std::string both = withRadioMark(linked, kA, "radio:tidal");
    CHECK(markedPlaylists(both).linked.count(kB) == 1 && markedPlaylists(both).radio.count(kA) == 1, "plorg's kept");
    const std::string two = withRadioMark(both, kC, "radio:tidal");
    CHECK(markedPlaylists(two).radio.size() == 2 && markedPlaylists(two).linked.size() == 1, "an earlier radio's too");
    CHECK(withRadioMark(two, kC, "radio:tidal") == two, "marked already: the same text, so nothing to write");
    CHECK(withRadioMark(a, kC, "linked:tidal") == a, "no other family's");
}

}  // namespace

int main() {
    testLinkedSet();
    testRadioMark();
    TEST_MAIN_END();
}
