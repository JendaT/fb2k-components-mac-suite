//
//  PlaylistHostTests.mm
//  foo_simplaylist_mac
//
//  The location hash, and the fake host the viewport tables stand on: if it fired events in the
//  wrong order or kept a number stable, those tables would be proving nothing. Compiled
//  standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/PlaylistDelta.mm src/Core/GroupLayout.mm src/Core/DetectionCore.mm

#import <Foundation/Foundation.h>
#include "FakePlaylistHost.h"
#import "TestHarness.h"

#include <string>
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

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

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
        CHECK(!host.focusItem(a).has_value(), "past the end is gone");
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

    }
    TEST_MAIN_END();
}
