//
//  SyncReportTests.cpp
//

#include "common/tests/Check.h"
#include "tidal/SyncReport.h"

using namespace jl;
using namespace jl::tidal;
using enum SyncChangeType;

TEST(summary) {
    const SyncReport report{{{.type = Create, .playlistName = "a", .tracksAdded = 1},
                             {.type = Update, .playlistName = "b", .tracksAdded = 1, .tracksRemoved = 1},
                             {.type = Delete, .playlistName = "c", .tracksRemoved = 5},
                             {.type = Unchanged, .playlistName = "d"}}};
    for (const SyncChangeType type : {Create, Update, Delete, Unchanged}) CHECK_EQ(report.count(type), 1);
    CHECK_EQ(report.summary(), "1 new, 1 updated, 1 removed, 1 unchanged");
    CHECK_EQ(SyncReport().summary(), "No changes");
}

TEST(moves) {
    const SyncChange move = SyncChange::rename("TIDAL » X", "TIDAL » F » X", 0, 0, "u1");
    CHECK_EQ(move.type, Rename);
    CHECK_EQ(move.previousName, "TIDAL » X");
    CHECK_EQ(move.playlistName, "TIDAL » F » X");

    const SyncReport withMoves{{{.type = Create, .playlistName = "a", .tracksAdded = 1},
                                move,
                                SyncChange::rename("TIDAL » Y", "TIDAL » F » Y", 2, 0, "u2"),
                                {.type = Unchanged, .playlistName = "d"}}};
    CHECK_EQ(withMoves.count(Rename), 2);
    CHECK_EQ(withMoves.count(Update), 0);   // a move with new tracks is not also an update
    CHECK_EQ(withMoves.summary(), "1 new, 2 moved, 1 unchanged");

    const SyncReport movesOnly{{move}};
    CHECK_EQ(movesOnly.summary(), "1 moved");
    CHECK_EQ(movesOnly.count(Create) + movesOnly.count(Update) + movesOnly.count(Delete), 0);
}

TEST(everyWord) {
    const SyncReport report{{{.type = Skip}, {.type = Unlink}, {.type = Unchanged}, {.type = Rename}}, 2};
    CHECK_EQ(report.summary(), "1 moved, 1 no longer synced, 1 skipped, 1 unchanged, 2 could not be read from TIDAL");
}

TEST(noChanges) {
    CHECK_EQ(SyncReport().messageForNoChanges("Up to date"), "Up to date");
    const SyncReport unread{{}, 3};
    CHECK_EQ(unread.summary(), "No changes, 3 could not be read from TIDAL");
    CHECK_EQ(unread.messageForNoChanges("Up to date"),
             "No changes in what could be read. 3 playlist(s) or favorites could not be read from TIDAL");
    const SyncChange skip = SyncChange::skip(SyncSkipReason::EmptyOnTidal, "TIDAL » A", "u1");
    CHECK_EQ(SyncReport{{skip}}.messageForNoChanges("Up to date"),
             "Up to date. Skipped TIDAL » A (empty on TIDAL, your tracks stay)");
    CHECK_EQ((SyncReport{{skip, skip}, 1}.messageForNoChanges("Up to date")),
             "No changes in what could be read. 1 playlist(s) or favorites could not be read from TIDAL. "
             "Skipped TIDAL » A (empty on TIDAL, your tracks stay) and 1 more, see the console");
}

TEST(skipReasons) {
    CHECK_EQ(skipDescription(SyncSkipReason::None), "");
    CHECK_EQ(skipDescription(SyncSkipReason::UnclearName), "several playlists have this name");
    CHECK_EQ(skipDescription(SyncSkipReason::EmptyOnTidal), "empty on TIDAL, your tracks stay");
    CHECK_EQ(skipDescription(SyncSkipReason::SameTracks), "another playlist already has the same tracks");
    CHECK_EQ(skipDescription(SyncSkipReason::SameTitle), "TIDAL already has one with this title, pull first");
    CHECK_EQ(skipDescription(SyncSkipReason::NoLongerSynced), "was removed on TIDAL, no longer synced");
}
