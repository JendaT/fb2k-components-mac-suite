//
//  PlaylistHostTests.mm
//  foo_simplaylist_mac
//
//  The location hash, and the fake host the viewport tables stand on: if it fired events in the
//  wrong order or kept a number stable, those tables would be proving nothing. Then track
//  identity, and the fake as a PlaylistEditHost, which the list operations' commands will be
//  tested on: selection, focus, locks, undo and redo, scattered removal, permutation reorder,
//  insert, sort, the queue and its replay, default actions, imports and the call log. And the bound
//  callback's events, for a watched playlist while another is active (D207). Compiled standalone (no
//  SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/PlaylistDelta.mm src/Core/GroupLayout.mm src/Core/DetectionCore.mm
// TEST_DEPS: src/Core/PlaylistActionPlan.cpp

#import <Foundation/Foundation.h>
#include "FakePlaylistHost.h"
#import "TestHarness.h"

#include <set>
#include <sstream>
#include <string>
#include <type_traits>
#include <typeinfo>
#include <unordered_set>
#include <vector>

using namespace simplaylist;
using namespace simplaylist_test;

namespace {

std::string pumped(FakePlaylistHost &host) {
    std::string out;
    host.pump([&](FakeEvent event) {
        if (!out.empty()) out += " ";
        out += fakeEventName(event);
    });
    return out;
}

// pumpHeard's: each event with where it was heard, "name@playlist" ("name" with none), "+" for the bound callback's.
std::string heard(FakePlaylistHost &host) {
    std::string out;
    host.pumpHeard([&](const FakeHeard &heard) {
        if (!out.empty()) out += " ";
        out += fakeEventName(heard.event);
        if (heard.ref) out += "@" + host.nameOf(*heard.ref);
        if (heard.bound) out += "+";
    });
    return out;
}

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

// The playlist's tracks, by path without "file://".
std::string listed(FakePlaylistHost &host, const PlaylistRef &ref) {
    std::string out;
    const auto list = host.fakeSnapshot(ref);
    for (size_t i = 0; list && i < list->count(); i++) {
        if (!out.empty()) out += " ";
        const std::string &path = list->handles()[i].path;
        out += path.rfind("file://", 0) == 0 ? path.substr(7) : path;
    }
    return out;
}

std::set<std::string> wordsOf(const std::string &text) {
    std::set<std::string> words;
    std::istringstream in(text);
    for (std::string word; in >> word;) words.insert(word);
    return words;
}

uint32_t maskOf(LockFilter filter) { return static_cast<uint32_t>(filter); }

// A list no FakePlaylistHost made.
class OtherTrackList final : public TrackList {
public:
    size_t count() const override { return 1; }
    uint64_t locationHash(size_t) const override { return 1; }
    uint64_t identity(size_t) const override { return 1; }
};

static_assert(std::is_base_of_v<PlaylistHost, FakePlaylistHost> && std::is_base_of_v<PlaylistEditHost, FakePlaylistHost>,
              "the fake is both hosts");

}  // namespace

