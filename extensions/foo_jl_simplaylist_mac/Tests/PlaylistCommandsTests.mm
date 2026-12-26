//
//  PlaylistCommandsTests.mm
//  foo_simplaylist_mac
//
//  PlaylistCommands is core/simplaylist/PanelCommands.h with Foundation's types, whose rules
//  core/simplaylist/tests/PanelCommandsTests.cpp holds. Here, each command once through its selector against
//  FakePlaylistHost.h, and what only this class does: the main queue as the hop, a nil target, the objects for a press
//  and a capture, the view's live index set at a removal, the results' numbers, and what a string or a URL is as UTF-8.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit

#import <Foundation/Foundation.h>
#import "../src/Core/PlaylistCommands.h"
#import "Bridge.h"
#include "simplaylist/tests/FakePlaylistHost.h"
#import "TestHarness.h"

#include <memory>
#include <optional>
#include <string>
#include <vector>

using namespace simplaylist;
using namespace simplaylist_test;

namespace {

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

void pump(FakePlaylistHost &host) {
    host.pump([](FakeEvent) {});
}

// A host with playlist A, ten tracks, active and on screen, its call log empty.
struct Rig {
    std::shared_ptr<FakePlaylistHost> host = std::make_shared<FakePlaylistHost>();
    std::shared_ptr<std::optional<PlaylistRef>> showing = std::make_shared<std::optional<PlaylistRef>>();
    std::shared_ptr<std::vector<std::string>> logged = std::make_shared<std::vector<std::string>>();
    PlaylistRef a;
    PlaylistCommands *commands = nil;

    Rig() {
        a = host->createPlaylist("A", fakeAlbumTracks(10, 5, "a"));
        host->activate(a);
        pump(*host);
        *showing = a;
        commands = make(false);
        host->calls.clear();
    }

    PlaylistCommands *make(bool bound) const {
        const auto shown = showing;
        const auto fake = host;
        const auto lines = logged;
        std::optional<PlaylistRef> (^playlist)(void) = ^std::optional<PlaylistRef> {
            return *shown;
        };
        std::optional<PlaylistRef> (^target)(void) = nil;
        if (bound) target = playlist;
        return [[PlaylistCommands alloc] initWithHost:host
            playlist:playlist
            target:target
            hop:^(dispatch_block_t block) {
                fake->post([block] { block(); });
            }
            log:^(NSString *line) {
                lines->push_back(line.UTF8String);
            }];
    }
    // The calls since the last time.
    std::string calls() const {
        const std::string log = host->callLog();
        host->calls.clear();
        return log;
    }
};

NSIndexSet *range(NSUInteger start, NSUInteger length) {
    return [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(start, length)];
}

}  // namespace

