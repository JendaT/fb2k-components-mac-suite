//
//  FinderOpenDetectorTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for FinderOpenDetector (clear-then-add recognition behind the
//  Finder-open override). Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/FinderOpenDetector.h"
#include "TestHarness.h"

#include <cstdio>

using namespace jl::simplaylist;

using jl::simplaylist::FinderOpenDetector;

// Redo unavailable throughout, as in a plain replacement.
static void clear(FinderOpenDetector &d, size_t playlist) {
    d.noteRemoving(playlist, false);
    d.noteCleared(playlist);
}

static bool add(FinderOpenDetector &d, size_t playlist, size_t base, size_t count) {
    return d.noteAdded(playlist, base, count, false);
}

int main() {
    g_context = "fires once";
    {
        FinderOpenDetector d;
        clear(d, 3);
        CHECK(add(d, 3, 0, 5), "clear then add at base 0 fires");
        CHECK(!add(d, 3, 0, 5), "a second add does not fire");
    }

    g_context = "each replacement fires";
    {
        FinderOpenDetector d;
        clear(d, 3);
        CHECK(add(d, 3, 0, 5), "first replacement");
        clear(d, 3);
        CHECK(add(d, 3, 0, 2), "second replacement");
    }

    g_context = "no clear";
    {
        FinderOpenDetector d;
        CHECK(!add(d, 3, 0, 5), "add without a clear");
        // Playlist 0 is a real index: the unarmed state must not read as armed.
        CHECK(!add(d, 0, 0, 5), "add on playlist 0 without a clear");
    }

    g_context = "playlist 0";
    {
        FinderOpenDetector d;
        clear(d, 0);
        CHECK(add(d, 0, 0, 1), "playlist 0 is detected like any other");
    }

    g_context = "base other than 0";
    {
        FinderOpenDetector d;
        clear(d, 3);
        CHECK(!add(d, 3, 2, 5), "add at base 2");
        CHECK(!add(d, 3, 0, 5), "that add used up the clear");
    }

    g_context = "nothing added";
    {
        FinderOpenDetector d;
        clear(d, 3);
        CHECK(!add(d, 3, 0, 0), "an empty add does not fire");
        CHECK(!add(d, 3, 0, 5), "that add used up the clear");
    }

    g_context = "another playlist";
    {
        FinderOpenDetector d;
        clear(d, 3);
        CHECK(!add(d, 4, 0, 5), "add on another playlist");
        CHECK(add(d, 3, 0, 5), "unrelated add leaves the clear armed");
    }

    g_context = "a later clear replaces an earlier one";
    {
        FinderOpenDetector d;
        clear(d, 3);
        clear(d, 4);
        CHECK(!add(d, 3, 0, 5), "earlier playlist");
        CHECK(add(d, 4, 0, 5), "later playlist");
    }

    g_context = "disarm";
    {
        FinderOpenDetector d;
        clear(d, 3);
        d.disarm();
        CHECK(!add(d, 3, 0, 5), "add after disarm");

        // A disarm queued by an earlier clear runs after the add it guards.
        clear(d, 3);
        CHECK(add(d, 3, 0, 5), "disarm does not stop later detection");
        d.disarm();
        clear(d, 3);
        CHECK(add(d, 3, 0, 5), "disarm with nothing armed is harmless");
    }

    g_context = "suppressed";
    {
        FinderOpenDetector d;
        d.setSuppressed(true);
        clear(d, 3);
        CHECK(!add(d, 3, 0, 5), "clear and add while suppressed");
        d.setSuppressed(false);
        CHECK(!add(d, 3, 0, 5), "a suppressed clear never armed");

        clear(d, 3);
        CHECK(add(d, 3, 0, 5), "detection returns once lifted");
    }

    g_context = "armed, then suppressed";
    {
        FinderOpenDetector d;
        clear(d, 3);
        d.setSuppressed(true);
        CHECK(!add(d, 3, 0, 5), "add while suppressed");
        d.setSuppressed(false);
        CHECK(!add(d, 3, 0, 5), "that add used up the clear");
    }

    // The sequence the policy produces: playlist_undo_restore reports
    // removed-to-zero then added, like any undo.
    g_context = "the override's own events";
    {
        FinderOpenDetector d;
        clear(d, 3);
        CHECK(add(d, 3, 0, 5), "the external replacement");

        d.setSuppressed(true);
        clear(d, 3);                     // undo restore, or the no-undo clear
        CHECK(!add(d, 3, 0, 8), "restored content at base 0");
        CHECK(!add(d, 3, 8, 5), "append after the restored content");
        CHECK(!add(d, 7, 0, 5), "insert into an empty target playlist");
        d.setSuppressed(false);

        CHECK(!add(d, 3, 0, 5), "nothing left armed after the override");
    }

    // Undo and redo raise the same events as a replacement. Redo availability on
    // either side of them is what's left to tell them apart.
    g_context = "redo availability";
    {
        const struct {
            bool redoBefore;
            bool redoAfter;
            bool fires;
            const char *what;
        } cases[] = {
            {false, false, true, "a plain replacement"},
            {false, true, false, "an undo: leaves a redo point"},
            {true, false, false, "a redo: used the last redo point"},
            {true, true, false, "an undo with redo already there, or a redo with more left"},
        };
        for (const auto &c : cases) {
            FinderOpenDetector d;
            d.noteRemoving(3, c.redoBefore);
            d.noteCleared(3);
            CHECK(d.noteAdded(3, 0, 5, c.redoAfter) == c.fires, c.what);
        }
    }

    g_context = "a rejected undo";
    {
        FinderOpenDetector d;
        d.noteRemoving(3, false);
        d.noteCleared(3);
        CHECK(!d.noteAdded(3, 0, 5, true), "the undo does not fire");
        CHECK(!add(d, 3, 0, 5), "that add used up the clear");
        clear(d, 3);
        CHECK(add(d, 3, 0, 5), "a later replacement fires");
    }

    // A false negative only keeps the host's replacement, so unknown means no.
    g_context = "redo state before the clear not known";
    {
        FinderOpenDetector d;
        d.noteCleared(3);
        CHECK(!add(d, 3, 0, 5), "no removing noted");

        d.noteRemoving(4, false);
        d.noteCleared(3);
        CHECK(!add(d, 3, 0, 5), "removing noted on another playlist");

        clear(d, 3);
        CHECK(add(d, 3, 0, 5), "noted on this playlist");
        d.noteCleared(3);
        CHECK(!add(d, 3, 0, 5), "the earlier clear used up the note");
    }

    // What the policy reads before it pays for a redo read.
    g_context = "armed for";
    {
        FinderOpenDetector d;
        CHECK(!d.isArmedFor(0), "nothing armed, playlist 0");
        CHECK(!d.isArmedFor(3), "nothing armed");

        clear(d, 3);
        CHECK(d.isArmedFor(3), "after a clear with no redo before it");
        CHECK(!d.isArmedFor(4), "not for another playlist");
        CHECK(!add(d, 4, 0, 5), "an unrelated add");
        CHECK(d.isArmedFor(3), "still armed after it");
        CHECK(add(d, 3, 0, 5), "the add");
        CHECK(!d.isArmedFor(3), "used up");

        d.noteRemoving(3, true);
        d.noteCleared(3);
        CHECK(!d.isArmedFor(3), "redo before the clear: no add could fire");

        d.noteCleared(3);
        CHECK(!d.isArmedFor(3), "no note: mode 0 never takes one, so its adds pay nothing");

        clear(d, 3);
        d.disarm();
        CHECK(!d.isArmedFor(3), "after a disarm");

        d.setSuppressed(true);
        clear(d, 3);
        CHECK(!d.isArmedFor(3), "a suppressed clear");
        d.setSuppressed(false);
    }

    g_context = "a clear of another playlist replaces an armed one";
    {
        FinderOpenDetector d;
        clear(d, 3);
        d.noteRemoving(4, true);
        d.noteCleared(4);
        CHECK(!d.isArmedFor(3), "the earlier clear is gone");
        CHECK(!d.isArmedFor(4), "and this one can't fire");
        CHECK(!add(d, 3, 0, 5), "earlier playlist");
        CHECK(!add(d, 4, 0, 5), "later playlist");
    }

    g_context = "a note taken while suppressed";
    {
        FinderOpenDetector d;
        d.setSuppressed(true);
        clear(d, 3);
        d.setSuppressed(false);
        d.noteCleared(3);
        CHECK(!add(d, 3, 0, 5), "the suppressed clear used up the note");
    }

    TEST_MAIN_END();
}