int main(void) {
    @autoreleasepool {

    {
        g_context = "hash";
        CHECK(hashTrackLocation("", 0) == 0x4d25767f9dce13f5ULL, "golden: empty path");
        CHECK(hashTrackLocation("file://a.flac", 0) == 0x33631491ea1e25b0ULL, "golden: path");
        CHECK(hashTrackLocation("file://a.flac", 2) == 0x73586ca296899ed2ULL, "golden: path and subsong");
        CHECK(hashTrackLocation("mac-volume://x/Caf\xC3\xA9.flac", 1) == 0x8c8dc3fc754f2e2dULL,
              "golden: UTF-8 bytes as they are");
        CHECK(hashTrackLocation(nullptr, 0) == hashTrackLocation("", 0), "a null path counts as empty");
        CHECK(hashTrackLocation("a", 1) != hashTrackLocation("a", 2), "the subsong counts");
        CHECK(hashTrackLocation("a", 1) != hashTrackLocation("b", 1), "the path counts");
    }

    {
        g_context = "identity";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A");
        const PlaylistRef sameName = host.createPlaylist("A");
        CHECK(a != sameName, "a duplicate is another playlist");

        host.removePlaylist(a);
        const PlaylistRef restored = host.createPlaylist("A");
        CHECK(restored != a, "a restored playlist doesn't get its old ref");
        CHECK(!host.exists(a), "the old ref stays gone");

        std::unordered_set<PlaylistRef, PlaylistRefHash> seen;
        for (int i = 0; i < 200; i++) seen.insert(host.createPlaylist("X"));
        CHECK_EQ(seen.size(), 200, "refs aren't reused");
    }

    {
        g_context = "numbers-move";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(3, 1));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(5, 1));
        CHECK_EQ(host.indexOf(b), 1, "B starts second");

        const PlaylistRef above = host.createPlaylist("Above", {}, 0);
        CHECK_EQ(host.indexOf(a), 1, "created above: A's number moves");
        CHECK_EQ(host.indexOf(b), 2, "and B's");
        CHECK_EQ(host.itemCount(b), 5, "but B is still B");

        host.movePlaylist(b, 0);
        CHECK_EQ(host.indexOf(b), 0, "moved to the front");
        CHECK_EQ(host.indexOf(above), 1, "the rest shift");

        host.removePlaylist(above);
        CHECK_EQ(host.indexOf(a), 1, "removed above: numbers come back down");
        host.renamePlaylist(a, "Renamed");
        CHECK(host.nameOf(a) == "Renamed", "renamed");
        CHECK_EQ(host.indexOf(a), 1, "same number");
        CHECK(host.exists(a), "same ref");
    }

    {
        g_context = "gone";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(3, 1));
        host.setFocus(a, 1);
        host.removePlaylist(a);
        CHECK(!host.exists(a), "doesn't exist");
        CHECK_EQ(host.itemCount(a), 0, "no items");
        CHECK(!host.focusItem(a).has_value(), "no focus");
        CHECK(host.snapshot(a) == nullptr, "no snapshot");
        CHECK_EQ(host.indexOf(a), SIZE_MAX, "no number");
    }

    {
        g_context = "snapshot";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(4, 2));
        const TrackListPtr before = host.snapshot(a);
        CHECK_EQ(before->count(), 4, "four tracks");
        const uint64_t first = before->locationHash(0);
        CHECK(first == hashTrackLocation("file://track0", 0), "the hash is the location's");

        host.removeTracks(a, 0, 2);
        CHECK_EQ(host.itemCount(a), 2, "the playlist changed");
        CHECK_EQ(before->count(), 4, "the snapshot didn't");
        CHECK(before->locationHash(0) == first, "nor its contents");
        CHECK_EQ(host.snapshot(a)->count(), 2, "a new one sees the change");
    }

    {
        g_context = "focus";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(4, 2));
        CHECK(!host.focusItem(a).has_value(), "none to start with");
        host.setFocus(a, 3);
        CHECK(host.focusItem(a) == std::optional<size_t>(3), "set");
        host.removeTracks(a, 0, 2);
        CHECK(host.focusItem(a) == std::optional<size_t>(1), "two before it gone: with its track, to 1");
        host.removeTracks(a, 1, 2);
        CHECK(!host.focusItem(a).has_value(), "its own track gone with none after it: none (not in the record)");
    }

    {
        // p4-base's --listops read the host's focus back after edits that made no focus write of their own: it moves
        // with its track, and when its own track goes it lands on the first track after it that stayed. The panel
        // hears focus events for the active playlist only, so of these steps only 5 and 15, both on the active A, say
        // what is heard.
        g_context = "focus as p4-base measured";
        {
            // Step 5, delete: the Delete key on the active A of 40, [2,9) selected and focus on 8, the last of them,
            // through -removeIndices:'s writes in the order PlaylistCommandsTests' "remove: the call-log order" pins.
            FakePlaylistHost deleting;
            const PlaylistRef a = deleting.createPlaylist("A", fakeAlbumTracks(40, 5, "a"));
            deleting.activate(a);
            deleting.setSelection(a, {{2, 9}});
            deleting.setFocusItem(a, 8);
            pumped(deleting);
            deleting.setSelection(a, {{2, 9}});
            deleting.undoBackup(a);
            CHECK(deleting.removeItems(a, {{2, 9}}), "removed");
            CHECK(deleting.focusItem(a) == std::optional<size_t>(2), "its own track gone: 8 -> 2, the first after it");
            CHECK_STR(pumped(deleting), "items_removed focus",
                      "the removal, then a focus change (the record: to none, then to 2; one event here, as the fake's "
                      "carry no index)");
            deleting.setFocusItem(a, 2);
            CHECK_STR(pumped(deleting), "", "the write of 2 after it: no change, so no event");
            deleting.setSelection(a, {{2, 3}});
            CHECK_EQ(deleting.itemCount(a), 33, "33 left, as read back");
            CHECK_STR(fakeRunsText(deleting.selection(a)), "[2,3)", "the one selected, as read back");
        }
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(20, 5, "a"));
        host.activate(a);
        host.setSelection(a, {{5, 8}});
        host.setFocusItem(a, 7);
        pumped(host);

        // Step 15, edited_capture: a track at 0 from elsewhere.
        host.insertTracks(a, 0, {FakeTrack{"file://edit"}});
        CHECK(host.focusItem(a) == std::optional<size_t>(8), "an insert before it: 7 -> 8, with its track");
        CHECK_STR(fakeRunsText(host.selection(a)), "[6,9)", "the selection with it");
        CHECK_STR(pumped(host), "items_added", "no focus event, as none was heard");

        // Step 19, cross_move: [10,13) out, focus on the last of them. Step 19's A wasn't active, so the record heard
        // nothing of it: the event here is step 5's rule on an active playlist, inferred.
        host.setFocusItem(a, 12);
        pumped(host);
        CHECK(host.removeItems(a, {{10, 13}}), "removed");
        CHECK(host.focusItem(a) == std::optional<size_t>(10), "its own track gone: 12 -> 10, the first after it that stayed");
        CHECK_STR(pumped(host), "items_removed focus",
                  "inferred, not measured: active here, the removal of the focused track is heard as at step 5");

        // Step 26, tabs_move: [2,5) out, focus on 4, through the mutator another component's edit uses. Its A wasn't
        // active either.
        host.setFocusItem(a, 4);
        pumped(host);
        host.removeTracks(a, 2, 5);
        CHECK(host.focusItem(a) == std::optional<size_t>(2), "4 -> 2");
        CHECK_STR(pumped(host), "items_removed focus", "inferred: another component's removal is heard the same");

        // Not in the record, the same count: tracks going only before it, scattered.
        host.setFocusItem(a, 10);
        pumped(host);
        const std::string focused = host.fakeSnapshot(a)->handles()[10].path;
        CHECK(host.removeItems(a, {{0, 1}, {3, 5}, {12, 14}}), "removed");
        CHECK(host.focusItem(a) == std::optional<size_t>(7), "three before it gone, two after: 10 -> 7");
        CHECK_STR(host.fakeSnapshot(a)->handles()[7].path, focused, "the same track");
        CHECK_STR(pumped(host), "items_removed", "no focus event: its track stayed (inferred, as for step 15's insert)");

        // Not in the record: an insert at its own place pushes its track down, and focus with it.
        host.insertTracks(a, 7, {FakeTrack{"file://pushed"}, FakeTrack{"file://pushed2"}});
        CHECK(host.focusItem(a) == std::optional<size_t>(9), "an insert at its place: 7 -> 9");
        CHECK(host.insertTracks(a, std::optional<size_t>(10), FakeTrackList({FakeTrack{"file://after"}}), false) ==
                  std::optional<size_t>(10),
              "the edit host's insert");
        CHECK(host.focusItem(a) == std::optional<size_t>(9), "an insert after it: stays");
        CHECK(host.insertTracks(a, std::optional<size_t>(0), FakeTrackList({FakeTrack{"file://top"}}), false) ==
                  std::optional<size_t>(0),
              "the edit host's insert at the top");
        CHECK(host.focusItem(a) == std::optional<size_t>(10), "an insert before it: 9 -> 10");
        CHECK_STR(pumped(host), "items_added items_added items_added",
                  "no focus event for an insert at, after or above it, the edit host's too (step 15 measured above)");

        // A reorder keeps focus a number (unmeasured: every reorder in the record sets focus after it).
        host.moveTracks(a, 0, 1, 5);
        CHECK(host.focusItem(a) == std::optional<size_t>(10), "a reorder: the number stays");
    }

    {
        g_context = "event-order";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(2, 1));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(2, 1));
        const PlaylistRef c = host.createPlaylist("C", fakeAlbumTracks(2, 1));
        CHECK_STR(pumped(host), "created created created", "three created");

        host.activate(a);
        CHECK_STR(pumped(host), "switched", "activate");
        host.activate(a);
        CHECK_STR(pumped(host), "", "activating the active one does nothing");

        // create_playlist, then set_active_playlist: created comes first.
        const PlaylistRef d = host.createPlaylist("D", {}, 0);
        host.activate(d);
        CHECK(host.activePlaylist() == std::optional<PlaylistRef>(d), "already active before the hop");
        CHECK_STR(pumped(host), "created switched", "created before switched");

        host.movePlaylist(b, 0);
        host.renamePlaylist(b, "B2");
        CHECK_STR(pumped(host), "reordered renamed", "neither is a switch");

        // Removing what isn't active: no switch, and the active one keeps its ref.
        host.removePlaylist(c);
        CHECK_STR(pumped(host), "removed", "removing another playlist");
        CHECK(host.activePlaylist() == std::optional<PlaylistRef>(d), "active is untouched");

        // remove_playlist_switch on the active one, at number N: what took N becomes active.
        host.activate(b);
        pumped(host);
        const size_t numberOfB = host.indexOf(b);
        const PlaylistRef nextAtSameNumber = a;
        host.movePlaylist(a, numberOfB + 1);
        pumped(host);
        host.removePlaylistSwitch(b);
        CHECK(host.activePlaylist() == std::optional<PlaylistRef>(nextAtSameNumber), "already moved on before the hop");
        CHECK_STR(pumped(host), "removed switched switched", "removal before switch, through none");

        // remove_playlist_switch on the last one: the new last.
        host.movePlaylist(a, 99);
        pumped(host);
        const PlaylistRef last = a;
        host.activate(last);
        pumped(host);
        host.removePlaylistSwitch(last);
        CHECK(host.activePlaylist() == std::optional<PlaylistRef>(d), "the new last takes over");
        pumped(host);

        // And the last playlist of all: nothing active.
        host.removePlaylistSwitch(d);
        CHECK(!host.activePlaylist().has_value(), "nothing left to activate");
        CHECK_STR(pumped(host), "removed switched", "one switch, to none");
    }

    {
        g_context = "item-events";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(6, 2));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(6, 2));
        host.activate(a);
        pumped(host);

        host.insertTracks(a, 0, fakeAlbumTracks(1, 1));
        host.removeTracks(a, 0, 1);
        host.moveTracks(a, 0, 2, 3);
        CHECK_STR(pumped(host), "items_added items_removed items_reordered", "on the active playlist");

        host.insertTracks(b, 0, fakeAlbumTracks(1, 1));
        host.removeTracks(b, 0, 1);
        CHECK_STR(pumped(host), "", "another playlist's items fire nothing");
        CHECK_EQ(host.itemCount(b), 6, "though they did change");
    }

    {
        g_context = "move-tracks";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(5, 5));
        host.moveTracks(a, 0, 2, 3);
        const auto list = host.fakeSnapshot(a);
        const char *const expected[] = {"file://track2", "file://track3", "file://track4", "file://track0", "file://track1"};
        for (size_t i = 0; i < 5; i++) {
            CHECK(list->track(i).path == expected[i], "moved block lands where asked");
        }
    }

    {
        g_context = "pump";
        FakePlaylistHost host;
        CHECK(!host.hasPendingEvents(), "nothing queued");
        const PlaylistRef a = host.createPlaylist("A");
        const PlaylistRef b = host.createPlaylist("B");
        CHECK(host.hasPendingEvents(), "queued, not delivered");

        // A handler that mutates: its event goes out after what was queued ahead of it.
        std::string order;
        bool activated = false;
        const size_t delivered = host.pump([&](FakeEvent event) {
            order += fakeEventName(event);
            order += " ";
            if (!activated) {
                activated = true;
                host.activate(b);
            }
        });
        CHECK_STR(order, "created created switched ", "in the order they were queued");
        CHECK_EQ(delivered, 3, "all counted");
        CHECK(!host.hasPendingEvents(), "nothing left");
        (void)a;
    }

    {
        g_context = "callbacks in the mutation";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(6, 2));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(6, 2));
        host.activate(a);
        pumped(host);

        std::vector<FakeItemChange> heard;
        std::vector<size_t> countsThen;
        host.onItemChange = [&](const FakeItemChange &change) {
            heard.push_back(change);
            countsThen.push_back(host.itemCount(change.ref));
        };
        host.removeTracks(a, 1, 3);
        CHECK_EQ(heard.size(), 2, "removing, then removed");
        CHECK_EQ(heard[0].kind, FakeItemChange::Removing, "removing first");
        CHECK_EQ(countsThen[0], 6, "while the tracks are still there");
        CHECK_EQ(heard[1].kind, FakeItemChange::Removed, "then removed");
        CHECK_EQ(countsThen[1], 4, "once they've gone");
        CHECK(heard[1].ranges.size() == 1 && heard[1].ranges[0].begin == 1 && heard[1].ranges[0].end == 3,
              "in the old positions");
        CHECK_EQ(heard[1].oldCount, 6, "from 6");
        CHECK_EQ(heard[1].newCount, 4, "to 4");
        CHECK(heard[1].active, "the active playlist's");

        heard.clear();
        host.insertTracks(a, 2, fakeAlbumTracks(3, 3, "new"));
        CHECK(heard.size() == 1 && heard[0].kind == FakeItemChange::Added, "added");
        CHECK(heard[0].ranges[0].begin == 2 && heard[0].ranges[0].end == 5, "where they are now");
        CHECK_EQ(heard[0].newCount, 7, "7 now");

        heard.clear();
        host.moveTracks(a, 0, 2, 3);
        const std::vector<size_t> order = {2, 3, 4, 0, 1, 5, 6};
        CHECK(heard.size() == 1 && heard[0].order == order, "the host's order: where each track was");

        heard.clear();
        host.insertTracks(b, 0, fakeAlbumTracks(1, 1));
        CHECK(heard.size() == 1 && !heard[0].active, "another playlist's is heard, as not the active one's");
        CHECK_EQ(heard[0].playlist, 1, "by its number");

        std::vector<std::string> paths;
        host.onTracksChanged = [&](const std::vector<std::string> &changed) { paths = changed; };
        heard.clear();
        host.retag(a, 0, 2, "tagged");
        CHECK_EQ(paths.size(), 2, "the metadb's tracks");
        CHECK(heard.size() == 1 && heard[0].kind == FakeItemChange::Modified, "and the playlist's modify");
        CHECK_STR(pumped(host), "items_removed items_added items_reordered items_modified",
                  "the active playlist's events still queue");
    }

    {
        g_context = "posted blocks";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A");
        std::string order;
        host.post([&] { order += "block "; });
        host.activate(a);
        host.post([&] { order += "second "; });
        const size_t delivered = host.pump([&](FakeEvent event) {
            order += fakeEventName(event);
            order += " ";
        });
        CHECK_STR(order, "created block switched second ", "in their places among the events");
        CHECK_EQ(delivered, 2, "blocks aren't events");
    }

    {
        g_context = "track identity";
        FakePlaylistHost host;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(3, 1, "t");
        tracks.push_back(tracks[0]);  // t0 again, at 3
        FakeTrack secondSubsong = tracks[0];
        secondSubsong.subsong = 1;
        tracks.push_back(secondSubsong);  // t0's second subsong, at 4
        const PlaylistRef a = host.createPlaylist("A", tracks);
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(2, 1, "t"));
        const TrackListPtr listA = host.snapshot(a);
        const TrackListPtr listB = host.snapshot(b);
        CHECK(listA->identity(0) == listA->identity(3), "the same file at two places is one track");
        CHECK(listA->identity(0) != listA->identity(4), "another subsong is another track");
        CHECK(listA->identity(0) != listA->identity(1), "another file is another track");
        CHECK(listA->identity(1) == listB->identity(1), "the same in another playlist");
        CHECK(host.snapshot(a)->identity(2) == listA->identity(2), "and in a list taken again");
    }

    {
        g_context = "one override serves both hosts";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(4, 1, "t"));
        host.activate(a);
        host.setFocus(a, 2);
        PlaylistHost &view = host;
        PlaylistEditHost &edit = host;
        CHECK(edit.activePlaylist() == std::optional<PlaylistRef>(a) && view.activePlaylist() == edit.activePlaylist(),
              "activePlaylist");
        CHECK_EQ(edit.itemCount(a), 4, "itemCount");
        CHECK_EQ(view.itemCount(a), edit.itemCount(a), "the same through either");
        CHECK(edit.focusItem(a) == std::optional<size_t>(2) && view.focusItem(a) == edit.focusItem(a), "focusItem");
    }

    {
        g_context = "edit host reads";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(5, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(2, 1, "u"));
        CHECK_EQ(host.lockMask(a), 0, "no lock");
        host.setLockMask(a, maskOf(LockFilter::Add) | maskOf(LockFilter::Reorder));
        CHECK_EQ(host.lockMask(a), 5, "the lock's mask");
        CHECK(host.selection(a).empty(), "nothing selected to start with");
        CHECK(!host.playingItem(a).has_value(), "nothing playing");
        host.setPlaying(a, 3);
        CHECK(host.playingItem(a) == std::optional<size_t>(3), "playing here");
        CHECK(!host.playingItem(b).has_value(), "not in another playlist");

        const TrackListPtr picked = host.tracksAt(a, {4, 0, 4});
        const TrackListPtr all = host.snapshot(a);
        CHECK(picked && picked->count() == 3, "three asked, three given");
        CHECK(picked->identity(0) == all->identity(4) && picked->identity(1) == all->identity(0) &&
                  picked->identity(2) == all->identity(4),
              "in the order given");
        CHECK(host.tracksAt(a, {1, 5}) == nullptr, "a place past the end: none");
        CHECK(host.tracksAt(a, {}) && host.tracksAt(a, {})->count() == 0, "none asked: an empty list");

        const TrackListPtr located = host.tracksFromLocations({"file://t2", "file://t2"}, {0, 1});
        CHECK(located && located->count() == 2, "two locations");
        CHECK(located->identity(0) == all->identity(2), "a location is the track there");
        CHECK(located->identity(1) != located->identity(0), "with its subsong");
        CHECK(host.tracksFromLocations({"file://t2"}, {}) == nullptr, "lengths that differ: none");
        CHECK(host.tracksFromLocations({}, {}) && host.tracksFromLocations({}, {})->count() == 0, "none: an empty list");

        host.removePlaylist(a);
        CHECK_EQ(host.lockMask(a), 0, "gone: no lock");
        CHECK(host.selection(a).empty(), "gone: no selection");
        CHECK(!host.playingItem(a).has_value(), "gone: not playing");
        CHECK(host.tracksAt(a, {0}) == nullptr, "gone: no tracks");
        CHECK_EQ(host.queueCount(), 0, "an empty queue");
        CHECK(host.calls.empty(), "reads aren't logged");

        host.logLockReads = true;
        CHECK_EQ(host.lockMask(b), 0, "asked to log lock reads: the same answer");
        host.setLockMask(b, maskOf(LockFilter::Remove));
        CHECK_EQ(host.lockMask(b), 2, "and the mask");
        CHECK_STR(host.callLog(), "lockMask B -> 0; lockMask B -> 2", "each lock read logged, with its mask");
        host.logLockReads = false;
        host.calls.clear();
        host.lockMask(b);
        CHECK(host.calls.empty(), "and not once that's off");
    }

    {
        g_context = "selection and focus";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(8, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(3, 1, "u"));
        host.activate(a);
        pumped(host);

        host.setSelection(a, {{5, 7}, {1, 2}, {6, 9}, {20, 30}});
        CHECK_STR(fakeRunsText(host.selection(a)), "[1,2) [5,8)", "cut at the end, joined, in order");
        CHECK_STR(pumped(host), "selection", "the active playlist's change is heard");
        host.setSelection(a, {{1, 2}, {5, 8}});
        CHECK_STR(pumped(host), "", "no change, nothing heard");
        host.setSelection(b, {{0, 1}});
        CHECK_STR(pumped(host), "", "another playlist's isn't heard");
        CHECK_STR(fakeRunsText(host.selection(b)), "[0,1)", "though it changed");

        host.insertTracks(a, 0, fakeAlbumTracks(1, 1, "new"));
        CHECK_STR(fakeRunsText(host.selection(a)), "[2,3) [6,9)", "an insert above moves it down");
        host.removeTracks(a, 0, 3);
        CHECK_STR(listed(host, a), "t2 t3 t4 t5 t6 t7", "the new one, t0 and t1 went");
        CHECK_STR(fakeRunsText(host.selection(a)), "[3,6)", "the selected one that went takes its flag with it");
        host.moveTracks(a, 3, 6, 0);
        CHECK_STR(fakeRunsText(host.selection(a)), "[0,3)", "a move takes it along");
        pumped(host);

        host.setFocusItem(a, 4);
        CHECK(host.focusItem(a) == std::optional<size_t>(4), "focused");
        CHECK_STR(pumped(host), "focus", "heard");
        host.setFocusItem(a, 4);
        CHECK_STR(pumped(host), "", "no change, nothing heard");
        host.setFocusItem(a, 6);
        CHECK(!host.focusItem(a).has_value(), "past the end: no focus");
        CHECK_STR(pumped(host), "focus", "a change all the same");
        host.setFocusItem(a, 1);
        host.setFocusItem(a, SIZE_MAX);
        CHECK(!host.focusItem(a).has_value(), "SIZE_MAX clears it, as an appended import's did before B4c");
        host.setFocusItem(b, 2);
        CHECK(host.focusItem(b) == std::optional<size_t>(2), "another playlist's");
        CHECK_STR(pumped(host), "focus focus", "only the active playlist's heard");
        CHECK_STR(host.callLog(),
                  "setSelection A [5,7) [1,2) [6,9) [20,30); setSelection A [1,2) [5,8); setSelection B [0,1); "
                  "setFocusItem A 4; setFocusItem A 4; setFocusItem A 6; setFocusItem A 1; setFocusItem A none; "
                  "setFocusItem B 2",
                  "each write as it was asked, the mutators' edits not at all");
    }

    {
        // D207: with watched set, the bound callback's events too, for a watched playlist while another is active.
        g_context = "bound events";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(8, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(8, 1, "u"));
        const PlaylistRef c = host.createPlaylist("C", fakeAlbumTracks(8, 1, "v"));
        host.activate(a);
        pumped(host);

        host.setSelection(b, {{0, 1}});
        host.setFocusItem(b, 1);
        host.insertTracks(b, 0, fakeAlbumTracks(1, 1, "new"));
        CHECK_STR(heard(host), "", "nothing watched: another playlist's isn't heard, as before");

        host.watched = {b};
        host.setSelection(b, {{0, 2}});
        host.setFocusItem(b, 5);
        host.insertTracks(b, 0, fakeAlbumTracks(1, 1, "new"));
        host.removeTracks(b, 0, 1);
        host.moveTracks(b, 0, 2, 3);
        host.retag(b, 0, 1, "x");
        host.replaceTracks(b, 0, fakeAlbumTracks(1, 1, "other"));
        host.hostEventIn(b, FakeEvent::FocusChanged);
        CHECK_STR(heard(host),
                  "selection@B+ focus@B+ items_added@B+ items_removed@B+ items_reordered@B+ items_modified@B+ "
                  "items_modified@B+ focus@B+",
                  "B watched, A active: B's item, selection and focus events, bound, with B");
        host.setSelection(b, {{0, 3}});
        CHECK_STR(pumped(host), "", "pump leaves them out");

        host.setSelection(c, {{0, 1}});
        host.hostEventIn(c, FakeEvent::SelectionChanged);
        CHECK_STR(heard(host), "", "C isn't watched: nothing");

        host.setSelection(a, {{0, 1}});
        host.hostEvent(FakeEvent::QueueChanged);
        CHECK_STR(heard(host), "selection@A queue@A", "the active playlist's as before, with the active one");

        host.activate(b);
        host.setSelection(b, {{0, 1}});
        host.setFocusItem(b, 0);
        CHECK_STR(heard(host), "switched@B selection@B focus@B", "B made active: its events are the active playlist's");
        host.setSelection(a, {{0, 2}});
        CHECK_STR(heard(host), "", "and A, not watched, is heard no more");

        host.activate(std::nullopt);
        host.setFocusItem(b, 4);
        CHECK_STR(heard(host), "switched focus@B+", "nothing active: B's are bound");

        // Counted as events by pumpHeard; pump counts only those it hands on.
        host.activate(a);
        pumped(host);
        host.setFocusItem(b, 5);
        host.setFocusItem(a, 3);
        size_t handed = 0;
        CHECK_EQ(host.pumpHeard([&](const FakeHeard &) { handed++; }), 2, "pumpHeard counts both");
        CHECK_EQ(handed, 2, "and hands both on");
        host.setFocusItem(b, 6);
        host.setFocusItem(a, 4);
        CHECK_EQ(host.pump([](FakeEvent) {}), 1, "pump only A's");
    }

    {
        g_context = "locks";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(4, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(2, 1, "u"));
        const TrackListPtr fromB = host.tracksAt(b, {0, 1});

        host.setLockMask(a, maskOf(LockFilter::Add));
        CHECK(!host.insertTracks(a, std::nullopt, *fromB, true).has_value(), "the add lock refuses an insert");
        CHECK(host.removeItems(a, {{0, 1}}), "not a removal");
        host.setLockMask(a, maskOf(LockFilter::Remove));
        CHECK(!host.removeItems(a, {{0, 1}}), "the remove lock refuses a removal");
        CHECK(host.insertTracks(a, 0, *fromB, false) == std::optional<size_t>(0), "not an insert");
        host.setLockMask(a, maskOf(LockFilter::Reorder));
        CHECK(!host.reorderItems(a, {1, 0, 2, 3, 4}), "the reorder lock refuses a reorder");
        CHECK(!host.sortByFormat(a, "%path%", false), "and a sort");
        CHECK(!host.sortByFormat(a, nullptr, false), "and a shuffle");
        CHECK_STR(listed(host, a), "u0 u1 t1 t2 t3", "only what was let through");
        CHECK_STR(host.callLog(),
                  "insertTracks A at=end n=2 select=1 -> refused; removeItems A [0,1); "
                  "removeItems A [0,1) -> refused; insertTracks A at=0 n=2 select=0 -> 0; "
                  "reorderItems A 1 0 2 3 4 -> refused; sortByFormat A pattern=%path% selection=0 -> refused; "
                  "sortByFormat A pattern=null selection=0 -> refused",
                  "each refusal logged");

        host.removePlaylist(b);
        CHECK(!host.insertTracks(b, 0, *fromB, true).has_value(), "gone: no insert");
        CHECK(!host.removeItems(b, {{0, 1}}), "gone: no removal");
        CHECK(!host.reorderItems(b, {1, 0}), "gone: no reorder");
        CHECK(!host.sortByFormat(b, "%path%", false), "gone: no sort");
        CHECK_STR(host.calls.back().playlist, "?", "and the log has no name for it");
    }

    {
        g_context = "scattered removal and reorder";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(7, 1, "t"));
        host.activate(a);
        host.setSelection(a, {{0, 1}, {4, 6}});
        host.setFocusItem(a, 6);
        pumped(host);
        std::vector<FakeItemChange> heard;
        std::vector<size_t> countsThen;
        host.onItemChange = [&](const FakeItemChange &change) {
            heard.push_back(change);
            countsThen.push_back(host.itemCount(change.ref));
        };

        CHECK(host.removeItems(a, {{5, 6}, {1, 3}, {2, 4}, {9, 12}}), "removed");
        CHECK_STR(listed(host, a), "t0 t4 t6", "the runs out, those past the end ignored");
        CHECK_EQ(heard.size(), 2, "one removing and one removed for them all");
        CHECK(heard[0].kind == FakeItemChange::Removing && heard[1].kind == FakeItemChange::Removed, "in that order");
        CHECK_STR(fakeRunsText(heard[0].ranges), "[1,4) [5,6)", "in the old places, joined");
        CHECK_EQ(countsThen[0], 7, "removing: the tracks still there");
        CHECK_EQ(countsThen[1], 3, "removed: gone");
        CHECK_EQ(heard[1].newCount, 3, "to 3");
        CHECK_STR(fakeRunsText(host.selection(a)), "[0,2)", "the selection went with the tracks");
        CHECK(host.focusItem(a) == std::optional<size_t>(2), "focus with its track, t6, now at 2");
        CHECK_STR(pumped(host), "items_removed", "one event");

        heard.clear();
        CHECK(host.removeItems(a, {{3, 5}}), "nothing in range: allowed");
        CHECK(heard.empty(), "and nothing heard");

        CHECK(host.reorderItems(a, {2, 0, 1}), "a permutation");
        CHECK_STR(listed(host, a), "t6 t0 t4", "order[i] is where the track now at i was");
        CHECK_STR(fakeRunsText(host.selection(a)), "[1,3)", "the selection with them");
        CHECK(heard.size() == 1 && heard[0].kind == FakeItemChange::Reordered &&
                  heard[0].order == std::vector<size_t>({2, 0, 1}),
              "heard with the host's order");
        CHECK(!host.reorderItems(a, {0, 1}), "too short: refused");
        CHECK(!host.reorderItems(a, {0, 0, 1}), "a repeat: refused");
        CHECK(!host.reorderItems(a, {0, 1, 3}), "past the end: refused");
        CHECK_STR(listed(host, a), "t6 t0 t4", "and nothing moved");
        CHECK_EQ(heard.size(), 1, "or was heard");
        host.onItemChange = nullptr;
    }

    {
        g_context = "insert";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(3, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(3, 1, "u"));
        host.activate(a);
        pumped(host);
        host.setSelection(a, {{0, 1}});
        const TrackListPtr two = host.tracksAt(b, {2, 0});
        CHECK(host.insertTracks(a, 1, *two, true) == std::optional<size_t>(1), "before 1");
        CHECK_STR(listed(host, a), "t0 u2 u0 t1 t2", "in the list's order");
        CHECK_STR(fakeRunsText(host.selection(a)), "[0,3)", "the new ones selected, the others keep theirs");
        CHECK(host.insertTracks(a, std::nullopt, *two, false) == std::optional<size_t>(5), "nullopt appends");
        CHECK(host.insertTracks(a, 99, *two, false) == std::optional<size_t>(7), "past the end appends");
        CHECK_STR(listed(host, a), "t0 u2 u0 t1 t2 u2 u0 u2 u0", "both at the end");
        CHECK_STR(fakeRunsText(host.selection(a)), "[0,3)", "not selected when select is off");
        CHECK(host.insertTracks(a, 0, *host.tracksAt(b, {}), true) == std::optional<size_t>(0), "no tracks: its place");
        CHECK_STR(pumped(host), "selection items_added items_added items_added", "and nothing heard for it");

        host.retag(b, 2, 3, "retagged");
        CHECK(host.fakeSnapshot(a)->track(1).header == "retagged", "an inserted track's tags are the metadb's, now");
        bool threw = false;
        try {
            host.insertTracks(a, 0, OtherTrackList(), true);
        } catch (const std::bad_cast &) {
            threw = true;
        }
        CHECK(threw, "a list another host made: bad_cast, as SdkPlaylistHost's handlesOf throws");
        CHECK_EQ(host.itemCount(a), 9, "and nothing went in");
    }

    {
        g_context = "insert: a failure, and code in its callbacks";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(3, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(3, 1, "u"));
        const TrackListPtr one = host.tracksAt(b, {1});
        host.failInserts = true;
        CHECK(!host.insertTracks(a, 0, *one, true).has_value(), "failInserts: nullopt");
        CHECK_STR(listed(host, a), "t0 t1 t2", "nothing went in");
        CHECK_STR(host.callLog(), "insertTracks A at=0 n=1 select=1 -> failed", "logged as failed, not refused");
        host.failInserts = false;

        host.calls.clear();
        std::string seen;
        int runs = 0;
        host.duringInsert = [&] {
            runs++;
            seen = listed(host, a) + " | " + host.callLog();
            host.removePlaylist(b);
        };
        CHECK(host.insertTracks(a, 1, *one, false) == std::optional<size_t>(1), "inserted");
        CHECK_EQ(runs, 1, "duringInsert ran once");
        CHECK_STR(seen, "t0 u1 t1 t2 | insertTracks A at=1 n=1 select=0 -> 1", "with the tracks in and the insert logged");
        CHECK(!host.exists(b), "and what it did stands");

        host.setLockMask(a, (uint32_t)LockFilter::Add);
        CHECK(!host.insertTracks(a, 0, *one, false).has_value(), "refused by the lock");
        CHECK_EQ(runs, 1, "not run when nothing went in");
    }

    {
        g_context = "undo and redo";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(5, 1, "t"));
        host.activate(a);
        pumped(host);
        CHECK(!host.undoRestore(a), "nothing to undo");
        CHECK(!host.redoRestore(a), "nothing to redo");

        // As p4-base's --listops steps 3-8, on fewer tracks: the backup made at focus 2, the edit leaving focus 0.
        host.setSelection(a, {{1, 3}});
        host.setFocusItem(a, 2);
        host.undoBackup(a);
        host.removeItems(a, {{1, 3}});
        host.setFocusItem(a, 0);
        CHECK_STR(listed(host, a), "t0 t3 t4", "the edit");
        pumped(host);
        std::vector<FakeItemChange> heard;
        std::vector<size_t> redoThen;
        host.onItemChange = [&](const FakeItemChange &change) {
            heard.push_back(change);
            redoThen.push_back(host.redoDepth(a));
        };

        CHECK(host.undoRestore(a), "undone");
        CHECK_STR(listed(host, a), "t0 t1 t2 t3 t4", "the tracks back");
        CHECK_STR(fakeRunsText(host.selection(a)), "[1,3)", "with their selection");
        CHECK(host.focusItem(a) == std::optional<size_t>(2), "and the focus the backup was made with (step 6)");
        CHECK_EQ(heard.size(), 3, "a replacement, as M4 measured");
        CHECK(heard[0].kind == FakeItemChange::Removing && heard[0].oldCount == 3 && heard[0].newCount == 0,
              "everything removing, to 0");
        CHECK(heard[1].kind == FakeItemChange::Removed, "removed");
        CHECK(heard[2].kind == FakeItemChange::Added && heard[2].ranges[0].begin == 0 && heard[2].ranges[0].end == 5 &&
                  heard[2].newCount == 5,
              "then added at 0");
        CHECK(redoThen == std::vector<size_t>({1, 1, 1}), "redo is there inside an undo's events");
        CHECK_STR(pumped(host), "items_removed items_added", "as the active playlist's events");
        CHECK_EQ(host.undoDepth(a), 0, "undo used");
        CHECK_EQ(host.redoDepth(a), 1, "redo has it");

        heard.clear();
        redoThen.clear();
        CHECK(host.redoRestore(a), "redone");
        CHECK_STR(listed(host, a), "t0 t3 t4", "the edit back");
        CHECK(host.focusItem(a) == std::optional<size_t>(0), "with the focus the undo made its redo point at (step 7)");
        CHECK_EQ(heard.size(), 3, "the same three events");
        CHECK(redoThen == std::vector<size_t>({1, 1, 1}), "redo still there inside a redo's events");
        CHECK_EQ(host.redoDepth(a), 0, "used up once it returns");
        CHECK_EQ(host.undoDepth(a), 1, "and undo has the point again");
        host.onItemChange = nullptr;

        host.undoRestore(a);
        CHECK(host.focusItem(a) == std::optional<size_t>(2), "undone again: the backup's focus again (step 8)");
        host.removeItems(a, {{0, 1}});
        CHECK_EQ(host.redoDepth(a), 1, "an edit with no backup keeps redo");
        host.undoBackup(a);
        CHECK_EQ(host.redoDepth(a), 0, "a backup drops it");
        CHECK(!host.redoRestore(a), "nothing to redo");
        CHECK_STR(host.calls.back().args, "-> none", "logged as such");

        // As step 20: B had no focus at its backup, and the move into it left one.
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(3, 1, "u"));
        host.undoBackup(b);
        host.setFocusItem(b, 1);
        CHECK(host.undoRestore(b), "undone in B");
        CHECK(!host.focusItem(b), "a point made with no focus puts none back");
    }

    {
        g_context = "sort";
        FakePlaylistHost host;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(6, 1, "t");
        const char *const albums[] = {"c", "a", "b", "a", "c", "b"};
        for (size_t i = 0; i < tracks.size(); i++) tracks[i].header = albums[i];
        const PlaylistRef a = host.createPlaylist("A", tracks);
        host.sortKey = [](const FakeTrack &track, const std::string &pattern) {
            return pattern == "%album%" ? track.header : track.path;
        };
        CHECK(host.sortByFormat(a, "%album%", false), "sorted");
        CHECK_STR(listed(host, a), "t1 t3 t2 t5 t0 t4", "by the key, ties in their order");

        host.setSelection(a, {{0, 1}, {4, 6}});
        CHECK(host.sortByFormat(a, "%path%", true), "the selection sorted");
        CHECK_STR(listed(host, a), "t0 t3 t2 t5 t1 t4", "only the selected moved, among their own places");
        CHECK_STR(fakeRunsText(host.selection(a)), "[0,1) [4,6)", "and they stay selected");

        const PlaylistRef b = host.createPlaylist("B", {tracks[1]});
        host.retagUnseen(b, 0, 1, "zz");
        CHECK(host.sortByFormat(a, "%album%", false), "sorted again");
        CHECK_STR(listed(host, a), "t3 t2 t5 t0 t4 t1", "by the tags the metadb has now");

        FakePlaylistHost other;
        const PlaylistRef c = host.createPlaylist("C", fakeAlbumTracks(10, 1, "s"));
        const PlaylistRef d = other.createPlaylist("C", fakeAlbumTracks(10, 1, "s"));
        const std::string before = listed(host, c);
        CHECK(host.sortByFormat(c, nullptr, false) && other.sortByFormat(d, nullptr, false), "shuffled");
        CHECK(listed(host, c) != before, "a null pattern moves them");
        CHECK(wordsOf(listed(host, c)) == wordsOf(before) && wordsOf(before).size() == 10, "each track once");
        CHECK_STR(listed(host, c), listed(other, d), "the same on every run");
    }

    {
        g_context = "queue and default action";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(5, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(5, 1, "u"));
        host.activate(a);
        pumped(host);
        host.queueItem(a, 1);
        host.queueItem(b, 3);
        host.queueItem(a, 9);
        CHECK_EQ(host.queueCount(), 2, "two queued, not one past the end");
        CHECK_STR(pumped(host), "queue queue", "each heard");

        const QueueSnapshotPtr saved = host.saveQueue();
        host.executeDefaultAction(a, 4);
        CHECK_EQ(host.queueCount(), 2, "the flush comes a hop later");
        CHECK(host.defaultActions.size() == 1 && host.defaultActions[0].first == a && host.defaultActions[0].second == 4,
              "the default action recorded");
        host.post([saved] { saved->replay(); });
        CHECK_STR(pumped(host), "queue queue queue", "flushed, then both replayed");
        CHECK_EQ(host.queueCount(), 2, "both back");
        CHECK(host.queueEntries()[0].playlist == 0 && host.queueEntries()[0].item == 1 &&
                  host.queueEntries()[1].playlist == 1 && host.queueEntries()[1].item == 3,
              "at their saved places");

        const QueueSnapshotPtr again = host.saveQueue();
        host.executeDefaultAction(a, 0);
        again->replay();
        pumped(host);
        CHECK_EQ(host.queueCount(), 0, "a replay that doesn't wait the hop is flushed away");

        host.executeDefaultAction(a, 5);
        host.executeDefaultAction(b, 0);
        host.removePlaylist(b);
        host.executeDefaultAction(b, 0);
        CHECK_EQ(host.defaultActions.size(), 3, "past the end or gone: not recorded");
        host.togglePlayPause();
        host.togglePlayPause();
        CHECK_EQ(host.playPauseToggles, 2, "play/pause recorded");
        CHECK_STR(host.callLog(),
                  "queueItem A 1; queueItem B 3; queueItem A 9; saveQueue n=2; executeDefaultAction A 4; "
                  "queueItem A 1; queueItem B 3; saveQueue n=2; executeDefaultAction A 0; queueItem A 1; queueItem B 3; "
                  "executeDefaultAction A 5; executeDefaultAction B 0; executeDefaultAction ? 0; togglePlayPause; "
                  "togglePlayPause",
                  "the replay's adds logged as queueItem");
    }

    {
        g_context = "queue replay";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(5, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(2, 1, "u"));
        host.queueItem(a, 1);
        host.queueItem(a, 4);
        host.queueItem(a, 2);
        host.queueItem(b, 0);
        const QueueSnapshotPtr saved = host.saveQueue();
        host.executeDefaultAction(a, 0);
        pumped(host);
        CHECK_EQ(host.queueCount(), 0, "flushed");
        host.removeTracks(a, 4, 5);
        host.moveTracks(a, 2, 3, 3);
        host.removePlaylist(b);
        host.calls.clear();
        saved->replay();
        CHECK_STR(host.callLog(), "queueItem A 1; queueTrack file://t4; queueTrack file://t2; queueTrack file://u0",
                  "at the place where the track still is; by track where the item went, another track is there, or "
                  "the playlist went");
        CHECK_EQ(host.queueCount(), 4, "all four back");
        CHECK(host.queueEntries()[1].playlist == SIZE_MAX && host.queueEntries()[1].track.path == "file://t4",
              "the track alone");
    }

    {
        g_context = "queue replay quirk";
        FakePlaylistHost host;
        const PlaylistRef x = host.createPlaylist("X", fakeAlbumTracks(3, 1, "t"));
        const PlaylistRef y = host.createPlaylist("Y", fakeAlbumTracks(3, 1, "t"));
        host.queueItem(x, 2);
        const QueueSnapshotPtr saved = host.saveQueue();
        host.executeDefaultAction(x, 0);
        pumped(host);
        host.movePlaylist(y, 0);
        host.calls.clear();
        saved->replay();
        CHECK_STR(host.callLog(), "queueItem Y 2",
                  "the same track at the same place in the playlist that took the number passes for the saved place");
    }

    {
        // completeImport is the fake's copy of the sequence PlaylistImport.mm's on_completion runs, kept to it by hand
        // (FakePlaylistHost.h says why it isn't shared): these checks hold that copy to the rule, with the product's
        // own planImportInsert inside it. on_completion itself runs in no suite.
        g_context = "imports";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(3, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(2, 1, "u"));
        host.setSelection(a, {{0, 1}});
        host.setFocusItem(a, 0);
        host.importURLs(a, std::nullopt, {"file:///x/1.flac", "file:///x/2.flac"}, true);
        host.importPaths(a, 1, {"file://p0"});
        host.importPaths(a, 1, {});
        CHECK_EQ(host.pendingImports.size(), 2, "two waiting; nothing to read waits for nothing");
        CHECK(host.pendingImports[0].urls && host.pendingImports[0].keepOrder && !host.pendingImports[0].at &&
                  host.pendingImports[0].items.size() == 2,
              "as given");
        CHECK_EQ(host.itemCount(a), 3, "nothing in yet");

        host.calls.clear();
        host.logLockReads = true;
        host.completeImport(1, fakeAlbumTracks(1, 1, "p"));
        host.logLockReads = false;
        CHECK_STR(listed(host, a), "t0 p0 t1 t2", "in at its place");
        CHECK_STR(fakeRunsText(host.selection(a)), "[1,2)", "only the new tracks selected");
        CHECK(host.focusItem(a) == std::optional<size_t>(1), "focus on the first inserted");
        CHECK_STR(host.callLog(),
                  "importDone A n=1; lockMask A -> 0; undoBackup A; setSelection A none; "
                  "insertTracks A at=1 n=1 select=1 -> 1; setFocusItem A 1",
                  "the fake's copy of PlaylistImport.mm's completion: the lock read before any write");

        host.calls.clear();
        host.completeImport(0, fakeAlbumTracks(2, 1, "x"));
        CHECK_STR(listed(host, a), "t0 p0 t1 t2 x0 x1", "appended");
        CHECK_STR(fakeRunsText(host.selection(a)), "[4,6)", "the new ones selected");
        CHECK(host.focusItem(a) == std::optional<size_t>(4), "an appended import focuses the first it added (D57)");
        CHECK_STR(host.callLog(),
                  "importDone A n=2; undoBackup A; setSelection A none; insertTracks A at=4 n=2 select=1 -> 4; "
                  "setFocusItem A 4",
                  "the end as it is at completion, written as a place");

        host.importPaths(b, std::nullopt, {"file://q0"});
        host.removePlaylist(b);
        host.completeImport(0, fakeAlbumTracks(1, 1, "q"));
        CHECK_EQ(host.importDropped, 1, "its playlist gone by the end: dropped");
        host.importURLs(b, std::nullopt, {"file:///y"}, false);
        CHECK(host.pendingImports.empty(), "nothing waits for a playlist already gone");

        // The lock is read again when the read is done: a lock that came while it ran refuses with nothing written.
        host.importPaths(a, 0, {"file://r0"});
        host.setLockMask(a, maskOf(LockFilter::Add));
        const size_t undoBefore = host.undoDepth(a);
        host.calls.clear();
        host.completeImport(0, fakeAlbumTracks(1, 1, "r"));
        CHECK_STR(host.callLog(), "importDone A n=1", "an add lock at completion: no undo point, no write");
        CHECK_EQ(host.importRefused, 1, "counted as refused");
        CHECK_EQ(host.itemCount(a), 6, "nothing went in");
        CHECK_EQ(host.undoDepth(a), undoBefore, "no undo point");
        CHECK_STR(fakeRunsText(host.selection(a)), "[4,6)", "the selection kept");
        CHECK(host.focusItem(a) == std::optional<size_t>(4), "focus kept");

        // Remove and reorder locks don't stop an add.
        host.setLockMask(a, maskOf(LockFilter::Remove) | maskOf(LockFilter::Reorder));
        host.importPaths(a, 1, {"file://s0"});
        host.completeImport(0, fakeAlbumTracks(1, 1, "s"));
        CHECK_STR(listed(host, a), "t0 s0 p0 t1 t2 x0 x1", "in under a remove and reorder lock");
        host.setLockMask(a, 0);

        // A place past the end by completion: the end, focused.
        host.importPaths(a, 6, {"file://e0"});
        host.removeTracks(a, 2, 7);
        CHECK_STR(listed(host, a), "t0 s0", "tracks went while it read");
        host.calls.clear();
        host.completeImport(0, fakeAlbumTracks(1, 1, "e"));
        CHECK_STR(listed(host, a), "t0 s0 e0", "at the end as it is now");
        CHECK(host.focusItem(a) == std::optional<size_t>(2), "focus on it");
        CHECK_STR(host.callLog(),
                  "importDone A n=1; undoBackup A; setSelection A none; insertTracks A at=2 n=1 select=1 -> 2; "
                  "setFocusItem A 2",
                  "clamped to the count at completion");

        // An append stays an append when tracks came while it read.
        host.importURLs(a, std::nullopt, {"file:///v"}, false);
        host.insertTracks(a, 3, fakeAlbumTracks(2, 1, "w"));
        host.completeImport(0, fakeAlbumTracks(1, 1, "v"));
        CHECK_STR(listed(host, a), "t0 s0 e0 w0 w1 v0", "after what came meanwhile");
        CHECK(host.focusItem(a) == std::optional<size_t>(5), "focus on it");

        // A place still inside the list isn't moved for edits above it while it read (a known gap, BACKLOG).
        host.importPaths(a, 2, {"file://y0"});
        host.insertTracks(a, 0, fakeAlbumTracks(1, 1, "z"));
        host.completeImport(0, fakeAlbumTracks(1, 1, "y"));
        CHECK_STR(listed(host, a), "z0 t0 y0 s0 e0 w0 w1 v0", "at the number given at the drop");

        // An insert that fails for another reason: the undo point and the cleared selection stay, no focus is set.
        host.importPaths(a, 1, {"file://f0"});
        host.setFocusItem(a, 3);
        host.failInserts = true;
        host.calls.clear();
        host.completeImport(0, fakeAlbumTracks(1, 1, "f"));
        host.failInserts = false;
        CHECK_STR(host.callLog(),
                  "importDone A n=1; undoBackup A; setSelection A none; insertTracks A at=1 n=1 select=1 -> failed",
                  "nothing to focus");
        CHECK(host.focusItem(a) == std::optional<size_t>(3), "focus untouched");
        CHECK_EQ(host.itemCount(a), 8, "nothing went in");
    }

    {
        g_context = "call log";
        FakePlaylistHost host;
        const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(4, 1, "t"));
        const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(2, 1, "u"));
        host.activate(a);
        // A cross-playlist Move as the controller makes it today, read-backs left out.
        const TrackListPtr dragged = host.tracksAt(b, {0, 1});
        host.undoBackup(a);
        host.setSelection(a, {});
        const std::optional<size_t> first = host.insertTracks(a, 2, *dragged, true);
        host.setFocusItem(a, first.value_or(SIZE_MAX));
        host.undoBackup(b);
        host.removeItems(b, {{0, 2}});
        host.togglePlayPause();
        CHECK_STR(host.callLog(),
                  "undoBackup A; setSelection A none; insertTracks A at=2 n=2 select=1 -> 2; setFocusItem A 2; "
                  "undoBackup B; removeItems B [0,2); togglePlayPause",
                  "every write in order, with its playlist and outcome");
        CHECK(host.calls[0].ref == std::optional<PlaylistRef>(a) && !host.calls.back().ref.has_value(),
              "by ref too, none for what names no playlist");
        host.renamePlaylist(a, "Renamed");
        host.undoRestore(a);
        CHECK_STR(host.calls.back().playlist, "Renamed", "named as it was at the call");
        CHECK_STR(listed(host, a), "t0 t1 t2 t3", "and the undo took the drop back");
    }

    }
    TEST_MAIN_END();
}