int main(void) {
    @autoreleasepool {

    {
        g_context = "the hop defaults to the main queue";
        Rig rig;
        const auto showing = rig.showing;
        PlaylistCommands *commands = [[PlaylistCommands alloc] initWithHost:rig.host
            playlist:^std::optional<PlaylistRef> {
                return *showing;
            }
            hop:nil
            log:nil];
        [commands pushSelection:range(1, 1) focusAfterHop:^NSInteger { return -1; }];
        CHECK_STR(rig.host->callLog(), "", "nothing before the hop");
        for (int turn = 0; turn < 100 && rig.host->calls.empty(); turn++) {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
        }
        CHECK_STR(rig.host->callLog(), "setSelection A [1,2)", "pushed from the main queue");
    }

    {
        g_context = "the push copies its indices, and the focus comes back as an echo";
        [PlaylistCommands forgetPushedFocus];
        Rig rig;
        NSMutableIndexSet *live = [range(1, 2) mutableCopy];
        __block NSInteger focus = 1;
        [rig.commands pushSelection:live focusAfterHop:^NSInteger { return focus; }];
        [live addIndex:8];
        focus = 2;
        pump(*rig.host);
        CHECK_STR(rig.calls(), "setFocusItem A 2; setSelection A [1,3)", "what was given, with the focus after the hop");
        CHECK([rig.commands focusEchoFor:2] == FocusEchoAction::Ignore, "its own push");
        CHECK([rig.make(false) focusEchoFor:2 inPlaylist:rig.a] == FocusEchoAction::Set, "another panel's");
        jl::simplaylist::PanelCommands::forgetPushedFocusIn(rig.a);
        CHECK([rig.commands focusEchoFor:2] == FocusEchoAction::SetAndScroll, "forgotten");
    }

    {
        g_context = "commands gone before the hop";
        Rig rig;
        __weak PlaylistCommands *weakCommands = nil;
        __weak id weakBlock = nil;
        @autoreleasepool {
            PlaylistCommands *commands = rig.make(false);
            weakCommands = commands;
            NSObject *held = [[NSObject alloc] init];
            weakBlock = held;
            [commands pushSelection:range(2, 1) focusAfterHop:^NSInteger { return held ? 2 : 3; }];
            commands = nil;
        }
        CHECK(weakCommands == nil, "released: the hop doesn't hold them");
        pump(*rig.host);
        CHECK_STR(rig.calls(), "", "and does nothing");
        CHECK(weakBlock == nil, "its block goes with it");
    }

    {
        g_context = "press";
        Rig rig;
        const id pressed = [rig.commands pressedTrackAt:2];
        const id again = [rig.commands pressedTrackAt:2];
        CHECK(pressed != nil && pressed != again, "an object a press");
        CHECK([pressed isEqual:again] && [pressed isEqual:pressed], "the same track there: equal");
        CHECK([pressed hash] == [again hash], "and the same hash");
        CHECK(![pressed isEqual:[rig.commands pressedTrackAt:3]], "another track: not equal");
        CHECK(![pressed isEqual:nil] && ![pressed isEqual:@"track"], "nor anything else");
        CHECK([rig.commands pressedTrackAt:-1] == nil, "none there: nil");
    }

    {
        g_context = "the gate, the host's selection and focus, undo and redo";
        Rig rig;
        CHECK([rig.commands gatedPlaylist] == std::optional<PlaylistRef>(rig.a), "the gate");
        rig.host->setSelection(rig.a, {{1, 3}, {5, 6}});
        rig.host->setFocusItem(rig.a, 5);
        std::optional<jl::IndexSet> selection = rig.commands.core.hostSelection();
        NSMutableIndexSet *expected = [range(1, 2) mutableCopy];
        [expected addIndex:5];
        CHECK(selection && [jl::ns(*selection) isEqualToIndexSet:expected], "the host's selection");
        selection->add({7, 8});
        CHECK([jl::ns(*rig.commands.core.hostSelection()) isEqualToIndexSet:expected], "a new set each time");
        CHECK_EQ(rig.commands.core.hostFocus(), 5, "its focus");
        rig.host->undoBackup(rig.a);
        rig.calls();
        [rig.commands undoPanelPlaylist];
        CHECK_EQ(rig.host->redoDepth(rig.a), 1, "undone");
        [rig.commands redoPanelPlaylist];
        CHECK_EQ(rig.host->redoDepth(rig.a), 0, "and redone");
        rig.host->activate(std::nullopt);
        CHECK(!rig.commands.core.hostSelection(), "nothing active: none");
        CHECK_EQ(rig.commands.core.hostFocus(), -1, "and no focus");
        CHECK([rig.commands dragIndicesNameActivePlaylist], "a nil target: today's payload whatever is active");
        CHECK(![rig.make(true) dragIndicesNameActivePlaylist], "a target: only while it's the active one");
    }

    {
        g_context = "play, queue and show";
        Rig rig;
        [rig.commands activateIndex:3 preserveQueue:NO];
        CHECK_STR(rig.calls(), "executeDefaultAction A 3", "a double click");
        [rig.commands playPauseWithFocus:-1 selection:nil preserveQueue:NO];
        CHECK_STR(rig.calls(), "togglePlayPause", "Space");
        [rig.commands queueIndices:range(8, 5)];
        CHECK_STR(rig.calls(), "queueItem A 8; queueItem A 9", "Q, past the end left out");
        CHECK(![rig.commands mayShowInBrowser] && ![rig.commands showsBrowser] && ![rig.commands showIndices:nil],
              "Browsing off: no Browser");
    }

    {
        g_context = "remove reads the live set again after the commit";
        Rig rig;
        NSMutableIndexSet *live = [range(3, 1) mutableCopy];
        [live addIndex:20];
        const auto showing = rig.showing;
        __block int gates = 0;
        PlaylistCommands *commands = [[PlaylistCommands alloc] initWithHost:rig.host
            playlist:^std::optional<PlaylistRef> {
                if (++gates == 2) [live removeIndex:20];  // the gate after the commit
                return *showing;
            }
            hop:nil
            log:nil];
        [commands removeIndices:live];
        CHECK_STR(rig.calls(),
                  "setSelection A [3,4); undoBackup A; removeItems A [3,4); setFocusItem A 3; setSelection A [3,4)",
                  "the track after the removed one, not the list's last");
        [commands removeIndices:nil];
        CHECK_STR(rig.calls(), "", "nil: nothing");
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Remove);
        [rig.commands removeIndices:range(0, 1)];
        CHECK(rig.logged->size() == 1 &&
                  rig.logged->front() == "[SimPlaylist] Cannot remove items - playlist is locked", "a line to the log");
    }

    {
        g_context = "sorts";
        Rig rig;
        CHECK_EQ([rig.commands sortMenu], PlaylistSortMenuEnabled, "the submenu's state");
        CHECK([rig.commands columnSortState] == ColumnSortState::Enabled, "the header's");
        [rig.commands sortPattern:@"%title%" selectionOnly:NO];
        CHECK(rig.calls().find("%title%") != std::string::npos, "by a pattern");
        [rig.commands sortPattern:@"" selectionOnly:NO];
        CHECK_STR(rig.calls(), "undoBackup A", "an empty one: the undo point alone");
        [rig.commands sortPattern:nil selectionOnly:YES];
        const std::string shuffled = rig.calls();
        CHECK(shuffled.find("sortByFormat") != std::string::npos, "nil shuffles");
        const unichar lone = 0xD800;
        [rig.commands sortPattern:[NSString stringWithCharacters:&lone length:1] selectionOnly:YES];
        CHECK_STR(rig.calls(), shuffled, "and so does a string with no UTF-8 form");
        [rig.commands reverseSelectionOnly:NO];
        CHECK(rig.calls().find("reorderItems A 9 8 7 6 5 4 3 2 1 0") != std::string::npos, "reversed");

        __block std::vector<ColumnSortResult> results;
        __block int armed = 0;
        void (^record)(ColumnSortResult) = ^(ColumnSortResult result) {
            results.push_back(result);
        };
        [rig.commands sortPanelPlaylistByPattern:@"%path%"
                                      descending:YES
                                     willReorder:^{
                                         armed++;
                                     }
                                      completion:record];
        CHECK([rig.commands columnSortRunning], "a header's sort is out");
        [rig.commands cancelColumnSort];
        CHECK(![rig.commands columnSortRunning], "and cancelled");
        rig.host->completeSorts();
        [rig.commands sortPanelPlaylistByPattern:@"%path%" descending:NO completion:record];
        rig.host->completeSorts();
        [rig.commands sortPanelPlaylistByPattern:@"%path%" descending:NO completion:nil];
        rig.host->completeSorts();
        CHECK(results == (std::vector<ColumnSortResult>{ColumnSortResultCancelled, ColumnSortResultSorted}),
              "each answer by its number");
        CHECK_EQ(armed, 0, "nothing reordered for the cancelled one");
    }

    {
        g_context = "a drag's capture and its drop";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:range(1, 2)];
        CHECK(capture != nil && capture.capture.indices == (std::vector<size_t>{1, 2}), "the capture");
        CHECK([rig.commands captureIndices:range(10, 2)] == nil, "nothing in range: nil");
        [rig.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK_STR(rig.calls(), "undoBackup A; reorderItems A 1 2 0 3 4 5 6 7 8 9; setFocusItem A 0; setSelection A [0,2)",
                  "a Move inside the playlist");
    }

    {
        g_context = "drops from elsewhere";
        Rig rig;
        const unichar lone = 0xD800;
        NSString *broken = [NSString stringWithCharacters:&lone length:1];
        [rig.commands insertPaths:@[@"file:///m/a.flac", broken, @"file:///m/b.flac"] atInsertionIndex:-1];
        CHECK_STR(rig.calls(), "importPaths A at=end n=2", "paths, one with no UTF-8 form left out");
        [rig.commands insertPaths:@[] atInsertionIndex:0];
        CHECK_STR(rig.calls(), "", "none: nothing");
        [rig.commands insertLocations:@[@"file://x0", broken, @"file://x1"] subsongs:@[@0, @1, @2] atInsertionIndex:2];
        CHECK_STR(rig.calls(), "undoBackup A; setSelection A none; insertTracks A at=2 n=2 select=1 -> 2; setFocusItem A 2",
                  "locations, likewise");
        const auto list = rig.host->fakeSnapshot(rig.a);
        CHECK(list && list->handles()[3].path == "file://x1" && list->handles()[3].subsong == 2,
              "each still with its own subsong");
        [rig.commands insertLocations:@[@"file://x0"] subsongs:@[] atInsertionIndex:2];
        CHECK_STR(rig.calls(), "", "counts that differ: nothing");
        [rig.commands importURLs:@[[NSURL fileURLWithPath:@"/Music/An Album/02 Two.flac"],
                                   [NSURL URLWithString:@"/Music/An%20Album/01%20One.flac"]]
                atInsertionIndex:2
                       keepOrder:YES];
        CHECK_STR(rig.calls(), "importURLs A at=2 n=2 keepOrder=1", "URLs");
        CHECK(rig.host->pendingImports.back().items ==
                  (std::vector<std::string>{"file:///Music/An%20Album/02%20Two.flac", "/Music/An%20Album/01%20One.flac"}),
              "each as its absoluteString");
    }

    }
    TEST_MAIN_END();
}
