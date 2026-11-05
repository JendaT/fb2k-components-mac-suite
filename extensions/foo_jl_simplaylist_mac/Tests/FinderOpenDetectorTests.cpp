//
//  FinderOpenDetectorTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for FinderOpenDetector (clear-then-add recognition behind the
//  Finder-open override). Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/FinderOpenDetector.h"
#include "TestHarness.h"

#include <cstdio>

using simplaylist::FinderOpenDetector;

int main() {
    g_context = "fires once";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        CHECK(d.noteAdded(3, 0, 5), "clear then add at base 0 fires");
        CHECK(!d.noteAdded(3, 0, 5), "a second add does not fire");
    }

    g_context = "each replacement fires";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        CHECK(d.noteAdded(3, 0, 5), "first replacement");
        d.noteCleared(3);
        CHECK(d.noteAdded(3, 0, 2), "second replacement");
    }

    g_context = "no clear";
    {
        FinderOpenDetector d;
        CHECK(!d.noteAdded(3, 0, 5), "add without a clear");
        // Playlist 0 is a real index: the unarmed state must not read as armed.
        CHECK(!d.noteAdded(0, 0, 5), "add on playlist 0 without a clear");
    }

    g_context = "playlist 0";
    {
        FinderOpenDetector d;
        d.noteCleared(0);
        CHECK(d.noteAdded(0, 0, 1), "playlist 0 is detected like any other");
    }

    g_context = "base other than 0";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        CHECK(!d.noteAdded(3, 2, 5), "add at base 2");
        CHECK(!d.noteAdded(3, 0, 5), "that add used up the clear");
    }

    g_context = "nothing added";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        CHECK(!d.noteAdded(3, 0, 0), "an empty add does not fire");
        CHECK(!d.noteAdded(3, 0, 5), "that add used up the clear");
    }

    g_context = "another playlist";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        CHECK(!d.noteAdded(4, 0, 5), "add on another playlist");
        CHECK(d.noteAdded(3, 0, 5), "unrelated add leaves the clear armed");
    }

    g_context = "a later clear replaces an earlier one";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        d.noteCleared(4);
        CHECK(!d.noteAdded(3, 0, 5), "earlier playlist");
        CHECK(d.noteAdded(4, 0, 5), "later playlist");
    }

    g_context = "disarm";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        d.disarm();
        CHECK(!d.noteAdded(3, 0, 5), "add after disarm");

        // A disarm queued by an earlier clear runs after the add it guards.
        d.noteCleared(3);
        CHECK(d.noteAdded(3, 0, 5), "disarm does not stop later detection");
        d.disarm();
        d.noteCleared(3);
        CHECK(d.noteAdded(3, 0, 5), "disarm with nothing armed is harmless");
    }

    g_context = "suppressed";
    {
        FinderOpenDetector d;
        d.setSuppressed(true);
        d.noteCleared(3);
        CHECK(!d.noteAdded(3, 0, 5), "clear and add while suppressed");
        d.setSuppressed(false);
        CHECK(!d.noteAdded(3, 0, 5), "a suppressed clear never armed");

        d.noteCleared(3);
        CHECK(d.noteAdded(3, 0, 5), "detection returns once lifted");
    }

    g_context = "armed, then suppressed";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        d.setSuppressed(true);
        CHECK(!d.noteAdded(3, 0, 5), "add while suppressed");
        d.setSuppressed(false);
        CHECK(!d.noteAdded(3, 0, 5), "that add used up the clear");
    }

    // The sequence the policy produces. Whether playlist_undo_restore reports
    // removed-to-zero then added is unverified, so assume the worst case.
    g_context = "the override's own events";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        CHECK(d.noteAdded(3, 0, 5), "the external replacement");

        d.setSuppressed(true);
        d.noteCleared(3);                     // undo restore, or the no-undo clear
        CHECK(!d.noteAdded(3, 0, 8), "restored content at base 0");
        CHECK(!d.noteAdded(3, 8, 5), "append after the restored content");
        CHECK(!d.noteAdded(7, 0, 5), "insert into an empty target playlist");
        d.setSuppressed(false);

        CHECK(!d.noteAdded(3, 0, 5), "nothing left armed after the override");
    }

    TEST_MAIN_END();
}
