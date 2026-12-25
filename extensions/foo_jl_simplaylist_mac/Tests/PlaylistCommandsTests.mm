//
//  PlaylistCommandsTests.mm
//  foo_simplaylist_mac
//
//  PlaylistCommands against core/simplaylist/tests/FakePlaylistHost.h: the selection push (one hop later, checked again by ref and
//  count, out-of-range indices dropped, focus read after the hop and pushed first), the focus echo shared by every
//  panel with a weak pusher, the press's token compared by track identity, the host's selection and focus read for the
//  view, the gate, and commands gone before their hop; undo and redo on the active playlist with no gate, as the view's
//  Cmd+Z did; the double click (the queue saved and replayed one hop later, with moved and removed entries, and after
//  the commands have gone), the queue, and the remove, each held to the order of its host calls; the context menu's
//  Sort submenu state, and its sort, randomize and reverse under each lock mode, each with exactly one undo point when
//  it runs; a drag's capture and its drop in this process, through M5's rows (identical tracks with the tabs reordered,
//  the source deleted or edited during the drag or inside the insert's callbacks, a lock on either side, an insert that
//  fails, a read-back that misses), each held to the order of its host calls; and the drops from elsewhere (foobar2000
//  paths, locations and URLs): the gate and the add lock read when the drop lands, a negative index as the end
//  (nullopt), keepOrder passed through, the URLs as their absoluteString, the locations inserted as they are. Each case
//  is today's behaviour, moved from the controller, the menu or the view, quirks included. Then a bound panel's
//  commands (p7-design 3.3, D206): the gate, the push, the host's selection and focus, undo and redo by the target
//  while another playlist is active, the focus echo one push a playlist (D208), and a nil target doing what the
//  commands with none do. And W5's: whether a drag's payload carries its indices (D220), the drops into a bound panel
//  whose playlist isn't active, and a Move between two bound panels (M5's rows). And W15's, with Browsing on: a Play in
//  the router's Browser is its fork, never the default action, with the queue's replay still after it, whichever panel
//  shows the Browser (D216); Space there when stopped plays the focus, the first selected or the first track, and
//  toggles otherwise (D222); Q in Browser and Now Playing queues by handle, elsewhere by position (D223); and with
//  Browsing off every call as today, whatever roles the host would give. And W16's Show in Browser: the selection, past
//  the end left out, in one host call from any playlist but the Browser (K15), only past the gate, the active playlist
//  and the source's selection and undo as they were (K12), a refusal the router's, and nothing at all in mode 0.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "../src/Core/PlaylistCommands.h"
#include "simplaylist/tests/FakePlaylistHost.h"
#import "TestHarness.h"

#include <cstdlib>
#include <cstring>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

using namespace simplaylist;
using namespace simplaylist_test;

// objc_constructInstance and objc_destructInstance under other names: the runtime's own functions, which ARC won't let
// a call name.
extern "C" void *splConstructInstance(Class cls, void *bytes) __asm__("_objc_constructInstance");
extern "C" void *splDestructInstance(void *object) __asm__("_objc_destructInstance");

// Commands whose memory outlives them, so the next can be built at a released one's address: a freed address isn't
// handed back within a test, as ASan's quarantine holds it. Released, one is torn down as NSObject's dealloc tears an
// object down, its ivars and the weak references to it, but its memory isn't freed (reusableClass).
@interface ReusableCommands : PlaylistCommands
@end

@implementation ReusableCommands
@end

namespace {

void reusableDealloc(__unsafe_unretained id object, SEL) {
    splDestructInstance((__bridge void *)object);
}

// ReusableCommands, with its dealloc.
Class reusableClass() {
    static const bool added = class_addMethod([ReusableCommands class], sel_registerName("dealloc"),
                                              (IMP)reusableDealloc, "v@:");
    (void)added;
    return [ReusableCommands class];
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

// What a panel's controller would give its commands: the playlist its session shows, and the view's focus, which the
// push reads after its hop. A bound panel's target too.
struct PanelState {
    std::optional<PlaylistRef> showing;
    std::optional<PlaylistRef> target;
    NSInteger viewFocus = -1;
    int focusReads = 0;
    std::vector<std::string> logged;
};

// Commands over the host, hopping through its post(), as dispatch_async to main, from what an alloc gave.
PlaylistCommands *commandsFrom(PlaylistCommands *allocated, const std::shared_ptr<FakePlaylistHost> &host,
                               const std::shared_ptr<PanelState> &state) {
    return [allocated initWithHost:host
        playlist:^std::optional<PlaylistRef> {
            return state->showing;
        }
        hop:^(dispatch_block_t block) {
            host->post([block] { block(); });
        }
        log:^(NSString *line) {
            state->logged.push_back(line.UTF8String);
        }];
}

PlaylistCommands *makeCommands(const std::shared_ptr<FakePlaylistHost> &host, const std::shared_ptr<PanelState> &state) {
    return commandsFrom([PlaylistCommands alloc], host, state);
}

// A bound panel's commands: its playlist is state's target, whichever one is active (D206). withTarget false gives the
// target initializer a nil target, which is the active playlist's commands.
PlaylistCommands *makeTargetCommands(const std::shared_ptr<FakePlaylistHost> &host,
                                     const std::shared_ptr<PanelState> &state, bool withTarget = true) {
    std::optional<PlaylistRef> (^target)(void) = nil;
    if (withTarget) {
        target = ^std::optional<PlaylistRef> {
            return state->target;
        };
    }
    return [[PlaylistCommands alloc] initWithHost:host
        playlist:^std::optional<PlaylistRef> {
            return state->showing;
        }
        target:target
        hop:^(dispatch_block_t block) {
            host->post([block] { block(); });
        }
        log:^(NSString *line) {
            state->logged.push_back(line.UTF8String);
        }];
}

// ReusableCommands built in the memory a released one left at bytes: zero-filled first, as objc_constructInstance asks.
PlaylistCommands *commandsAt(void *bytes, const std::shared_ptr<FakePlaylistHost> &host,
                             const std::shared_ptr<PanelState> &state) {
    const Class cls = reusableClass();
    memset(bytes, 0, class_getInstanceSize(cls));
    return commandsFrom((__bridge_transfer PlaylistCommands *)splConstructInstance(cls, bytes), host, state);
}

// The view's focus, as the controller's block reads it after the hop.
NSInteger (^focusOf(const std::shared_ptr<PanelState> &state))(void) {
    return ^NSInteger {
        state->focusReads++;
        return state->viewFocus;
    };
}

// Delivers what's queued and runs what's posted. The events' names, in order.
std::string pumped(FakePlaylistHost &host) {
    std::string out;
    host.pump([&](FakeEvent event) {
        if (!out.empty()) out += " ";
        out += fakeEventName(event);
    });
    return out;
}

NSIndexSet *indicesOf(std::initializer_list<NSUInteger> indices) {
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    for (NSUInteger index : indices) [set addIndex:index];
    return set;
}

std::string runsOf(NSIndexSet *set) {
    if (!set) return "nil";
    __block std::vector<IndexRange> runs;
    [set enumerateRangesUsingBlock:^(NSRange range, BOOL *) {
        runs.push_back({range.location, NSMaxRange(range)});
    }];
    return fakeRunsText(runs);
}

// A playlist's tracks by name, in order: "a0 a1 ...".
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

// Sorting by "%title%" puts a playlist of up to ten tracks backwards: the last first. Any other pattern sorts by path.
void titlesBackwards(FakePlaylistHost &host) {
    host.sortKey = [](const FakeTrack &track, const std::string &pattern) {
        if (pattern != "%title%") return track.path;
        std::string key = track.path;
        for (char &c : key) {
            if (c >= '0' && c <= '9') c = (char)('9' - (c - '0'));
        }
        return key;
    };
}

// A playlist's tracks with their subsongs, from first on, count of them: "x0#0 x1#2 ...".
std::string listedWithSubsongs(FakePlaylistHost &host, const PlaylistRef &ref, size_t first, size_t count) {
    std::string out;
    const auto list = host.fakeSnapshot(ref);
    for (size_t i = first; list && i < first + count && i < list->count(); i++) {
        if (!out.empty()) out += " ";
        out += list->handles()[i].path + "#" + std::to_string(list->handles()[i].subsong);
    }
    return out;
}

// What a waiting import was given, in order: "a | b | c".
std::string importItems(const FakeImport &import) {
    std::string out;
    for (const std::string &item : import.items) {
        if (!out.empty()) out += " | ";
        out += item;
    }
    return out;
}

// A drag's capture: its playlist, its indices and its tracks by name, "A at 2 3: a2 a3", or "nil".
std::string captureText(FakePlaylistHost &host, SimPlaylistDragCapture *capture) {
    if (!capture) return "nil";
    const DragCapture &taken = capture.capture;
    std::string out = taken.source ? host.nameOf(*taken.source) : std::string("none");
    out += " at";
    for (size_t index : taken.indices) out += " " + std::to_string(index);
    out += ":";
    if (taken.tracks) {
        for (const FakeTrack &track : dynamic_cast<const FakeTrackList &>(*taken.tracks).handles()) {
            out += " " + (track.path.rfind("file://", 0) == 0 ? track.path.substr(7) : track.path);
        }
    }
    return out;
}

const char *actionName(FocusEchoAction action) {
    switch (action) {
        case FocusEchoAction::Ignore: return "ignore";
        case FocusEchoAction::Set: return "set";
        case FocusEchoAction::SetAndScroll: return "scroll";
    }
    return "?";
}

// A host with playlists A (10 tracks) and B (6), A active and shown, its events delivered and its call log empty.
struct Rig {
    std::shared_ptr<FakePlaylistHost> host = std::make_shared<FakePlaylistHost>();
    std::shared_ptr<PanelState> state = std::make_shared<PanelState>();
    PlaylistRef a;
    PlaylistRef b;
    PlaylistCommands *commands = nil;

    Rig() {
        a = host->createPlaylist("A", fakeAlbumTracks(10, 5, "a"));
        b = host->createPlaylist("B", fakeAlbumTracks(6, 3, "b"));
        host->activate(a);
        pumped(*host);
        state->showing = a;
        commands = makeCommands(host, state);
        host->calls.clear();
    }
};

// The panel on screen moves to this playlist, made active, its events delivered and the call log emptied: where a
// drop that crosses playlists lands.
void showActive(Rig &rig, const PlaylistRef &ref) {
    rig.host->activate(ref);
    pumped(*rig.host);
    rig.state->showing = ref;
    rig.host->calls.clear();
}

}  // namespace

int main(void) {
    @autoreleasepool {

    {
        g_context = "gate";
        Rig rig;
        CHECK([rig.commands gatedPlaylist] == std::optional<PlaylistRef>(rig.a), "the playlist on screen, while active");
        rig.host->activate(rig.b);
        CHECK(![rig.commands gatedPlaylist], "the panel trails the active playlist: none");
        rig.state->showing = rig.b;
        CHECK([rig.commands gatedPlaylist] == std::optional<PlaylistRef>(rig.b), "caught up");
        rig.state->showing = std::nullopt;
        CHECK(![rig.commands gatedPlaylist], "nothing on screen: none");
        rig.state->showing = rig.b;
        rig.host->activate(std::nullopt);
        CHECK(![rig.commands gatedPlaylist], "nothing active: none");
    }

    {
        g_context = "push lands one hop later";
        Rig rig;
        [rig.commands pushSelection:indicesOf({2, 3, 4, 7}) focusAfterHop:focusOf(rig.state)];
        CHECK_STR(rig.host->callLog(), "", "nothing before the hop");
        CHECK_EQ(rig.state->focusReads, 0, "focus not read yet");
        CHECK(rig.host->hasPendingEvents(), "the hop is queued");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setSelection A [2,5) [7,8)", "the whole mask, as runs, after the hop");
        CHECK_STR(fakeRunsText(rig.host->selection(rig.a)), "[2,5) [7,8)", "the host's selection");
        CHECK_EQ(rig.state->focusReads, 1, "focus read once, after the hop");
        CHECK(!rig.host->focusItem(rig.a).has_value(), "no focus in the view: none pushed");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "push copies its indices";
        Rig rig;
        NSMutableIndexSet *live = [indicesOf({1, 2}) mutableCopy];
        [rig.commands pushSelection:live focusAfterHop:focusOf(rig.state)];
        [live addIndex:8];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setSelection A [1,3)", "what was given at the push");
    }

    {
        g_context = "push with focus";
        Rig rig;
        rig.state->viewFocus = 3;
        [rig.commands pushSelection:indicesOf({3}) focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setFocusItem A 3; setSelection A [3,4)", "focus first, then the selection");
        CHECK(rig.host->focusItem(rig.a) == std::optional<size_t>(3), "the host's focus");

        rig.host->calls.clear();
        [rig.commands pushSelection:indicesOf({3, 4}) focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setSelection A [3,5)", "the host's focus already: not pushed again");

        rig.host->calls.clear();
        rig.state->viewFocus = 10;
        [rig.commands pushSelection:indicesOf({9}) focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setSelection A [9,10)", "a focus past the end: not pushed");
        CHECK(rig.host->focusItem(rig.a) == std::optional<size_t>(3), "the host's focus stays");
    }

    {
        g_context = "focus read after the hop";
        Rig rig;
        rig.state->viewFocus = 2;
        [rig.commands pushSelection:indicesOf({2}) focusAfterHop:focusOf(rig.state)];
        // Cmd+click notifies, then sets focus.
        rig.state->viewFocus = 6;
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setFocusItem A 6; setSelection A [2,3)", "the focus the view has by the hop");
    }

    {
        g_context = "a switch in between: no push";
        Rig rig;
        [rig.commands pushSelection:indicesOf({1}) focusAfterHop:focusOf(rig.state)];
        rig.host->activate(rig.b);
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "", "the panel trails the active playlist by the hop");
        CHECK_EQ(rig.state->focusReads, 0, "focus not read");

        // The panel caught up by the hop: another playlist on screen than the one the indices were for.
        rig.host->activate(rig.a);
        pumped(*rig.host);
        [rig.commands pushSelection:indicesOf({1}) focusAfterHop:focusOf(rig.state)];
        rig.host->activate(rig.b);
        rig.state->showing = rig.b;
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "", "another playlist on screen by the hop");
    }

    {
        g_context = "a count change in between: no push";
        Rig rig;
        [rig.commands pushSelection:indicesOf({1}) focusAfterHop:focusOf(rig.state)];
        rig.host->removeTracks(rig.a, 0, 1);
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "", "a track removed");

        [rig.commands pushSelection:indicesOf({1}) focusAfterHop:focusOf(rig.state)];
        rig.host->insertTracks(rig.a, 0, fakeAlbumTracks(1, 1, "new"));
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "", "a track added");

        [rig.commands pushSelection:indicesOf({1}) focusAfterHop:focusOf(rig.state)];
        rig.host->removePlaylist(rig.a);
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "", "the playlist removed");
    }

    {
        g_context = "a tab move in between: pushed";
        Rig rig;
        [rig.commands pushSelection:indicesOf({4}) focusAfterHop:focusOf(rig.state)];
        rig.host->movePlaylist(rig.a, 1);
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setSelection A [4,5)", "found again by ref");
    }

    {
        // BACKLOG.md, "Found in the phase 4 design read": checked again by count only, so a same-count edit in the
        // hop selects other tracks. Pinned as today.
        g_context = "a same-count edit in between: pushed (quirk)";
        Rig rig;
        const TrackListPtr before = rig.host->snapshot(rig.a);
        [rig.commands pushSelection:indicesOf({0, 1}) focusAfterHop:focusOf(rig.state)];
        rig.host->moveTracks(rig.a, 0, 2, 5);
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setSelection A [0,2)", "the same indices");
        const TrackListPtr after = rig.host->snapshot(rig.a);
        CHECK(after->identity(0) != before->identity(0) && after->identity(1) != before->identity(1),
              "which name other tracks now");
    }

    {
        g_context = "out-of-range indices dropped";
        Rig rig;
        NSMutableIndexSet *picked = [indicesOf({1, 20}) mutableCopy];
        [picked addIndexesInRange:NSMakeRange(8, 5)];
        [rig.commands pushSelection:picked focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setSelection A [1,2) [8,10)", "cut at the end, the rest left out");

        rig.host->calls.clear();
        [rig.commands pushSelection:indicesOf({10, 11}) focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setSelection A none", "all past the end: the selection is cleared");
        CHECK(rig.host->selection(rig.a).empty(), "nothing selected");
    }

    {
        g_context = "an empty playlist: no push";
        Rig rig;
        const PlaylistRef empty = rig.host->createPlaylist("E");
        rig.host->activate(empty);
        rig.state->showing = empty;
        pumped(*rig.host);
        [rig.commands pushSelection:indicesOf({0}) focusAfterHop:focusOf(rig.state)];
        CHECK(!rig.host->hasPendingEvents(), "no hop");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "", "no host call");
    }

    {
        g_context = "a panel trailing the active playlist does nothing";
        Rig rig;
        rig.host->activate(rig.b);
        pumped(*rig.host);
        [rig.commands pushSelection:indicesOf({0}) focusAfterHop:focusOf(rig.state)];
        CHECK(!rig.host->hasPendingEvents(), "no hop");
        CHECK([rig.commands pressedTrackAt:0] == nil, "no press token");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "", "no host call");
        CHECK_EQ(rig.state->focusReads, 0, "focus not read");
    }

    {
        g_context = "commands gone before the hop";
        Rig rig;
        __weak PlaylistCommands *weakCommands = nil;
        @autoreleasepool {
            PlaylistCommands *commands = makeCommands(rig.host, rig.state);
            weakCommands = commands;
            rig.state->viewFocus = 2;
            [commands pushSelection:indicesOf({2}) focusAfterHop:focusOf(rig.state)];
            commands = nil;
        }
        CHECK(weakCommands == nil, "released");
        CHECK(rig.host->hasPendingEvents(), "the hop is still queued");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "", "no host call");
        CHECK_EQ(rig.state->focusReads, 0, "focus not read");
    }

    {
        g_context = "focus echo";
        [PlaylistCommands forgetPushedFocus];
        Rig rig;
        const auto otherState = std::make_shared<PanelState>();
        otherState->showing = rig.a;
        PlaylistCommands *other = makeCommands(rig.host, otherState);

        CHECK_STR(actionName([rig.commands focusEchoFor:-1]), "scroll", "nothing pushed: -1 is a change from outside");

        rig.state->viewFocus = 4;
        [rig.commands pushSelection:indicesOf({4}) focusAfterHop:focusOf(rig.state)];
        // The host's focus callback, heard by every panel in turn.
        std::string echoes;
        rig.host->pump([&](FakeEvent event) {
            if (event != FakeEvent::FocusChanged) return;
            const NSInteger to = (NSInteger)rig.host->focusItem(rig.a).value_or(SIZE_MAX);
            echoes += std::string(actionName([rig.commands focusEchoFor:to])) + " " + actionName([other focusEchoFor:to]);
        });
        CHECK_STR(echoes, "ignore set", "the pusher ignores its own; the other panel takes it, no scroll");
        CHECK_STR(actionName([rig.commands focusEchoFor:4]), "ignore", "and again: an echo doesn't forget the push");

        CHECK_STR(actionName([rig.commands focusEchoFor:7]), "scroll", "another value: from outside, scrolls");
        CHECK_STR(actionName([other focusEchoFor:7]), "scroll", "for the panels after it too");
        CHECK_STR(actionName([rig.commands focusEchoFor:4]), "scroll", "the push is forgotten");

        rig.host->calls.clear();
        rig.state->viewFocus = 5;
        [rig.commands pushSelection:indicesOf({5}) focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setFocusItem A 5; setSelection A [5,6)", "pushed");
        [PlaylistCommands forgetPushedFocus];
        CHECK_STR(actionName([rig.commands focusEchoFor:5]), "scroll", "forgotten: its own push reads as external");

        // The host has 5 already: nothing is pushed, so nothing is remembered.
        [rig.commands pushSelection:indicesOf({5}) focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        CHECK_STR(actionName([other focusEchoFor:5]), "scroll", "no push made: not an echo");
    }

    {
        // The push holds its pusher weakly, so a panel built where a closed pusher was isn't taken for it. The address
        // is reused on purpose: held __unsafe_unretained, the push would still name it, and the new panel would ignore
        // the echo as its own.
        g_context = "focus echo: a weak pusher";
        [PlaylistCommands forgetPushedFocus];
        Rig rig;
        const auto pusherState = std::make_shared<PanelState>();
        pusherState->showing = rig.a;
        pusherState->viewFocus = 3;
        void *address = nullptr;
        __weak PlaylistCommands *weakPusher = nil;
        @autoreleasepool {
            PlaylistCommands *pusher = commandsFrom([reusableClass() alloc], rig.host, pusherState);
            address = (__bridge void *)pusher;
            weakPusher = pusher;
            [pusher pushSelection:indicesOf({3}) focusAfterHop:focusOf(pusherState)];
            pumped(*rig.host);
            CHECK_STR(actionName([pusher focusEchoFor:3]), "ignore", "its own echo, while it's there");
            pusher = nil;
        }
        CHECK(weakPusher == nil, "the pusher's panel closed");

        @autoreleasepool {
            const auto laterState = std::make_shared<PanelState>();
            laterState->showing = rig.a;
            PlaylistCommands *later = commandsAt(address, rig.host, laterState);
            CHECK((__bridge void *)later == address, "a later panel at the closed pusher's address");
            CHECK_STR(actionName([later focusEchoFor:3]), "set",
                      "isn't taken for the pusher: it takes the echo, no scroll");
            later = nil;
        }
        free(address);
        CHECK_STR(actionName([rig.commands focusEchoFor:3]), "set", "nor is any other panel");
    }

    {
        g_context = "press";
        Rig rig;
        const id pressed = [rig.commands pressedTrackAt:2];
        CHECK(pressed != nil, "a token for a track");
        const id again = [rig.commands pressedTrackAt:2];
        CHECK([pressed isEqual:again] && [again isEqual:pressed], "the same track there: equal");
        CHECK([pressed hash] == [again hash], "and the same hash");
        CHECK(![pressed isEqual:[rig.commands pressedTrackAt:3]], "another track: not equal");
        CHECK(![pressed isEqual:nil] && ![pressed isEqual:@"track"], "nor anything else");

        CHECK([rig.commands pressedTrackAt:-1] == nil, "a negative index: none");
        CHECK([rig.commands pressedTrackAt:10] == nil, "past the end: none");

        // a0 a1 a2 a3 a4 -> a3 a4 a0 a1 a2: the pressed track a2 is at 4 now.
        rig.host->moveTracks(rig.a, 0, 3, 2);
        CHECK(![pressed isEqual:[rig.commands pressedTrackAt:2]], "another track at the index now: not equal");
        CHECK([pressed isEqual:[rig.commands pressedTrackAt:4]], "the track where it went: equal, by identity");
    }

    {
        g_context = "press: identity";
        Rig rig;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(4, 4, "s");
        tracks[3] = tracks[0];
        const PlaylistRef same = rig.host->createPlaylist("S", tracks);
        rig.host->activate(same);
        rig.state->showing = same;
        const id first = [rig.commands pressedTrackAt:0];
        const id twin = [rig.commands pressedTrackAt:3];
        const id other = [rig.commands pressedTrackAt:1];
        CHECK([first isEqual:twin], "the same file at two places is one track, as one handle");

        // The same tracks in another playlist: another playlist's press.
        const PlaylistRef copy = rig.host->createPlaylist("C", tracks);
        rig.host->activate(copy);
        rig.state->showing = copy;
        CHECK(![first isEqual:[rig.commands pressedTrackAt:0]], "the same track in another playlist: not equal");

        // The token holds its track: two tokens still compare by their tracks once the playlist has gone, with
        // nothing of the playlist left to read.
        rig.host->removePlaylist(same);
        CHECK(first != twin && [first isEqual:twin] && [twin isEqual:first],
              "the playlist gone: two tokens for one track, still equal");
        CHECK([first hash] == [twin hash], "with one hash");
        CHECK(![first isEqual:other] && ![other isEqual:first], "and a token for another track, still not equal");
        rig.state->showing = same;
        CHECK([rig.commands pressedTrackAt:0] == nil, "a gone playlist on screen: none");
    }

    {
        g_context = "host selection and focus";
        Rig rig;
        rig.host->setSelection(rig.a, {{1, 3}, {5, 6}});
        rig.host->setFocusItem(rig.a, 5);
        rig.host->setSelection(rig.b, {{0, 1}});
        CHECK_STR(runsOf([rig.commands hostSelection]), "[1,3) [5,6)", "the active playlist's, as runs");
        CHECK_EQ([rig.commands hostFocus], 5, "its focus");

        rig.state->showing = rig.b;
        CHECK_STR(runsOf([rig.commands hostSelection]), "[1,3) [5,6)", "the active playlist's, whatever is on screen");

        rig.host->activate(rig.b);
        rig.state->showing = rig.a;
        CHECK_STR(runsOf([rig.commands hostSelection]), "[0,1)", "a panel trailing it reads the active one, as today");
        CHECK_EQ([rig.commands hostFocus], -1, "no focus there: -1");

        rig.host->setSelection(rig.b, {});
        NSMutableIndexSet *none = [rig.commands hostSelection];
        CHECK(none != nil && none.count == 0, "nothing selected: an empty set, not nil");

        NSMutableIndexSet *mine = [rig.commands hostSelection];
        [mine addIndex:2];
        CHECK([rig.commands hostSelection].count == 0, "a new set each time, the caller's to keep");

        rig.host->activate(std::nullopt);
        CHECK([rig.commands hostSelection] == nil, "nothing active: nil, and the view keeps its selection");
        CHECK_EQ([rig.commands hostFocus], -1, "nothing active: -1");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "undo and redo";
        Rig rig;
        rig.host->undoBackup(rig.a);
        rig.host->removeItems(rig.a, {{0, 2}});
        rig.host->calls.clear();
        [rig.commands undoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "undoRestore A", "the active playlist's undo, the one host call");
        CHECK_EQ(rig.host->itemCount(rig.a), 10, "the two back");
        CHECK_EQ(rig.host->redoDepth(rig.a), 1, "and redo there");
        rig.host->calls.clear();
        [rig.commands redoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "redoRestore A", "the active playlist's redo, the one host call");
        CHECK_EQ(rig.host->itemCount(rig.a), 8, "the two gone again");
        CHECK_EQ(rig.host->undoDepth(rig.a), 1, "with the undo point back");

        rig.host->calls.clear();
        [rig.commands redoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "redoRestore A -> none", "nothing to redo: asked, and nothing changes");
        CHECK_EQ(rig.host->itemCount(rig.a), 8, "as it was");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "undo and redo: no gate (quirk)";
        Rig rig;
        rig.host->undoBackup(rig.b);
        rig.host->removeItems(rig.b, {{0, 1}});
        rig.host->undoBackup(rig.a);
        rig.host->removeItems(rig.a, {{0, 1}});
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->calls.clear();
        CHECK(![rig.commands gatedPlaylist], "the panel trails the active playlist: the gate fails");
        [rig.commands undoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "undoRestore B", "the active playlist's undo all the same, not the one on screen");
        CHECK_EQ(rig.host->itemCount(rig.b), 6, "B's track back");
        CHECK_EQ(rig.host->itemCount(rig.a), 9, "A as it was");
        rig.host->calls.clear();
        [rig.commands redoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "redoRestore B", "and its redo");
        CHECK_EQ(rig.host->itemCount(rig.b), 5, "B's track gone again");

        rig.state->showing = std::nullopt;
        rig.host->calls.clear();
        [rig.commands undoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "undoRestore B", "nothing on screen: the active playlist's undo all the same");

        rig.host->activate(std::nullopt);
        rig.host->calls.clear();
        [rig.commands undoPanelPlaylist];
        [rig.commands redoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "", "nothing active: no host call");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "target: the gate";
        Rig rig;
        const auto bound = std::make_shared<PanelState>();
        bound->showing = rig.b;
        bound->target = rig.b;
        PlaylistCommands *commands = makeTargetCommands(rig.host, bound);
        CHECK([commands gatedPlaylist] == std::optional<PlaylistRef>(rig.b), "B on screen and the target, A active: B");
        rig.host->activate(rig.b);
        CHECK([commands gatedPlaylist] == std::optional<PlaylistRef>(rig.b), "B active too: still B");
        rig.host->activate(rig.a);
        bound->showing = rig.a;
        CHECK(![commands gatedPlaylist], "A on screen and active, the target B: none, the rows aren't the target's");
        bound->showing = rig.b;
        bound->target = std::nullopt;
        CHECK(![commands gatedPlaylist], "a target that names none: none");
        bound->target = rig.b;
        bound->showing = std::nullopt;
        CHECK(![commands gatedPlaylist], "nothing on screen: none");

        rig.state->showing = rig.b;
        CHECK(![rig.commands gatedPlaylist], "beside it, the commands with no target keep the active playlist's gate");
        CHECK_STR(rig.host->callLog(), "", "no host call");
    }

    {
        g_context = "target: selection and focus";
        Rig rig;
        rig.host->setSelection(rig.a, {{1, 3}});
        rig.host->setFocusItem(rig.a, 5);
        rig.host->setSelection(rig.b, {{0, 2}, {4, 5}});
        rig.host->setFocusItem(rig.b, 4);
        const auto bound = std::make_shared<PanelState>();
        bound->showing = rig.b;
        bound->target = rig.b;
        PlaylistCommands *commands = makeTargetCommands(rig.host, bound);
        CHECK_STR(runsOf([commands hostSelection]), "[0,2) [4,5)", "B's, with A active");
        CHECK_EQ([commands hostFocus], 4, "B's focus");
        CHECK_STR(runsOf([rig.commands hostSelection]), "[1,3)", "the commands with no target read A's, as today");
        CHECK_EQ([rig.commands hostFocus], 5, "and A's focus");

        bound->showing = rig.a;
        CHECK_STR(runsOf([commands hostSelection]), "[0,2) [4,5)", "the target's, whatever is on screen");

        bound->target = std::nullopt;
        CHECK([commands hostSelection] == nil, "a target that names none: nil, and the view keeps its selection");
        CHECK_EQ([commands hostFocus], -1, "and -1");
    }

    {
        g_context = "target: the push";
        Rig rig;
        const auto bound = std::make_shared<PanelState>();
        bound->showing = rig.b;
        bound->target = rig.b;
        PlaylistCommands *commands = makeTargetCommands(rig.host, bound);
        bound->viewFocus = 2;
        [commands pushSelection:indicesOf({2}) focusAfterHop:focusOf(bound)];
        CHECK_STR(rig.host->callLog(), "", "nothing before the hop");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setFocusItem B 2; setSelection B [2,3)", "into B, with A active");

        // The active playlist moving isn't a switch for a bound panel: its rows are still the target's.
        rig.host->calls.clear();
        bound->viewFocus = 3;
        [commands pushSelection:indicesOf({3}) focusAfterHop:focusOf(bound)];
        rig.host->activate(rig.b);
        rig.host->activate(rig.a);
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setFocusItem B 3; setSelection B [3,4)", "pushed through the switches");

        // The target moving is.
        rig.host->calls.clear();
        [commands pushSelection:indicesOf({1}) focusAfterHop:focusOf(bound)];
        bound->target = rig.a;
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "", "the target moved in between: no push");
        CHECK(bound->logged.empty(), "nothing logged");
    }

    {
        g_context = "target: undo and redo";
        Rig rig;
        rig.host->undoBackup(rig.b);
        rig.host->removeItems(rig.b, {{0, 2}});
        rig.host->undoBackup(rig.a);
        rig.host->removeItems(rig.a, {{0, 1}});
        rig.host->calls.clear();
        const auto bound = std::make_shared<PanelState>();
        bound->showing = rig.b;
        bound->target = rig.b;
        PlaylistCommands *commands = makeTargetCommands(rig.host, bound);
        [commands undoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "undoRestore B", "B's undo, with A active");
        CHECK_EQ(rig.host->itemCount(rig.b), 6, "B's two back");
        CHECK_EQ(rig.host->itemCount(rig.a), 9, "A as it was");
        rig.host->calls.clear();
        [commands redoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "redoRestore B", "and B's redo");
        CHECK_EQ(rig.host->itemCount(rig.b), 4, "B's two gone again");

        // No gate, as with no target: the target's, whatever is on screen.
        bound->showing = rig.a;
        rig.host->calls.clear();
        [commands undoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "undoRestore B", "A on screen: B's all the same");

        bound->target = std::nullopt;
        rig.host->calls.clear();
        [commands undoPanelPlaylist];
        [commands redoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "", "a target that names none: no host call");

        rig.host->calls.clear();
        [rig.commands undoPanelPlaylist];
        CHECK_STR(rig.host->callLog(), "undoRestore A", "the commands with no target undo A, the active one, as today");
        CHECK(bound->logged.empty(), "nothing logged");
    }

    {
        g_context = "target: the focus echo, one push a playlist";
        [PlaylistCommands forgetPushedFocus];
        Rig rig;
        const auto bound = std::make_shared<PanelState>();
        bound->showing = rig.b;
        bound->target = rig.b;
        PlaylistCommands *commands = makeTargetCommands(rig.host, bound);

        rig.state->viewFocus = 4;
        [rig.commands pushSelection:indicesOf({4}) focusAfterHop:focusOf(rig.state)];
        bound->viewFocus = 2;
        [commands pushSelection:indicesOf({2}) focusAfterHop:focusOf(bound)];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "setFocusItem A 4; setSelection A [4,5); setFocusItem B 2; setSelection B [2,3)",
                  "both pushed, each in its own playlist");

        CHECK_STR(actionName([rig.commands focusEchoFor:4 inPlaylist:rig.a]), "ignore",
                  "A's echo: its pusher ignores it");
        CHECK_STR(actionName([commands focusEchoFor:4 inPlaylist:rig.a]), "set", "the bound panel takes it, no scroll");
        CHECK_STR(actionName([commands focusEchoFor:2 inPlaylist:rig.b]), "ignore", "B's echo: the bound panel's own");
        CHECK_STR(actionName([rig.commands focusEchoFor:2 inPlaylist:rig.b]), "set", "the other panel takes it");
        CHECK_STR(actionName([commands focusEchoFor:2]), "ignore", "with no playlist named, the one on screen: B");

        // The Active panel's switch forgets what it left and what it opened (activeOpened), not B's.
        [PlaylistCommands forgetPushedFocusIn:rig.a];
        [PlaylistCommands forgetPushedFocusIn:std::nullopt];
        CHECK_STR(actionName([rig.commands focusEchoFor:4 inPlaylist:rig.a]), "scroll", "A's push forgotten");
        CHECK_STR(actionName([commands focusEchoFor:2 inPlaylist:rig.b]), "ignore", "B's kept");

        // A change from outside in B forgets B's alone.
        rig.state->viewFocus = 6;
        [rig.commands pushSelection:indicesOf({6}) focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        CHECK_STR(actionName([commands focusEchoFor:5 inPlaylist:rig.b]), "scroll", "another value in B: from outside");
        CHECK_STR(actionName([commands focusEchoFor:2 inPlaylist:rig.b]), "scroll", "B's push forgotten");
        CHECK_STR(actionName([rig.commands focusEchoFor:6 inPlaylist:rig.a]), "ignore", "A's new push kept");
        CHECK_STR(actionName([commands focusEchoFor:6 inPlaylist:std::nullopt]), "scroll", "no playlist: from outside");
    }

    {
        g_context = "target: remove forgets only its playlist's push";
        [PlaylistCommands forgetPushedFocus];
        Rig rig;
        const auto bound = std::make_shared<PanelState>();
        bound->showing = rig.b;
        bound->target = rig.b;
        PlaylistCommands *commands = makeTargetCommands(rig.host, bound);
        rig.state->viewFocus = 3;
        [rig.commands pushSelection:indicesOf({3}) focusAfterHop:focusOf(rig.state)];
        bound->viewFocus = 2;
        [commands pushSelection:indicesOf({2}) focusAfterHop:focusOf(bound)];
        pumped(*rig.host);
        rig.host->calls.clear();

        [commands removeIndices:indicesOf({2})];
        CHECK_STR(rig.host->callLog(), "setSelection B [2,3); undoBackup B; removeItems B [2,3); setFocusItem B 2; "
                                       "setSelection B [2,3)",
                  "B's tracks, with A active, in today's order");
        CHECK_EQ(rig.host->itemCount(rig.b), 5, "one gone from B");
        CHECK_EQ(rig.host->itemCount(rig.a), 10, "none from A");
        CHECK_STR(actionName([commands focusEchoFor:2 inPlaylist:rig.b]), "scroll", "B's focus reads as external");
        CHECK_STR(actionName([rig.commands focusEchoFor:3 inPlaylist:rig.a]), "ignore", "A's push kept");
    }

    {
        // The same script through the commands with no target and through the target initializer given nil: the same
        // host calls, reads and log, which are today's.
        g_context = "target: a nil target equals today";
        const auto transcript = [](bool targetInitializer) {
            [PlaylistCommands forgetPushedFocus];
            Rig rig;
            PlaylistCommands *commands =
                targetInitializer ? makeTargetCommands(rig.host, rig.state, false) : makeCommands(rig.host, rig.state);
            std::string out;
            rig.host->setSelection(rig.a, {{1, 3}});
            rig.host->setFocusItem(rig.b, 2);
            out += "gate " + std::string([commands gatedPlaylist] ? "A" : "none");
            out += "; sel " + runsOf([commands hostSelection]) + " focus " + std::to_string([commands hostFocus]);
            rig.state->viewFocus = 4;
            [commands pushSelection:indicesOf({4}) focusAfterHop:focusOf(rig.state)];
            pumped(*rig.host);
            out += std::string("; echo ") + actionName([commands focusEchoFor:4]);
            [commands removeIndices:indicesOf({0})];
            rig.host->undoBackup(rig.b);
            rig.host->removeItems(rig.b, {{0, 1}});
            rig.host->activate(rig.b);
            pumped(*rig.host);
            out += "; trailing gate " + std::string([commands gatedPlaylist] ? "B" : "none");
            out += "; sel " + runsOf([commands hostSelection]) + " focus " + std::to_string([commands hostFocus]);
            [commands undoPanelPlaylist];
            [commands redoPanelPlaylist];
            rig.host->activate(std::nullopt);
            out += "; none active: sel " + runsOf([commands hostSelection]) + " focus " +
                   std::to_string([commands hostFocus]);
            [commands undoPanelPlaylist];
            out += " | " + rig.host->callLog();
            for (const std::string &line : rig.state->logged) out += " | " + line;
            return out;
        };
        const std::string today = transcript(false);
        CHECK_STR(transcript(true), today, "the same as with no target");
        CHECK_STR(today.substr(0, today.find(" | ")),
                  "gate A; sel [1,3) focus -1; echo ignore; trailing gate none; sel none focus 1; "
                  "none active: sel nil focus -1",
                  "and that's the active playlist's");
    }

    {
        g_context = "target: a drag's indices name the active playlist only while it's active (D220)";
        Rig rig;
        const auto bound = std::make_shared<PanelState>();
        bound->showing = rig.b;
        bound->target = rig.b;
        PlaylistCommands *commands = makeTargetCommands(rig.host, bound);
        CHECK(![commands dragIndicesNameActivePlaylist], "B on screen, A active: an empty indices array");
        CHECK([rig.commands dragIndicesNameActivePlaylist], "the commands with no target: their indices");
        rig.host->activate(rig.b);
        CHECK([commands dragIndicesNameActivePlaylist], "B made active: its indices, which plorg reads against B");
        rig.state->showing = rig.a;
        CHECK([rig.commands dragIndicesNameActivePlaylist],
              "with no target, a panel trailing the active playlist keeps today's payload");
        rig.host->activate(std::nullopt);
        CHECK(![commands dragIndicesNameActivePlaylist], "nothing active: none");
        CHECK([rig.commands dragIndicesNameActivePlaylist], "and with no target, today's");
        bound->showing = std::nullopt;
        rig.host->activate(rig.b);
        CHECK(![commands dragIndicesNameActivePlaylist], "nothing on screen: none");
        PlaylistCommands *nilTarget = makeTargetCommands(rig.host, bound, false);
        CHECK([nilTarget dragIndicesNameActivePlaylist], "the target initializer given nil: today's");
        CHECK_STR(rig.host->callLog(), "", "no host write");
    }

    {
        // A bound panel on B while A is active (D206): each drop lands in B, found by ref, and A is left alone.
        g_context = "target: drops into a bound panel";
        Rig rig;
        rig.host->logLockReads = true;
        const auto bound = std::make_shared<PanelState>();
        bound->showing = rig.b;
        bound->target = rig.b;
        PlaylistCommands *commands = makeTargetCommands(rig.host, bound);

        [commands insertPaths:@[@"file:///m/b/02.flac"] atInsertionIndex:1];
        [commands importURLs:@[[NSURL URLWithString:@"tidal://track/2"]] atInsertionIndex:-1 keepOrder:YES];
        CHECK_STR(rig.host->callLog(), "lockMask B -> 0; importPaths B at=1 n=1; lockMask B -> 0; importURLs B at=end n=1 keepOrder=1",
                  "paths and URLs: B's add lock, then the imports for B");
        CHECK_EQ(rig.host->pendingImports.size(), 2, "two imports wait");
        for (const FakeImport &import : rig.host->pendingImports) CHECK(import.ref == rig.b, "each for B, by ref");

        rig.host->calls.clear();
        [commands insertLocations:@[@"file://x0", @"file://x1"] subsongs:@[@0, @2] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(),
                  "lockMask B -> 0; undoBackup B; setSelection B none; insertTracks B at=2 n=2 select=1 -> 2; "
                  "setFocusItem B 2",
                  "locations: inserted into B as they are, with B's undo point");
        CHECK_STR(listedWithSubsongs(*rig.host, rig.b, 2, 2), "file://x0#0 file://x1#2", "in B, exact");

        // A capture from the panel on A, copied into the bound panel on B.
        rig.host->logLockReads = false;
        rig.host->calls.clear();
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({0, 1})];
        CHECK(capture != nil, "the panel on A's capture");
        if (capture) [commands receiveCapture:capture atInsertionIndex:0 move:NO];
        CHECK_STR(rig.host->callLog(), "undoBackup B; setSelection B none; insertTracks B at=0 n=2 select=1 -> 0; setFocusItem B 0",
                  "a copy from the panel on A into B");
        CHECK_STR(listed(*rig.host, rig.b), "a0 a1 b0 b1 x0 x1 b2 b3 b4 b5", "at B's top");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "A as it was");
        CHECK(rig.host->activePlaylist() == std::optional<PlaylistRef>(rig.a), "A still active");
        CHECK(bound->logged.empty(), "nothing logged");

        // The rows on screen aren't the target's: every drop does nothing.
        rig.host->calls.clear();
        bound->showing = rig.a;
        [commands insertPaths:@[@"file:///m/b/03.flac"] atInsertionIndex:0];
        [commands insertLocations:@[@"file://x2"] subsongs:@[@0] atInsertionIndex:0];
        if (capture) [commands receiveCapture:capture atInsertionIndex:0 move:NO];
        CHECK_STR(rig.host->callLog(), "", "A on screen, the target B: no host call");
    }

    {
        // M5's Move between two panels, both bound, while a third playlist is active: one panel's capture dropped through
        // the other's commands goes into C and out of B, by ref, and A, the active one, is left alone.
        g_context = "target: a Move between two bound panels";
        Rig rig;
        const PlaylistRef c = rig.host->createPlaylist("C", fakeAlbumTracks(4, 2, "c"));
        pumped(*rig.host);
        const auto onB = std::make_shared<PanelState>();
        onB->showing = rig.b;
        onB->target = rig.b;
        const auto onC = std::make_shared<PanelState>();
        onC->showing = c;
        onC->target = c;
        PlaylistCommands *commandsB = makeTargetCommands(rig.host, onB);
        PlaylistCommands *commandsC = makeTargetCommands(rig.host, onC);
        rig.host->calls.clear();
        rig.host->logLockReads = true;

        SimPlaylistDragCapture *capture = [commandsB captureIndices:indicesOf({1, 4})];
        CHECK_STR(captureText(*rig.host, capture), "B at 1 4: b1 b4", "B's tracks, with A active");
        if (capture) [commandsC receiveCapture:capture atInsertionIndex:1 move:YES];
        CHECK_STR(rig.host->callLog(),
                  "lockMask C -> 0; lockMask C -> 0; undoBackup C; setSelection C none; insertTracks C at=1 n=2 select=1 -> 1; "
                  "setFocusItem C 1; lockMask B -> 0; undoBackup B; removeItems B [1,2) [4,5)",
                  "the plan's lock read, the insert into C, then B's remove lock, undo point and removal");
        CHECK_STR(listed(*rig.host, c), "c0 b1 b4 c1 c2 c3", "into C");
        CHECK_STR(listed(*rig.host, rig.b), "b0 b2 b3 b5", "out of B");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "A, the active one, as it was");
        CHECK(rig.host->activePlaylist() == std::optional<PlaylistRef>(rig.a), "A still active");
        CHECK(onB->logged.empty() && onC->logged.empty(), "nothing logged");

        CHECK(rig.host->undoRestore(c), "an undo point on C");
        CHECK_STR(listed(*rig.host, c), "c0 c1 c2 c3", "which takes the insert back");
        CHECK(rig.host->undoRestore(rig.b), "and one on B");
        CHECK_STR(listed(*rig.host, rig.b), "b0 b1 b2 b3 b4 b5", "which puts the tracks back");
    }

    {
        g_context = "activate";
        Rig rig;
        rig.host->logLockReads = true;
        [rig.commands activateIndex:4 preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "executeDefaultAction A 4", "an empty queue: nothing saved; no lock read");
        CHECK(rig.host->defaultActions.size() == 1 && rig.host->defaultActions[0].first == rig.a &&
                  rig.host->defaultActions[0].second == 4,
              "the default action on the track at that index");

        // Deliver that flush first: queued before it runs, the item would go with it and the setting-off call
        // below would start with an empty queue, proving nothing about the flag.
        pumped(*rig.host);
        rig.host->queueItem(rig.a, 1);
        pumped(*rig.host);
        CHECK_EQ(rig.host->queueCount(), 1, "a queue of one before the setting-off call");
        rig.host->calls.clear();
        [rig.commands activateIndex:2 preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "executeDefaultAction A 2", "the setting off: nothing saved");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "executeDefaultAction A 2", "nothing replayed");
        CHECK_EQ(rig.host->queueCount(), 0, "the default action's flush empties the queue");

        rig.host->calls.clear();
        [rig.commands activateIndex:-1 preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "", "a negative index: nothing");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "activate: the call-log order with the queue kept";
        Rig rig;
        rig.host->logLockReads = true;
        rig.host->queueItem(rig.a, 1);
        rig.host->queueItem(rig.b, 0);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands activateIndex:5 preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "saveQueue n=2; executeDefaultAction A 5", "saved, then played, each once");
        CHECK_EQ(rig.host->queueCount(), 2, "the host's flush comes after the call");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "saveQueue n=2; executeDefaultAction A 5; queueItem A 1; queueItem B 0",
                  "replayed one hop later, after the flush, each entry once at its saved place");
        CHECK_EQ(rig.host->queueCount(), 2, "the queue as it was");
        CHECK_EQ(rig.host->defaultActions.size(), 1, "played once");
    }

    {
        g_context = "activate: a replay with moved and removed items";
        Rig rig;
        rig.host->queueItem(rig.a, 1);
        rig.host->queueItem(rig.a, 3);
        rig.host->queueItem(rig.b, 0);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands activateIndex:5 preserveQueue:YES];
        // In the hop: a0 a1 go after a2, so a0 is at 1 now and a3 stays at 3; B goes.
        rig.host->moveTracks(rig.a, 0, 2, 1);
        rig.host->removePlaylist(rig.b);
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(),
                  "saveQueue n=3; executeDefaultAction A 5; queueTrack file://a1; queueItem A 3; queueTrack file://b0",
                  "a moved track and a gone playlist's go back as tracks; a place that still holds its track, there");
        const std::vector<FakeQueueEntry> &entries = rig.host->queueEntries();
        CHECK(entries.size() == 3, "three entries, in order");
        CHECK(entries.size() == 3 && entries[0].playlist == SIZE_MAX && entries[0].track.path == "file://a1",
              "a1 alone");
        CHECK(entries.size() == 3 && entries[1].playlist == 0 && entries[1].item == 3 &&
                  entries[1].track.path == "file://a3",
              "a3 at A's 3");
        CHECK(entries.size() == 3 && entries[2].playlist == SIZE_MAX && entries[2].track.path == "file://b0",
              "b0 alone");
    }

    {
        g_context = "activate: the replay after the commands have gone";
        Rig rig;
        rig.host->queueItem(rig.a, 7);
        pumped(*rig.host);
        rig.host->calls.clear();
        __weak PlaylistCommands *weakCommands = nil;
        @autoreleasepool {
            PlaylistCommands *commands = makeCommands(rig.host, rig.state);
            weakCommands = commands;
            [commands activateIndex:0 preserveQueue:YES];
            commands = nil;
        }
        CHECK(weakCommands == nil, "released");
        CHECK(rig.host->hasPendingEvents(), "the replay is still queued");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "saveQueue n=1; executeDefaultAction A 0; queueItem A 7",
                  "the saved queue still goes back: it needs no panel");
    }

    {
        g_context = "activate: a stale ref does nothing";
        Rig rig;
        rig.host->queueItem(rig.a, 1);
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands activateIndex:2 preserveQueue:YES];
        CHECK(!rig.host->hasPendingEvents(), "no hop");
        CHECK_STR(rig.host->callLog(), "", "the panel trails the active playlist: no host call");
        CHECK(rig.host->defaultActions.empty(), "nothing played");
        CHECK_EQ(rig.host->queueCount(), 1, "the queue as it was");
    }

    {
        g_context = "queue";
        Rig rig;
        rig.host->logLockReads = true;
        NSMutableIndexSet *picked = [indicesOf({2, 5, 12}) mutableCopy];
        [picked addIndexesInRange:NSMakeRange(8, 4)];
        [rig.commands queueIndices:picked];
        CHECK_STR(rig.host->callLog(), "queueItem A 2; queueItem A 5; queueItem A 8; queueItem A 9",
                  "ascending, each once, past the end left out; no lock read");
        CHECK_EQ(rig.host->queueCount(), 4, "four queued");
        CHECK(rig.host->queueEntries().size() == 4 && rig.host->queueEntries()[1].playlist == 0 &&
                  rig.host->queueEntries()[1].item == 5,
              "at their places");

        rig.host->calls.clear();
        [rig.commands queueIndices:[NSIndexSet indexSet]];
        CHECK_STR(rig.host->callLog(), "", "none: nothing");

        rig.host->activate(rig.b);
        pumped(*rig.host);
        [rig.commands queueIndices:indicesOf({0})];
        CHECK_STR(rig.host->callLog(), "", "a stale ref: nothing");
        CHECK(!rig.host->hasPendingEvents(), "no hop");
        CHECK_EQ(rig.host->queueCount(), 4, "the queue unchanged");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    // --- W15: Play, Space and Q with Browsing on (p7-design 3.8, D216, D222, D223) ---

    {
        g_context = "browsing: a Play in the Browser is the router's fork, and the queue's replay still runs";
        Rig rig;
        rig.host->browsing = true;
        rig.host->roles = {{rig.a, PlaylistRole::Browser}, {rig.b, PlaylistRole::NowPlaying}};
        rig.host->logLockReads = true;
        rig.host->queueItem(rig.b, 0);
        rig.host->queueItem(rig.a, 2);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands activateIndex:4 preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "saveQueue n=2; playFromBrowser A 4",
                  "saved, then the fork, never the Browser's default action; no lock read");
        CHECK(rig.host->defaultActions.empty(), "no default action");
        CHECK(rig.host->browserPlays.size() == 1 && rig.host->browserPlays[0].first == rig.a &&
                  rig.host->browserPlays[0].second == 4,
              "the fork from the Browser's track at that index");
        CHECK_EQ(rig.host->queueCount(), 2, "the start's flush comes after the call");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "saveQueue n=2; playFromBrowser A 4; queueItem B 0; queueItem A 2",
                  "replayed one hop later, after the flush, each entry at its saved place, as after a default action");
        CHECK_EQ(rig.host->queueCount(), 2, "the queue as it was");

        rig.host->calls.clear();
        [rig.commands activateIndex:1 preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "playFromBrowser A 1", "the setting off: the fork alone");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "playFromBrowser A 1", "nothing replayed");

        rig.host->calls.clear();
        [rig.commands activateIndex:-1 preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "", "a negative index: nothing");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "browsing: a fork the router doesn't run starts nothing, and the saved queue isn't replayed over itself";
        Rig rig;
        rig.host->browsing = true;
        rig.host->roles = {{rig.a, PlaylistRole::Browser}, {rig.b, PlaylistRole::NowPlaying}};
        rig.host->queueItem(rig.b, 0);
        rig.host->queueItem(rig.a, 2);
        pumped(*rig.host);
        rig.host->calls.clear();
        // The replay only appends: run after a fork that flushed nothing, it would leave every entry queued twice.
        [rig.commands activateIndex:10 preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "saveQueue n=2; playFromBrowser A 10 -> refused",
                  "a place past the Browser's end: saved, the fork refused");
        CHECK(!rig.host->hasPendingEvents(), "no replay hop");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "saveQueue n=2; playFromBrowser A 10 -> refused", "nothing replayed");
        CHECK_EQ(rig.host->queueCount(), 2, "the queue as it was, not doubled");

        rig.host->refuseBrowserPlays = true;
        for (int press = 0; press < 3; press++) {
            rig.host->calls.clear();
            [rig.commands activateIndex:4 preserveQueue:YES];
            pumped(*rig.host);
            CHECK_STR(rig.host->callLog(), "saveQueue n=2; playFromBrowser A 4 -> refused",
                      "no Now Playing, or one locked: the fork refused, nothing replayed");
        }
        rig.host->calls.clear();
        [rig.commands playPauseWithFocus:3 selection:nil preserveQueue:YES];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "saveQueue n=2; playFromBrowser A 3 -> refused",
                  "Space in the Browser, stopped: the same, with no toggle");
        CHECK(rig.host->browserPlays.empty() && rig.host->defaultActions.empty(), "nothing played");
        CHECK_EQ(rig.host->playPauseToggles, 0, "no toggle");
        const std::vector<FakeQueueEntry> &entries = rig.host->queueEntries();
        CHECK(entries.size() == 2 && entries[0].playlist == 1 && entries[0].item == 0 && entries[1].playlist == 0 &&
                  entries[1].item == 2,
              "the two entries, once each, at their places");

        rig.host->refuseBrowserPlays = false;
        rig.host->calls.clear();
        [rig.commands activateIndex:4 preserveQueue:YES];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "saveQueue n=2; playFromBrowser A 4; queueItem B 0; queueItem A 2",
                  "a fork that runs: replayed after its flush, as before");
        CHECK_EQ(rig.host->queueCount(), 2, "the queue as it was");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "browsing: the playlist's role decides, whichever panel shows it (D216)";
        Rig rig;
        rig.host->browsing = true;
        rig.host->roles = {{rig.b, PlaylistRole::Browser}, {rig.a, PlaylistRole::NowPlaying}};
        [rig.commands activateIndex:3 preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "executeDefaultAction A 3", "Now Playing plays in place");

        const auto onB = std::make_shared<PanelState>();
        onB->showing = rig.b;
        onB->target = rig.b;
        PlaylistCommands *bound = makeTargetCommands(rig.host, onB);
        rig.host->calls.clear();
        [bound activateIndex:2 preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "playFromBrowser B 2", "a panel bound to the Browser, with A active: the fork");
        CHECK(rig.host->activePlaylist() == std::optional<PlaylistRef>(rig.a), "A still active");

        const PlaylistRef c = rig.host->createPlaylist("C", fakeAlbumTracks(4, 4, "c"));
        showActive(rig, c);
        [rig.commands activateIndex:1 preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "executeDefaultAction C 1", "a user playlist with Browsing on: in place");

        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands activateIndex:1 preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "", "the Active panel trails the Browser: the gate, nothing played");
        CHECK(rig.host->browserPlays.size() == 1, "only the bound panel's fork");
    }

    {
        g_context = "browsing: Q by handle in a role playlist, by position in a user playlist (D223)";
        Rig rig;
        rig.host->browsing = true;
        rig.host->roles = {{rig.a, PlaylistRole::Browser}, {rig.b, PlaylistRole::NowPlaying}};
        rig.host->logLockReads = true;
        NSMutableIndexSet *picked = [indicesOf({2, 5, 12}) mutableCopy];
        [picked addIndexesInRange:NSMakeRange(8, 4)];
        [rig.commands queueIndices:picked];
        CHECK_STR(rig.host->callLog(), "queueTracks A 2,5,8,9",
                  "the Browser: one call, ascending, past the end left out; no lock read");
        const std::vector<FakeQueueEntry> &entries = rig.host->queueEntries();
        CHECK(entries.size() == 4, "four queued");
        bool byHandle = entries.size() == 4;
        const char *const expected[] = {"file://a2", "file://a5", "file://a8", "file://a9"};
        for (size_t i = 0; byHandle && i < entries.size(); i++) {
            byHandle = entries[i].playlist == SIZE_MAX && entries[i].item == SIZE_MAX && entries[i].track.path == expected[i];
        }
        CHECK(byHandle, "each the track itself, no playlist or place, in order");

        showActive(rig, rig.b);
        [rig.commands queueIndices:indicesOf({0, 5, 6})];
        CHECK_STR(rig.host->callLog(), "queueTracks B 0,5", "Now Playing: by handle too");
        CHECK(rig.host->queueEntries().size() == 6 && rig.host->queueEntries()[4].playlist == SIZE_MAX &&
                  rig.host->queueEntries()[5].track.path == "file://b5",
              "appended by handle");

        rig.host->calls.clear();
        [rig.commands queueIndices:indicesOf({7})];
        CHECK_STR(rig.host->callLog(), "", "nothing left inside: no call");

        const PlaylistRef c = rig.host->createPlaylist("C", fakeAlbumTracks(4, 4, "c"));
        showActive(rig, c);
        [rig.commands queueIndices:indicesOf({1, 3})];
        CHECK_STR(rig.host->callLog(), "queueItem C 1; queueItem C 3", "a user playlist with Browsing on: by position");
        CHECK(rig.host->queueEntries().size() == 8 && rig.host->queueEntries()[6].playlist == 2 &&
                  rig.host->queueEntries()[6].item == 1,
              "at their places");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "browsing: Space in the Browser when stopped plays through the fork (D222)";
        Rig rig;
        rig.host->browsing = true;
        rig.host->roles = {{rig.a, PlaylistRole::Browser}, {rig.b, PlaylistRole::NowPlaying}};
        [rig.commands playPauseWithFocus:3 selection:indicesOf({6, 7}) preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "playFromBrowser A 3", "the focus");
        rig.host->calls.clear();
        [rig.commands playPauseWithFocus:-1 selection:indicesOf({6, 7}) preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "playFromBrowser A 6", "no focus: the first selected");
        rig.host->calls.clear();
        [rig.commands playPauseWithFocus:40 selection:indicesOf({12}) preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "playFromBrowser A 0", "a focus and a selection past the end: the first track");
        rig.host->calls.clear();
        [rig.commands playPauseWithFocus:-1 selection:nil preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "playFromBrowser A 0", "neither: the first track");
        CHECK_EQ(rig.host->playPauseToggles, 0, "no toggle");

        // Those starts' flushes first: queued before they run, the entry would go with them.
        pumped(*rig.host);
        rig.host->queueItem(rig.b, 1);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands playPauseWithFocus:5 selection:nil preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "saveQueue n=1; playFromBrowser A 5", "the queue saved as a double click saves it");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "saveQueue n=1; playFromBrowser A 5; queueItem B 1", "and replayed");

        rig.host->calls.clear();
        rig.host->playbackActive = true;
        [rig.commands playPauseWithFocus:3 selection:nil preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "togglePlayPause", "playing or paused: the toggle, as today");
        rig.host->playbackActive = false;
        rig.host->setPlaying(rig.b, 2);
        rig.host->calls.clear();
        [rig.commands playPauseWithFocus:3 selection:nil preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "togglePlayPause", "a track playing elsewhere: the toggle");
        rig.host->stopPlaying();

        showActive(rig, rig.b);
        [rig.commands playPauseWithFocus:3 selection:nil preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "togglePlayPause", "Now Playing, stopped: the toggle");

        rig.host->activate(rig.a);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands playPauseWithFocus:3 selection:nil preserveQueue:NO];
        CHECK_STR(rig.host->callLog(), "togglePlayPause", "the panel trails the Browser: the toggle, with no gate, as today");
        CHECK(rig.host->browserPlays.size() == 5, "the five plays above, no more");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "browsing: Space in an empty Browser toggles, as today, and leaves the queue alone (D222)";
        Rig rig;
        const PlaylistRef empty = rig.host->createPlaylist("E");
        rig.host->browsing = true;
        rig.host->roles = {{empty, PlaylistRole::Browser}, {rig.b, PlaylistRole::NowPlaying}};
        rig.host->queueItem(rig.b, 0);
        rig.host->queueItem(rig.a, 2);
        showActive(rig, empty);
        for (int press = 0; press < 3; press++) {
            [rig.commands playPauseWithFocus:-1 selection:nil preserveQueue:YES];
            pumped(*rig.host);
        }
        CHECK_STR(rig.host->callLog(), "togglePlayPause; togglePlayPause; togglePlayPause",
                  "no first track: the toggle each time, with no queue save and no fork");
        rig.host->calls.clear();
        [rig.commands playPauseWithFocus:0 selection:indicesOf({0, 1}) preserveQueue:YES];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "togglePlayPause", "a stale focus and selection: the toggle");

        const auto onEmpty = std::make_shared<PanelState>();
        onEmpty->showing = empty;
        onEmpty->target = empty;
        PlaylistCommands *bound = makeTargetCommands(rig.host, onEmpty);
        rig.host->activate(rig.a);
        pumped(*rig.host);
        rig.host->calls.clear();
        [bound playPauseWithFocus:-1 selection:nil preserveQueue:YES];
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "togglePlayPause", "a panel bound to the empty Browser, with A active: the toggle");

        CHECK_EQ(rig.host->playPauseToggles, 5, "five toggles");
        CHECK(rig.host->browserPlays.empty() && rig.host->defaultActions.empty(), "nothing played through the commands");
        CHECK_EQ(rig.host->queueCount(), 2, "the queue as it was");
        CHECK(rig.state->logged.empty() && onEmpty->logged.empty(), "nothing logged");
    }

    {
        g_context = "browsing off: every call as today, whatever roles the host would give (mode 0)";
        Rig rig;
        rig.host->roles = {{rig.a, PlaylistRole::Browser}, {rig.b, PlaylistRole::NowPlaying}};
        rig.host->logLockReads = true;
        rig.host->queueItem(rig.b, 0);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands activateIndex:5 preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "saveQueue n=1; executeDefaultAction A 5", "the default action, as today");
        pumped(*rig.host);
        CHECK_STR(rig.host->callLog(), "saveQueue n=1; executeDefaultAction A 5; queueItem B 0", "and the replay");
        rig.host->calls.clear();
        [rig.commands queueIndices:indicesOf({2, 3})];
        CHECK_STR(rig.host->callLog(), "queueItem A 2; queueItem A 3", "Q by position");
        rig.host->calls.clear();
        [rig.commands playPauseWithFocus:3 selection:indicesOf({4}) preserveQueue:YES];
        CHECK_STR(rig.host->callLog(), "togglePlayPause", "Space toggles, stopped or not");
        CHECK(rig.host->browserPlays.empty(), "no fork");
        CHECK_EQ(rig.host->playPauseToggles, 1, "one toggle");
    }

    // --- W16: Show in Browser (p7-design 3.8, K12, K14, K15, K18) ---

    {
        g_context = "show: the selection into the Browser, from a user playlist (W16)";
        Rig rig;
        const PlaylistRef browser = rig.host->createPlaylist("Browser", fakeAlbumTracks(3, 3, "x"));
        rig.host->browsing = true;
        rig.host->roles = {{browser, PlaylistRole::Browser}, {rig.b, PlaylistRole::NowPlaying}};
        rig.host->logLockReads = true;
        rig.host->setSelection(rig.a, {{2, 3}});
        pumped(*rig.host);
        rig.host->calls.clear();
        CHECK([rig.commands mayShowInBrowser], "A, a user playlist on screen and active: Show applies");
        NSMutableIndexSet *picked = [indicesOf({1, 4, 12}) mutableCopy];
        [picked addIndexesInRange:NSMakeRange(7, 5)];
        CHECK([rig.commands showIndices:picked], "shown");
        CHECK_STR(rig.host->callLog(), "show A 1,4,7,8,9",
                  "one call, ascending, past the end left out: no lock read, no selection push, no undo point here");
        CHECK(rig.host->browserShows.size() == 1 && rig.host->browserShows[0].first == rig.a &&
                  rig.host->browserShows[0].second == std::vector<size_t>({1, 4, 7, 8, 9}),
              "the tracks at those places of A");
        CHECK(rig.host->activePlaylist() == std::optional<PlaylistRef>(rig.a), "A still active: the Browser isn't (K12)");
        CHECK_EQ(rig.host->undoDepth(rig.a), 0, "no undo point in A: Show takes from it and writes nothing there");
        CHECK_STR(fakeRunsText(rig.host->selection(rig.a)), "[2,3)", "A's selection as it was");
        CHECK(rig.host->defaultActions.empty() && rig.host->browserPlays.empty(), "nothing played");
        CHECK_EQ(rig.host->playPauseToggles, 0, "no toggle");
        CHECK_EQ(rig.host->queueCount(), 0, "nothing queued");

        showActive(rig, rig.b);
        CHECK([rig.commands mayShowInBrowser], "Now Playing on screen: Show applies, it isn't the Browser");
        CHECK([rig.commands showIndices:indicesOf({0, 2})], "shown");
        CHECK_STR(rig.host->callLog(), "show B 0,2", "from Now Playing too");

        rig.host->calls.clear();
        CHECK(![rig.commands showIndices:indicesOf({6, 9})], "every index past B's end: nothing");
        CHECK(![rig.commands showIndices:[NSIndexSet indexSet]], "no indices: nothing");
        CHECK(![rig.commands showIndices:nil], "nil: nothing");
        CHECK_STR(rig.host->callLog(), "", "no host call for any of them");
        CHECK(rig.host->browserShows.size() == 2, "the two Shows above, no more");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "show: never from the Browser, and only past the gate (W16, K15)";
        Rig rig;
        const PlaylistRef c = rig.host->createPlaylist("C", fakeAlbumTracks(4, 4, "c"));
        rig.host->browsing = true;
        rig.host->roles = {{rig.a, PlaylistRole::Browser}, {rig.b, PlaylistRole::NowPlaying}};
        CHECK(![rig.commands mayShowInBrowser], "the Browser on screen: Show doesn't apply");
        CHECK(![rig.commands showIndices:indicesOf({0, 1})], "nothing shown");

        const auto onBrowser = std::make_shared<PanelState>();
        onBrowser->showing = rig.a;
        onBrowser->target = rig.a;
        PlaylistCommands *boundBrowser = makeTargetCommands(rig.host, onBrowser);
        rig.host->activate(c);
        pumped(*rig.host);
        CHECK(![boundBrowser mayShowInBrowser], "a panel bound to the Browser, with C active: no Show");
        CHECK(![boundBrowser showIndices:indicesOf({0})], "nothing shown");

        const auto onC = std::make_shared<PanelState>();
        onC->showing = c;
        onC->target = c;
        PlaylistCommands *boundC = makeTargetCommands(rig.host, onC);
        rig.host->activate(rig.a);
        pumped(*rig.host);
        rig.host->calls.clear();
        CHECK([boundC mayShowInBrowser], "a panel bound to C, with the Browser active: Show applies");
        CHECK([boundC showIndices:indicesOf({1, 3})], "shown");
        CHECK_STR(rig.host->callLog(), "show C 1,3", "C's tracks, by C's ref");
        CHECK(rig.host->activePlaylist() == std::optional<PlaylistRef>(rig.a), "the active playlist unchanged");

        rig.host->activate(c);
        pumped(*rig.host);
        rig.host->calls.clear();
        CHECK(![rig.commands mayShowInBrowser], "the Active panel trails C: the gate, no Show");
        CHECK(![rig.commands showIndices:indicesOf({0})], "nothing shown");
        onC->showing = std::nullopt;
        CHECK(![boundC showIndices:indicesOf({0})], "nothing on screen in the bound panel: nothing shown");
        CHECK_STR(rig.host->callLog(), "", "no host call");
        CHECK(rig.host->browserShows.size() == 1, "only C's Show");
        CHECK(rig.state->logged.empty() && onBrowser->logged.empty() && onC->logged.empty(), "nothing logged");
    }

    {
        g_context = "show: a refusal is the router's (W16)";
        Rig rig;
        rig.host->browsing = true;
        rig.host->roles = {{rig.b, PlaylistRole::Browser}};
        rig.host->refuseShows = true;
        CHECK([rig.commands mayShowInBrowser], "Show applies in A");
        CHECK(![rig.commands showIndices:indicesOf({0, 3})], "the router refused: NO");
        CHECK_STR(rig.host->callLog(), "show A 0,3 -> refused", "one call, refused, nothing more");
        CHECK(rig.host->browserShows.empty(), "nothing shown");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "show, browsing off: nothing, whatever roles the host would give (mode 0)";
        Rig rig;
        rig.host->roles = {{rig.b, PlaylistRole::Browser}, {rig.a, PlaylistRole::NowPlaying}};
        rig.host->logLockReads = true;
        CHECK(![rig.commands mayShowInBrowser], "no Show");
        CHECK(![rig.commands showIndices:indicesOf({0, 1, 2})], "nothing shown");
        CHECK_STR(rig.host->callLog(), "", "no host call");
        CHECK(rig.host->browserShows.empty(), "no Show");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "remove: the call-log order";
        Rig rig;
        rig.host->logLockReads = true;
        [rig.commands removeIndices:indicesOf({2, 3})];
        CHECK_STR(rig.host->callLog(),
                  "setSelection A [2,4); lockMask A -> 0; undoBackup A; removeItems A [2,4); setFocusItem A 2; "
                  "setSelection A [2,3)",
                  "the selection committed, the lock read, the undo point, the removal, then focus and selection, "
                  "each once");
        CHECK_EQ(rig.host->itemCount(rig.a), 8, "two gone");
        CHECK(rig.host->focusItem(rig.a) == std::optional<size_t>(2), "focus on the track after them");
        CHECK_STR(fakeRunsText(rig.host->selection(rig.a)), "[2,3)", "the only one selected");
        CHECK_EQ(rig.host->undoDepth(rig.a), 1, "one undo point");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        // S43, K1: the Delete key and Remove, in a panel that follows the active playlist and in one bound to the Browser.
        g_context = "remove: never from the Browser";
        Rig rig;
        rig.host->logLockReads = true;
        rig.host->browsing = true;
        rig.host->roles = {{rig.a, PlaylistRole::Browser}, {rig.b, PlaylistRole::NowPlaying}};
        CHECK([rig.commands showsBrowser], "the Browser on screen");
        [rig.commands removeIndices:indicesOf({2, 3})];
        CHECK_STR(rig.host->callLog(), "", "no selection push, no lock read, no undo point, no removal");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "the Browser whole");
        CHECK(!rig.host->hasPendingEvents(), "and nothing told to anyone");

        const auto onBrowser = std::make_shared<PanelState>();
        onBrowser->showing = rig.a;
        onBrowser->target = rig.a;
        PlaylistCommands *bound = makeTargetCommands(rig.host, onBrowser);
        showActive(rig, rig.b);
        CHECK([bound showsBrowser], "a panel bound to it, with B active");
        [bound removeIndices:indicesOf({0})];
        CHECK_STR(rig.host->callLog(), "", "nothing from there either");
        CHECK(![rig.commands showsBrowser], "Now Playing on screen: not the Browser");
        [rig.commands removeIndices:indicesOf({0})];
        CHECK_STR(listed(*rig.host, rig.b), "b1 b2 b3 b4 b5", "removed from Now Playing, as from any playlist");

        onBrowser->showing = rig.b;
        CHECK(![bound showsBrowser], "B on screen, the target the Browser: past no gate, NO");
        CHECK(rig.state->logged.empty() && onBrowser->logged.empty(), "nothing logged");

        g_context = "remove: the former Browser with Browsing off (mode 0)";
        Rig off;
        off.host->roles = {{off.a, PlaylistRole::Browser}};
        CHECK(![off.commands showsBrowser], "an ordinary playlist");
        [off.commands removeIndices:indicesOf({2, 3})];
        CHECK_STR(off.host->callLog(),
                  "setSelection A [2,4); undoBackup A; removeItems A [2,4); setFocusItem A 2; setSelection A [2,3)",
                  "removed, as from any playlist");
    }

    {
        g_context = "remove then undo";
        Rig rig;
        const TrackListPtr before = rig.host->snapshot(rig.a);
        [rig.commands removeIndices:indicesOf({0, 4, 5, 9})];
        CHECK_EQ(rig.host->itemCount(rig.a), 6, "four gone");
        CHECK(rig.host->undoRestore(rig.a), "an undo point to go back to");
        const TrackListPtr after = rig.host->snapshot(rig.a);
        bool same = after->count() == before->count();
        for (size_t i = 0; same && i < after->count(); i++) same = after->identity(i) == before->identity(i);
        CHECK(same, "the tracks back, in their order");
        CHECK_STR(fakeRunsText(rig.host->selection(rig.a)), "[0,1) [4,6) [9,10)",
                  "with the selection the remove committed before its undo point");
    }

    {
        g_context = "remove: locked";
        Rig rig;
        rig.host->logLockReads = true;
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Remove);
        [rig.commands removeIndices:indicesOf({1})];
        CHECK_STR(rig.host->callLog(), "setSelection A [1,2); lockMask A -> 2", "committed, the lock read, no more");
        CHECK(rig.state->logged.size() == 1 &&
                  rig.state->logged[0] == "[SimPlaylist] Cannot remove items - playlist is locked",
              "the console line, as written");
        CHECK_EQ(rig.host->itemCount(rig.a), 10, "nothing removed");
        CHECK_EQ(rig.host->undoDepth(rig.a), 0, "no undo point");

        rig.host->calls.clear();
        rig.state->logged.clear();
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Add | (uint32_t)LockFilter::Reorder);
        [rig.commands removeIndices:indicesOf({1})];
        CHECK_EQ(rig.host->itemCount(rig.a), 9, "a lock that lets removing through: removed");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "remove: a stale ref does nothing";
        Rig rig;
        rig.host->logLockReads = true;
        rig.host->activate(rig.b);
        pumped(*rig.host);
        [rig.commands removeIndices:indicesOf({0, 1})];
        CHECK_STR(rig.host->callLog(), "", "the panel trails the active playlist: no host call, not even the commit");
        CHECK_EQ(rig.host->itemCount(rig.b), 6, "nothing removed from the active one");
        CHECK_EQ(rig.host->itemCount(rig.a), 10, "nor from the one on screen");
        CHECK_EQ(rig.host->undoDepth(rig.b), 0, "no undo point");
        rig.state->showing = std::nullopt;
        [rig.commands removeIndices:indicesOf({0})];
        CHECK_STR(rig.host->callLog(), "", "nothing on screen: nothing");
    }

    {
        g_context = "remove: nothing selected";
        Rig rig;
        rig.host->logLockReads = true;
        [rig.commands removeIndices:[NSIndexSet indexSet]];
        [rig.commands removeIndices:nil];
        CHECK_STR(rig.host->callLog(), "", "no commit, no lock read, no undo point");
    }

    {
        // BACKLOG.md, "Found in the phase 4 design read": the undo point comes before the empty check, so a remove
        // that does nothing drops redo. Pinned as today.
        g_context = "remove: nothing in range (quirk)";
        Rig rig;
        rig.host->undoBackup(rig.a);
        rig.host->removeItems(rig.a, {{0, 1}});
        rig.host->undoRestore(rig.a);
        pumped(*rig.host);
        rig.host->calls.clear();
        rig.host->logLockReads = true;
        CHECK_EQ(rig.host->redoDepth(rig.a), 1, "a redo to lose");
        [rig.commands removeIndices:indicesOf({10, 11})];
        CHECK_STR(rig.host->callLog(), "setSelection A none; lockMask A -> 0; undoBackup A",
                  "committed, the lock read, the undo point, then nothing to remove");
        CHECK_EQ(rig.host->itemCount(rig.a), 10, "nothing removed");
        CHECK_EQ(rig.host->redoDepth(rig.a), 0, "but redo is gone");
    }

    {
        // BACKLOG.md, "Found in the phase 4 design read": planRemoval focuses by a stale-last clamp when the selection
        // holds out-of-range entries. Pinned as today.
        g_context = "remove: an out-of-range entry (quirk)";
        Rig rig;
        [rig.commands removeIndices:indicesOf({2, 50})];
        CHECK_STR(rig.host->callLog(),
                  "setSelection A [2,3); undoBackup A; removeItems A [2,3); setFocusItem A 1; setSelection A [1,2)",
                  "2 goes, and focus lands on 1, not 2");
    }

    {
        // The view hands over its live selection. The commit's callback comes before the plan and may bring it up to date
        // (-applySelection:), so the plan reads it after the commit: the stale entry is gone by then, and doesn't clamp.
        g_context = "remove: the selection as it is after the commit";
        Rig rig;
        NSMutableIndexSet *live = [indicesOf({3, 20}) mutableCopy];
        __block int gates = 0;
        const auto state = rig.state;
        const auto host = rig.host;
        PlaylistCommands *commands = [[PlaylistCommands alloc] initWithHost:host
            playlist:^std::optional<PlaylistRef> {
                if (++gates == 2) [live removeIndex:20];  // the gate after the commit
                return state->showing;
            }
            hop:^(dispatch_block_t block) {
                host->post([block] { block(); });
            }
            log:nil];
        [commands removeIndices:live];
        CHECK_STR(rig.host->callLog(),
                  "setSelection A [3,4); undoBackup A; removeItems A [3,4); setFocusItem A 3; setSelection A [3,4)",
                  "the track after the removed one, not the list's last");
    }

    {
        g_context = "remove: everything";
        Rig rig;
        [rig.commands removeIndices:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 10)]];
        CHECK_STR(rig.host->callLog(), "setSelection A [0,10); undoBackup A; removeItems A [0,10)",
                  "no focus set: nothing is left");
        CHECK_EQ(rig.host->itemCount(rig.a), 0, "empty");
    }

    {
        g_context = "remove: the pushed focus forgotten";
        [PlaylistCommands forgetPushedFocus];
        Rig rig;
        rig.state->viewFocus = 2;
        [rig.commands pushSelection:indicesOf({2}) focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        CHECK_STR(actionName([rig.commands focusEchoFor:2]), "ignore", "its own push, before the remove");
        // Removing 2 focuses the track after it, which is at 2 then.
        [rig.commands removeIndices:indicesOf({2})];
        CHECK(rig.host->focusItem(rig.a) == std::optional<size_t>(2), "focus at 2 again");
        CHECK_STR(actionName([rig.commands focusEchoFor:2]), "scroll", "read as external, so the list scrolls to it");

        rig.state->viewFocus = 4;
        [rig.commands pushSelection:indicesOf({4}) focusAfterHop:focusOf(rig.state)];
        pumped(*rig.host);
        [rig.commands removeIndices:indicesOf({30})];
        CHECK_STR(actionName([rig.commands focusEchoFor:4]), "ignore", "a remove that takes nothing out forgets nothing");
    }

    {
        // Every lock mode: the operation runs with one undo point and no lock read at the click (a quirk, kept: the
        // menu was built disabled under a reorder lock), and the host refuses it under a reorder lock.
        const uint32_t add = (uint32_t)LockFilter::Add;
        const uint32_t remove = (uint32_t)LockFilter::Remove;
        const uint32_t reorder = (uint32_t)LockFilter::Reorder;
        struct Mode {
            uint32_t mask;
            const char *name;
        };
        const Mode modes[] = {
            {0, "no lock"}, {add, "add"}, {remove, "remove"}, {add | remove, "add and remove"},
            {reorder, "reorder"}, {add | remove | reorder, "every bit"},
        };
        const std::string forwards = "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9";
        const std::string backwards = "a9 a8 a7 a6 a5 a4 a3 a2 a1 a0";
        for (const Mode &mode : modes) {
            const bool moves = (mode.mask & reorder) == 0;
            const std::string refused = moves ? "" : " -> refused";
            {
                g_context = std::string("sort: ") + mode.name;
                Rig rig;
                titlesBackwards(*rig.host);
                rig.host->setLockMask(rig.a, mode.mask);
                rig.host->logLockReads = true;
                [rig.commands sortPattern:@"%title%" selectionOnly:NO];
                CHECK_STR(rig.host->callLog(), "undoBackup A; sortByFormat A pattern=%title% selection=0" + refused,
                          "the undo point, then the sort; no lock read");
                CHECK_EQ(rig.host->undoDepth(rig.a), 1, "one undo point");
                CHECK_STR(listed(*rig.host, rig.a), moves ? backwards : forwards, "sorted unless the lock refuses");
                CHECK(rig.state->logged.empty(), "nothing logged");
            }
            {
                g_context = std::string("randomize: ") + mode.name;
                Rig rig;
                rig.host->setLockMask(rig.a, mode.mask);
                rig.host->logLockReads = true;
                [rig.commands sortPattern:nil selectionOnly:NO];
                CHECK_STR(rig.host->callLog(), "undoBackup A; sortByFormat A pattern=null selection=0" + refused,
                          "the undo point, then the sort with a null pattern; no lock read");
                CHECK_EQ(rig.host->undoDepth(rig.a), 1, "one undo point");
                CHECK((listed(*rig.host, rig.a) != forwards) == moves, "shuffled unless the lock refuses");
                CHECK(rig.state->logged.empty(), "nothing logged");
            }
            {
                g_context = std::string("reverse: ") + mode.name;
                Rig rig;
                rig.host->setLockMask(rig.a, mode.mask);
                rig.host->logLockReads = true;
                [rig.commands reverseSelectionOnly:NO];
                CHECK_STR(rig.host->callLog(), "undoBackup A; reorderItems A 9 8 7 6 5 4 3 2 1 0" + refused,
                          "the undo point, then the reorder; no lock read");
                CHECK_EQ(rig.host->undoDepth(rig.a), 1, "one undo point");
                CHECK_STR(listed(*rig.host, rig.a), moves ? backwards : forwards, "reversed unless the lock refuses");
                CHECK(rig.state->logged.empty(), "nothing logged");
            }
        }
    }

    {
        g_context = "sort: selection only";
        Rig rig;
        titlesBackwards(*rig.host);
        rig.host->setSelection(rig.a, {{1, 2}, {3, 5}, {8, 9}});
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands sortPattern:@"%title%" selectionOnly:YES];
        CHECK_STR(rig.host->callLog(), "undoBackup A; sortByFormat A pattern=%title% selection=1", "the host's own sort");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a8 a2 a4 a3 a5 a6 a7 a1 a9",
                  "the host's selected tracks sorted among their own places, the others where they were");
        CHECK_STR(fakeRunsText(rig.host->selection(rig.a)), "[1,2) [3,5) [8,9)", "and the same places selected");
    }

    {
        g_context = "reverse: selection only";
        Rig rig;
        rig.host->setSelection(rig.a, {{1, 2}, {3, 5}, {8, 9}});
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands reverseSelectionOnly:YES];
        CHECK_STR(rig.host->callLog(), "undoBackup A; reorderItems A 0 8 2 4 3 5 6 7 1 9",
                  "the host's selected places reversed among themselves");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a8 a2 a4 a3 a5 a6 a7 a1 a9", "the first with the last, inward");
        CHECK_EQ(rig.host->undoDepth(rig.a), 1, "one undo point");
    }

    {
        // BACKLOG.md, "Found in the phase 4 design read": the menu picks selection only from the tracks it was built
        // for, and the commands move the host's selection at the click, which can be another. Pinned as today.
        g_context = "reverse: selection only, nothing selected on the host (quirk)";
        Rig rig;
        [rig.commands reverseSelectionOnly:YES];
        CHECK_STR(rig.host->callLog(), "undoBackup A; reorderItems A 0 1 2 3 4 5 6 7 8 9",
                  "an undo point and a reorder that moves nothing");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "nothing moved");
    }

    {
        g_context = "sort: an empty pattern";
        Rig rig;
        [rig.commands sortPattern:@"" selectionOnly:NO];
        CHECK_STR(rig.host->callLog(), "undoBackup A", "the undo point and no sort, as an entry with no pattern did");
    }

    {
        g_context = "sort and reverse, then undo";
        Rig rig;
        titlesBackwards(*rig.host);
        [rig.commands sortPattern:@"%title%" selectionOnly:NO];
        CHECK(rig.host->undoRestore(rig.a), "undone");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "one undo puts the order back");
        CHECK_EQ(rig.host->undoDepth(rig.a), 0, "and there was only the one");

        [rig.commands reverseSelectionOnly:NO];
        CHECK(rig.host->undoRestore(rig.a), "undone");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "the reverse too");
        CHECK_EQ(rig.host->undoDepth(rig.a), 0, "with only the one");
    }

    {
        g_context = "sort, randomize and reverse: a stale ref does nothing";
        Rig rig;
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->logLockReads = true;
        rig.host->calls.clear();
        [rig.commands sortPattern:@"%title%" selectionOnly:NO];
        [rig.commands sortPattern:nil selectionOnly:YES];
        [rig.commands reverseSelectionOnly:NO];
        CHECK_STR(rig.host->callLog(), "", "the panel trails the active playlist: no host call");
        CHECK_EQ(rig.host->undoDepth(rig.a), 0, "no undo point on the one on screen");
        CHECK_EQ(rig.host->undoDepth(rig.b), 0, "nor on the active one");
        CHECK_STR(listed(*rig.host, rig.b), "b0 b1 b2 b3 b4 b5", "the active one as it was");
        rig.state->showing = std::nullopt;
        [rig.commands sortPattern:nil selectionOnly:NO];
        [rig.commands reverseSelectionOnly:YES];
        CHECK_STR(rig.host->callLog(), "", "nothing on screen: nothing");
    }

    {
        g_context = "the Sort submenu";
        Rig rig;
        rig.host->logLockReads = true;
        CHECK([rig.commands sortMenu] == PlaylistSortMenuEnabled, "no lock: shown");
        CHECK_STR(rig.host->callLog(), "lockMask A -> 0", "the lock read, and no write");
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Add | (uint32_t)LockFilter::Remove);
        CHECK([rig.commands sortMenu] == PlaylistSortMenuEnabled, "a lock that lets reordering through: shown");
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Reorder);
        CHECK([rig.commands sortMenu] == PlaylistSortMenuDisabled, "a reorder lock: shown disabled");
        rig.host->setLockMask(rig.a, 0);

        rig.host->calls.clear();
        rig.host->activate(rig.b);
        pumped(*rig.host);
        CHECK([rig.commands sortMenu] == PlaylistSortMenuHidden, "the panel trails the active playlist: hidden");
        rig.state->showing = std::nullopt;
        CHECK([rig.commands sortMenu] == PlaylistSortMenuHidden, "nothing on screen: hidden");
        CHECK_STR(rig.host->callLog(), "", "no lock read when the gate fails");

        const PlaylistRef two = rig.host->createPlaylist("Two", fakeAlbumTracks(2, 2, "t"));
        const PlaylistRef one = rig.host->createPlaylist("One", fakeAlbumTracks(1, 1, "o"));
        const PlaylistRef none = rig.host->createPlaylist("None");
        rig.host->activate(two);
        pumped(*rig.host);
        rig.state->showing = two;
        CHECK([rig.commands sortMenu] == PlaylistSortMenuEnabled, "two tracks: shown");
        rig.host->calls.clear();
        rig.host->activate(one);
        pumped(*rig.host);
        rig.state->showing = one;
        CHECK([rig.commands sortMenu] == PlaylistSortMenuHidden, "one track: nothing to order, hidden");
        rig.host->activate(none);
        pumped(*rig.host);
        rig.state->showing = none;
        CHECK([rig.commands sortMenu] == PlaylistSortMenuHidden, "no tracks: hidden");
        CHECK_STR(rig.host->callLog(), "", "no lock read when there's nothing to order");
    }

    // --- A column header's sort (p9-design P9-7, P9-D11, P9-D12) ---

    {
        g_context = "header sort: the state";
        Rig rig;
        rig.host->logLockReads = true;
        CHECK([rig.commands columnSortState] == ColumnSortState::Enabled, "no lock: enabled");
        CHECK_STR(rig.host->callLog(), "lockMask A -> 0", "the lock read, and no write");
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Add | (uint32_t)LockFilter::Remove);
        CHECK([rig.commands columnSortState] == ColumnSortState::Enabled, "a lock that lets reordering through: enabled");
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Reorder);
        CHECK([rig.commands columnSortState] == ColumnSortState::Disabled, "a reorder lock: disabled");
        rig.host->setLockMask(rig.a, 0);
        rig.host->calls.clear();
        rig.host->activate(rig.b);
        pumped(*rig.host);
        CHECK([rig.commands columnSortState] == ColumnSortState::Hidden, "the panel trails the active playlist: hidden");
        const PlaylistRef one = rig.host->createPlaylist("One", fakeAlbumTracks(1, 1, "o"));
        rig.host->activate(one);
        pumped(*rig.host);
        rig.state->showing = one;
        CHECK([rig.commands columnSortState] == ColumnSortState::Hidden, "one track: hidden");
        CHECK_STR(rig.host->callLog(), "", "no lock read when the gate fails or there's nothing to order");
    }

    {
        g_context = "header sort: the order comes back to an unchanged playlist";
        Rig rig;
        titlesBackwards(*rig.host);
        rig.host->logLockReads = true;
        __block std::vector<ColumnSortResult> results;
        [rig.commands sortPanelPlaylistByPattern:@"%title%"
                                      descending:NO
                                      completion:^(ColumnSortResult result) {
                                          results.push_back(result);
                                      }];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 0; startSortOrder pattern=%title% descending=0 n=10",
                  "the lock, then the order asked for off main; nothing written");
        CHECK(results.empty(), "no answer before the order is back");
        CHECK([rig.commands columnSortRunning], "running");
        rig.host->calls.clear();
        rig.host->completeSorts();
        CHECK_STR(rig.host->callLog(), "lockMask A -> 0; undoBackup A; reorderItems A 9 8 7 6 5 4 3 2 1 0",
                  "the lock again, then exactly one undo point and one reorder with the order");
        CHECK(results.size() == 1 && results[0] == ColumnSortResultSorted, "sorted");
        CHECK_STR(listed(*rig.host, rig.a), "a9 a8 a7 a6 a5 a4 a3 a2 a1 a0", "in the order");
        CHECK_EQ(rig.host->undoDepth(rig.a), 1, "one undo point");
        CHECK(![rig.commands columnSortRunning], "not running after");
        CHECK(rig.state->logged.empty(), "nothing logged");
        CHECK(rig.host->undoRestore(rig.a), "undone");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "one undo puts the order back");
    }

    {
        // P9-8: what the panel arms for its own reorder runs right before the reorder, after the undo point, and only then.
        g_context = "header sort: willReorder, right before the reorder";
        Rig rig;
        titlesBackwards(*rig.host);
        __block int armed = 0;
        __block std::string logAtArm;
        __block std::vector<ColumnSortResult> results;
        void (^arm)(void) = ^{
            armed++;
            logAtArm = rig.host->callLog();
        };
        void (^record)(ColumnSortResult) = ^(ColumnSortResult result) {
            results.push_back(result);
        };
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:NO willReorder:arm completion:record];
        CHECK_EQ(armed, 0, "not while the order is out");
        rig.host->calls.clear();
        rig.host->completeSorts();
        CHECK_EQ(armed, 1, "once");
        CHECK_STR(logAtArm, "undoBackup A", "after the undo point, before the reorder");
        CHECK_STR(rig.host->callLog(), "undoBackup A; reorderItems A 9 8 7 6 5 4 3 2 1 0", "then the reorder");
        CHECK(results.size() == 1 && results[0] == ColumnSortResultSorted, "sorted");

        // In order already, dropped, locked at the click, locked since, a second request: nothing written, nothing armed.
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:NO willReorder:arm completion:record];
        rig.host->completeSorts();
        CHECK(results.size() == 2 && results[1] == ColumnSortResultAlreadyInOrder, "in order already");
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:YES willReorder:arm completion:record];
        rig.host->insertTracks(rig.a, 3, fakeAlbumTracks(1, 1, "z"));
        pumped(*rig.host);
        rig.host->completeSorts();
        CHECK(results.size() == 3 && results[2] == ColumnSortResultDropped, "dropped");
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Reorder);
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:YES willReorder:arm completion:record];
        CHECK(results.size() == 4 && results[3] == ColumnSortResultRefused, "locked at the click");
        rig.host->setLockMask(rig.a, 0);
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:YES willReorder:arm completion:record];
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Reorder);
        rig.host->completeSorts();
        CHECK(results.size() == 5 && results[4] == ColumnSortResultRefused, "locked since");
        rig.host->setLockMask(rig.a, 0);
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:YES willReorder:arm completion:record];
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:YES willReorder:nil completion:record];
        rig.host->completeSorts();
        CHECK(results.size() == 7 && results[5] == ColumnSortResultCancelled && results[6] == ColumnSortResultSorted,
              "the first cancelled by the second, which sorts");
        CHECK_EQ(armed, 1, "armed only for the first sort, never for the others nor the cancelled one");
    }

    {
        g_context = "header sort: descending, and in order already";
        Rig rig;
        __block std::vector<ColumnSortResult> results;
        void (^record)(ColumnSortResult) = ^(ColumnSortResult result) {
            results.push_back(result);
        };
        // With no sortKey the key is the path, which A is in already.
        [rig.commands sortPanelPlaylistByPattern:@"%path%" descending:NO completion:record];
        rig.host->completeSorts();
        CHECK(results.size() == 1 && results[0] == ColumnSortResultAlreadyInOrder, "the identity: in order already");
        CHECK_STR(rig.host->callLog(), "startSortOrder pattern=%path% descending=0 n=10",
                  "no undo point and no reorder");
        CHECK_EQ(rig.host->undoDepth(rig.a), 0, "no undo point");
        rig.host->calls.clear();
        [rig.commands sortPanelPlaylistByPattern:@"%path%" descending:YES completion:record];
        rig.host->completeSorts();
        CHECK(results.size() == 2 && results[1] == ColumnSortResultSorted, "descending sorts");
        CHECK_STR(rig.host->callLog(),
                  "startSortOrder pattern=%path% descending=1 n=10; undoBackup A; reorderItems A 9 8 7 6 5 4 3 2 1 0",
                  "the reverse order, one undo point");
    }

    {
        g_context = "header sort: ties keep their order both ways";
        Rig rig;
        // Two keys: the first five tracks "x", the last five "y".
        rig.host->sortKey = [](const FakeTrack &track, const std::string &) {
            return std::string(track.path.back() < '5' ? "x" : "y");
        };
        [rig.commands sortPanelPlaylistByPattern:@"%genre%" descending:YES completion:nil];
        rig.host->completeSorts();
        CHECK_STR(listed(*rig.host, rig.a), "a5 a6 a7 a8 a9 a0 a1 a2 a3 a4", "descending: each run in its own order");
    }

    {
        g_context = "header sort: locked at the click";
        Rig rig;
        titlesBackwards(*rig.host);
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Reorder);
        rig.host->logLockReads = true;
        __block std::vector<ColumnSortResult> results;
        [rig.commands sortPanelPlaylistByPattern:@"%title%"
                                      descending:NO
                                      completion:^(ColumnSortResult result) {
                                          results.push_back(result);
                                      }];
        CHECK(results.size() == 1 && results[0] == ColumnSortResultRefused, "refused at once");
        CHECK_STR(rig.host->callLog(), "lockMask A -> 4", "no order asked for, no write");
        CHECK_EQ(rig.host->undoDepth(rig.a), 0, "no undo point, unlike the Sort submenu's");
        CHECK(rig.host->pendingSorts.empty(), "nothing out");
    }

    {
        g_context = "header sort: locked while the order was out";
        Rig rig;
        titlesBackwards(*rig.host);
        __block std::vector<ColumnSortResult> results;
        [rig.commands sortPanelPlaylistByPattern:@"%title%"
                                      descending:NO
                                      completion:^(ColumnSortResult result) {
                                          results.push_back(result);
                                      }];
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Reorder);
        rig.host->calls.clear();
        rig.host->completeSorts();
        CHECK(results.size() == 1 && results[0] == ColumnSortResultRefused, "refused when it came back");
        CHECK_STR(rig.host->callLog(), "", "no undo point, no reorder");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "as it was");
    }

    {
        // Each way the playlist can change while the order is out: a track more, one replaced at its place (the same count),
        // and the same tracks moved.
        struct Change {
            const char *name;
            std::function<void(Rig &)> make;
        };
        const std::vector<Change> changes = {
            {"a track added", [](Rig &rig) { rig.host->insertTracks(rig.a, 3, fakeAlbumTracks(1, 1, "z")); }},
            {"a track replaced at its place",
             [](Rig &rig) {
                 rig.host->removeTracks(rig.a, 4, 5);
                 rig.host->insertTracks(rig.a, 4, fakeAlbumTracks(1, 1, "z"));
             }},
            {"two tracks swapped", [](Rig &rig) { rig.host->reorderItems(rig.a, {1, 0, 2, 3, 4, 5, 6, 7, 8, 9}); }},
        };
        for (const Change &change : changes) {
            g_context = std::string("header sort: dropped, ") + change.name;
            Rig rig;
            titlesBackwards(*rig.host);
            __block std::vector<ColumnSortResult> results;
            [rig.commands sortPanelPlaylistByPattern:@"%title%"
                                          descending:NO
                                          completion:^(ColumnSortResult result) {
                                              results.push_back(result);
                                          }];
            change.make(rig);
            pumped(*rig.host);
            const std::string before = listed(*rig.host, rig.a);
            const size_t undoBefore = rig.host->undoDepth(rig.a);
            rig.host->calls.clear();
            rig.host->completeSorts();
            CHECK(results.size() == 1 && results[0] == ColumnSortResultDropped, "dropped");
            CHECK_STR(rig.host->callLog(), "", "no undo point, no reorder");
            CHECK_EQ(rig.host->undoDepth(rig.a), undoBefore, "the undo history as it was");
            CHECK_STR(listed(*rig.host, rig.a), before, "the playlist as the change left it");
            CHECK_EQ(rig.state->logged.size(), 1, "one line");
            if (rig.state->logged.size() == 1) {
                CHECK_STR(rig.state->logged[0], "[SimPlaylist] Sort dropped: the playlist changed while sorting", "said so");
            }
        }
    }

    {
        g_context = "header sort: the gate";
        Rig rig;
        titlesBackwards(*rig.host);
        rig.host->logLockReads = true;
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->calls.clear();
        __block std::vector<ColumnSortResult> results;
        void (^record)(ColumnSortResult) = ^(ColumnSortResult result) {
            results.push_back(result);
        };
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:NO completion:record];
        CHECK(results.size() == 1 && results[0] == ColumnSortResultGone, "the panel trails the active playlist: gone");
        CHECK_STR(rig.host->callLog(), "", "no lock read, no order asked for");

        // The gate holds at the click, and fails when the order comes back: another playlist on screen.
        rig.host->activate(rig.a);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:NO completion:record];
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.state->showing = rig.b;
        rig.host->calls.clear();
        rig.host->completeSorts();
        CHECK(results.size() == 2 && results[1] == ColumnSortResultGone, "another playlist by then: gone");
        CHECK_STR(rig.host->callLog(), "", "nothing written to either");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "A as it was");
        CHECK_STR(listed(*rig.host, rig.b), "b0 b1 b2 b3 b4 b5", "B as it was");
    }

    {
        g_context = "header sort: a second request cancels the first";
        Rig rig;
        titlesBackwards(*rig.host);
        __block std::vector<ColumnSortResult> results;
        void (^record)(ColumnSortResult) = ^(ColumnSortResult result) {
            results.push_back(result);
        };
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:NO completion:record];
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:YES completion:record];
        CHECK_EQ(rig.host->pendingSorts.size(), 2, "both asked for");
        CHECK(rig.host->pendingSorts.size() == 2 && *rig.host->pendingSorts[0].cancelled, "the first cancelled");
        CHECK(results.empty(), "and no answer inside the call");
        rig.host->calls.clear();
        rig.host->completeSorts();
        CHECK(results.size() == 2 && results[0] == ColumnSortResultCancelled && results[1] == ColumnSortResultAlreadyInOrder,
              "the first cancelled, the second's own answer");
        CHECK_STR(rig.host->callLog(), "", "titles backwards and descending: the order as it is, nothing written");

        // An order a cancelled job brings back anyway is not applied.
        results.clear();
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:NO completion:record];
        [rig.commands cancelColumnSort];
        CHECK(![rig.commands columnSortRunning], "cancelled: not running");
        *rig.host->pendingSorts[0].cancelled = false;  // as if it had finished before the cancel reached it
        rig.host->calls.clear();
        rig.host->completeSorts();
        CHECK(results.size() == 1 && results[0] == ColumnSortResultCancelled, "cancelled whatever it brought");
        CHECK_STR(rig.host->callLog(), "", "nothing written");
    }

    {
        g_context = "header sort: a bound ref sorts that ref";
        const auto host = std::make_shared<FakePlaylistHost>();
        titlesBackwards(*host);
        const PlaylistRef a = host->createPlaylist("A", fakeAlbumTracks(10, 5, "a"));
        const PlaylistRef b = host->createPlaylist("B", fakeAlbumTracks(6, 3, "b"));
        host->activate(a);
        pumped(*host);
        const auto state = std::make_shared<PanelState>();
        state->target = b;
        state->showing = b;
        PlaylistCommands *commands = makeTargetCommands(host, state);
        host->calls.clear();
        host->sortKey = [](const FakeTrack &track, const std::string &) {
            std::string key = track.path;
            for (char &c : key) {
                if (c >= '0' && c <= '9') c = (char)('9' - (c - '0'));
            }
            return key;
        };
        __block std::vector<ColumnSortResult> results;
        [commands sortPanelPlaylistByPattern:@"%title%"
                                  descending:NO
                                  completion:^(ColumnSortResult result) {
                                      results.push_back(result);
                                  }];
        host->completeSorts();
        CHECK(results.size() == 1 && results[0] == ColumnSortResultSorted, "sorted");
        CHECK_STR(host->callLog(), "startSortOrder pattern=%title% descending=0 n=6; undoBackup B; reorderItems B 5 4 3 2 1 0",
                  "B's tracks, B's undo point and reorder, while A is active");
        CHECK_STR(listed(*host, b), "b5 b4 b3 b2 b1 b0", "B sorted");
        CHECK_STR(listed(*host, a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "A untouched");
    }

    {
        g_context = "header sort: a pattern that compiles to nothing, a failure, too few tracks";
        Rig rig;
        rig.host->uncompilablePatterns.insert("$if(");
        __block std::vector<ColumnSortResult> results;
        void (^record)(ColumnSortResult) = ^(ColumnSortResult result) {
            results.push_back(result);
        };
        [rig.commands sortPanelPlaylistByPattern:@"$if(" descending:NO completion:record];
        CHECK(results.size() == 1 && results[0] == ColumnSortResultNoPattern, "no pattern, at once");
        CHECK(![rig.commands columnSortRunning], "nothing running");
        CHECK_STR(rig.host->callLog(), "startSortOrder pattern=$if( descending=0 n=10 -> null", "no write");

        rig.host->failSorts = true;
        rig.host->calls.clear();
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:NO completion:record];
        rig.host->completeSorts();
        CHECK(results.size() == 2 && results[1] == ColumnSortResultCancelled, "a failure comes back as cancelled");
        CHECK_STR(rig.host->callLog(), "startSortOrder pattern=%title% descending=0 n=10", "no write");
        rig.host->failSorts = false;

        const PlaylistRef one = rig.host->createPlaylist("One", fakeAlbumTracks(1, 1, "o"));
        rig.host->activate(one);
        pumped(*rig.host);
        rig.state->showing = one;
        rig.host->calls.clear();
        [rig.commands sortPanelPlaylistByPattern:@"%title%" descending:NO completion:record];
        CHECK(results.size() == 3 && results[2] == ColumnSortResultAlreadyInOrder, "one track: in order already, at once");
        CHECK_STR(rig.host->callLog(), "", "no order asked for, no write");
    }

    {
        g_context = "header sort: the commands go before the order comes back";
        Rig rig;
        titlesBackwards(*rig.host);
        __block int answers = 0;
        @autoreleasepool {
            PlaylistCommands *commands = makeCommands(rig.host, rig.state);
            [commands sortPanelPlaylistByPattern:@"%title%"
                                      descending:NO
                                      completion:^(ColumnSortResult) {
                                          answers++;
                                      }];
            commands = nil;
        }
        CHECK(rig.host->pendingSorts.size() == 1 && *rig.host->pendingSorts[0].cancelled, "cancelled as they went");
        rig.host->calls.clear();
        rig.host->completeSorts();
        CHECK_EQ(answers, 0, "no answer");
        CHECK_STR(rig.host->callLog(), "", "nothing written");
    }

    {
        g_context = "capture";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3, 7, 12})];
        CHECK_STR(captureText(*rig.host, capture), "A at 2 3 7: a2 a3 a7", "the tracks at the indices in range, with them");
        CHECK_STR(rig.host->callLog(), "", "no host write");
        CHECK_STR(captureText(*rig.host, [rig.commands captureIndices:indicesOf({10, 11})]), "nil", "nothing in range: nil");
        CHECK_STR(captureText(*rig.host, [rig.commands captureIndices:[NSIndexSet indexSet]]), "nil", "no indices: nil");
        rig.host->activate(rig.b);
        pumped(*rig.host);
        CHECK_STR(captureText(*rig.host, [rig.commands captureIndices:indicesOf({1})]), "nil",
                  "the panel trails the active playlist: nil");
        CHECK_STR(captureText(*rig.host, capture), "A at 2 3 7: a2 a3 a7", "a capture keeps what it took");
    }

    {
        g_context = "local drop: a Move inside the playlist reorders";
        Rig rig;
        rig.host->logLockReads = true;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({1, 2})];
        [rig.commands receiveCapture:capture atInsertionIndex:5 move:YES];
        CHECK_STR(rig.host->callLog(),
                  "lockMask A -> 0; undoBackup A; reorderItems A 0 3 4 1 2 5 6 7 8 9; setFocusItem A 3; setSelection A [3,5)",
                  "the lock, an undo point, the permutation, then the moved tracks focused and selected");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a3 a4 a1 a2 a5 a6 a7 a8 a9", "moved before a5");
        CHECK_STR(fakeRunsText(rig.host->selection(rig.a)), "[3,5)", "the moved tracks selected");
        CHECK(rig.host->focusItem(rig.a) == std::optional<size_t>(3), "and the first focused");
        CHECK_EQ(rig.host->undoDepth(rig.a), 1, "one undo point");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "local drop: a Move inside the playlist to the end";
        Rig rig;
        [rig.commands receiveCapture:[rig.commands captureIndices:indicesOf({1, 2})] atInsertionIndex:-1 move:YES];
        CHECK_STR(rig.host->callLog(), "undoBackup A; reorderItems A 0 3 4 5 6 7 8 9 1 2; setFocusItem A 8; setSelection A [8,10)",
                  "a negative index: the end");
        Rig past;
        [past.commands receiveCapture:[past.commands captureIndices:indicesOf({1, 2})] atInsertionIndex:99 move:YES];
        CHECK_STR(listed(*past.host, past.a), "a0 a3 a4 a5 a6 a7 a8 a9 a1 a2", "past the end: the end");
    }

    {
        g_context = "local drop: a Move inside the playlist after a tab move";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({1, 2})];
        rig.host->movePlaylist(rig.a, 1);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands receiveCapture:capture atInsertionIndex:5 move:YES];
        CHECK_STR(listed(*rig.host, rig.a), "a0 a3 a4 a1 a2 a5 a6 a7 a8 a9", "the playlist found by ref: reordered");
        CHECK_STR(listed(*rig.host, rig.b), "b0 b1 b2 b3 b4 b5", "the one at its old number untouched");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "local drop: a reorder lock (D36)";
        Rig rig;
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Reorder);
        rig.host->logLockReads = true;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({1, 2})];
        [rig.commands receiveCapture:capture atInsertionIndex:5 move:YES];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 4", "a Move does nothing: the lock read, and no write");
        CHECK(rig.state->logged.empty(), "and logs nothing");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "unchanged");

        rig.host->calls.clear();
        [rig.commands receiveCapture:capture atInsertionIndex:5 move:NO];
        CHECK_STR(rig.host->callLog(),
                  "lockMask A -> 4; lockMask A -> 4; undoBackup A; setSelection A none; insertTracks A at=5 n=2 select=1 -> 5; "
                  "setFocusItem A 5",
                  "Option-copy asks only the add lock: copied");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a1 a2 a5 a6 a7 a8 a9", "the copies before a5");
    }

    {
        g_context = "local drop: Option-copy inside the playlist";
        Rig rig;
        rig.host->setSelection(rig.a, {{8, 10}});
        rig.host->calls.clear();
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({0, 1})];
        [rig.commands receiveCapture:capture atInsertionIndex:5 move:NO];
        CHECK_STR(rig.host->callLog(), "undoBackup A; setSelection A none; insertTracks A at=5 n=2 select=1 -> 5; setFocusItem A 5",
                  "an undo point, the selection cleared, the tracks inserted and selected, the first focused");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a0 a1 a5 a6 a7 a8 a9", "copies before a5, the originals kept");
        CHECK_STR(fakeRunsText(rig.host->selection(rig.a)), "[5,7)", "only the copies selected");
        CHECK(rig.host->focusItem(rig.a) == std::optional<size_t>(5), "the first copy focused");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "local drop: the source edited during the drag, inside the playlist";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3})];
        rig.host->insertTracks(rig.a, 0, fakeAlbumTracks(1, 1, "x"));
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands receiveCapture:capture atInsertionIndex:8 move:YES];
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0], "[SimPlaylist] source changed during the drag; tracks copied, not moved",
                      "the indices name other tracks now: logged");
        }
        CHECK_STR(rig.host->callLog(), "undoBackup A; setSelection A none; insertTracks A at=8 n=2 select=1 -> 8; setFocusItem A 8",
                  "and copied instead, with no reorder");
        CHECK_STR(listed(*rig.host, rig.a), "x0 a0 a1 a2 a3 a4 a5 a6 a2 a3 a7 a8 a9", "what was dragged, copied");

        Rig removed;
        capture = [removed.commands captureIndices:indicesOf({2, 3})];
        removed.host->removeTracks(removed.a, 0, 1);
        pumped(*removed.host);
        [removed.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK_STR(listed(*removed.host, removed.a), "a2 a3 a1 a2 a3 a4 a5 a6 a7 a8 a9", "a track removed above them: copied");
    }

    {
        g_context = "local drop: a Move to another playlist";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3, 4})];
        showActive(rig, rig.b);
        rig.host->logLockReads = true;
        [rig.commands receiveCapture:capture atInsertionIndex:2 move:YES];
        CHECK_STR(rig.host->callLog(),
                  "lockMask B -> 0; lockMask B -> 0; undoBackup B; setSelection B none; insertTracks B at=2 n=3 select=1 -> 2; "
                  "setFocusItem B 2; lockMask A -> 0; undoBackup A; removeItems A [2,5)",
                  "the plan's lock read, the insert with its add lock, then the source's remove lock, undo point and removal");
        CHECK_STR(listed(*rig.host, rig.b), "b0 b1 a2 a3 a4 b2 b3 b4 b5", "in the destination");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a5 a6 a7 a8 a9", "out of the source");
        CHECK_STR(fakeRunsText(rig.host->selection(rig.b)), "[2,5)", "selected in the destination");
        CHECK(rig.host->focusItem(rig.b) == std::optional<size_t>(2), "the first focused");
        CHECK(rig.state->logged.empty(), "nothing logged");

        CHECK(rig.host->undoRestore(rig.b), "an undo point on the destination");
        CHECK_STR(listed(*rig.host, rig.b), "b0 b1 b2 b3 b4 b5", "which takes the insert back");
        CHECK(rig.host->undoRestore(rig.a), "and one on the source");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "which puts the tracks back");
    }

    {
        g_context = "local drop: a Move between two panels";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({0, 9})];
        const auto other = std::make_shared<PanelState>();
        other->showing = rig.b;
        PlaylistCommands *otherCommands = makeCommands(rig.host, other);
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->calls.clear();
        [otherCommands receiveCapture:capture atInsertionIndex:-1 move:YES];
        CHECK_STR(rig.host->callLog(),
                  "undoBackup B; setSelection B none; insertTracks B at=6 n=2 select=1 -> 6; setFocusItem B 6; "
                  "undoBackup A; removeItems A [0,1) [9,10)",
                  "one panel's capture, dropped through the other's commands: appended, and the source's two runs removed");
        CHECK_STR(listed(*rig.host, rig.b), "b0 b1 b2 b3 b4 b5 a0 a9", "at the end of the destination");
        CHECK_STR(listed(*rig.host, rig.a), "a1 a2 a3 a4 a5 a6 a7 a8", "out of the source");
    }

    {
        // S43, K1: both ways across the Browser, and inside it.
        const char *const kCopied = "[SimPlaylist] nothing is moved out of or into the Browser; tracks copied, not moved";
        g_context = "local drop: a Move out of the Browser copies";
        Rig rig;
        rig.host->browsing = true;
        rig.host->roles = {{rig.a, PlaylistRole::Browser}};
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3})];
        showActive(rig, rig.b);
        rig.host->logLockReads = true;
        [rig.commands receiveCapture:capture atInsertionIndex:2 move:YES];
        CHECK_STR(rig.host->callLog(),
                  "lockMask B -> 0; lockMask B -> 0; undoBackup B; setSelection B none; insertTracks B at=2 n=2 select=1 -> 2; "
                  "setFocusItem B 2",
                  "inserted as any drop is, and the source not touched: no lock read, no undo point, no removal");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "the Browser whole");
        CHECK_STR(listed(*rig.host, rig.b), "b0 b1 a2 a3 b2 b3 b4 b5", "the tracks in B");
        CHECK(rig.state->logged.size() == 1 && rig.state->logged[0] == kCopied, "said once");

        g_context = "local drop: a Move into the Browser copies";
        Rig into;
        into.host->browsing = true;
        into.host->roles = {{into.b, PlaylistRole::Browser}};
        capture = [into.commands captureIndices:indicesOf({0, 9})];
        showActive(into, into.b);
        [into.commands receiveCapture:capture atInsertionIndex:-1 move:YES];
        CHECK_STR(listed(*into.host, into.b), "b0 b1 b2 b3 b4 b5 a0 a9", "the tracks in the Browser");
        CHECK_STR(listed(*into.host, into.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "and still in the source");
        CHECK(into.state->logged.size() == 1 && into.state->logged[0] == kCopied, "said once");

        g_context = "local drop: Option-copy into the Browser, and a Move its lock refuses";
        into.state->logged.clear();
        [into.commands receiveCapture:capture atInsertionIndex:0 move:NO];
        CHECK_EQ(into.host->itemCount(into.b), 10, "copied");
        CHECK(into.state->logged.empty(), "a copy was asked for: nothing to say");
        into.host->setLockMask(into.b, (uint32_t)LockFilter::Add);
        [into.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK(into.state->logged.size() == 1 && into.state->logged[0] == "[SimPlaylist] Playlist drop: destination is locked",
              "nothing went in: only the lock's line");

        g_context = "local drop: a Move inside the Browser reorders";
        Rig inside;
        inside.host->browsing = true;
        inside.host->roles = {{inside.a, PlaylistRole::Browser}};
        [inside.commands receiveCapture:[inside.commands captureIndices:indicesOf({1, 2})] atInsertionIndex:5 move:YES];
        CHECK_STR(listed(*inside.host, inside.a), "a0 a3 a4 a1 a2 a5 a6 a7 a8 a9", "reordered, nothing gone");
        CHECK(inside.state->logged.empty(), "nothing logged");

        g_context = "local drop: across the former Browser with Browsing off (mode 0)";
        Rig off;
        off.host->roles = {{off.a, PlaylistRole::Browser}};
        capture = [off.commands captureIndices:indicesOf({2, 3})];
        showActive(off, off.b);
        [off.commands receiveCapture:capture atInsertionIndex:2 move:YES];
        CHECK_STR(listed(*off.host, off.a), "a0 a1 a4 a5 a6 a7 a8 a9", "moved out, as from any playlist");
        CHECK(off.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "local drop: identical tracks, tabs reordered (D18)";
        Rig rig;
        const PlaylistRef c = rig.host->createPlaylist("C", fakeAlbumTracks(10, 5, "a"));
        pumped(*rig.host);
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3, 4})];
        rig.host->movePlaylist(c, 0);
        showActive(rig, rig.b);
        [rig.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK_STR(rig.host->callLog(),
                  "undoBackup B; setSelection B none; insertTracks B at=0 n=3 select=1 -> 0; setFocusItem B 0; "
                  "undoBackup A; removeItems A [2,5)",
                  "removed from the playlist they came from, found by ref");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a5 a6 a7 a8 a9", "out of A");
        CHECK_STR(listed(*rig.host, c), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "C, with the same tracks at A's old number, untouched");
        CHECK(rig.state->logged.empty(), "nothing logged");

        Rig onto;
        const PlaylistRef same = onto.host->createPlaylist("C", fakeAlbumTracks(10, 5, "a"));
        pumped(*onto.host);
        capture = [onto.commands captureIndices:indicesOf({2, 3, 4})];
        showActive(onto, same);
        [onto.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK_STR(onto.host->callLog(),
                  "undoBackup C; setSelection C none; insertTracks C at=0 n=3 select=1 -> 0; setFocusItem C 0; "
                  "undoBackup A; removeItems A [2,5)",
                  "dropped on C, which holds the same tracks at the same places: still a Move from A, not a reorder of C");
        CHECK_STR(listed(*onto.host, same), "a2 a3 a4 a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "inserted into C");
        CHECK_STR(listed(*onto.host, onto.a), "a0 a1 a5 a6 a7 a8 a9", "out of A");
    }

    {
        g_context = "local drop: the source deleted during the drag";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({0, 1, 2})];
        rig.host->activate(rig.b);
        rig.host->removePlaylist(rig.a);
        showActive(rig, rig.b);
        [rig.commands receiveCapture:capture atInsertionIndex:1 move:YES];
        CHECK_STR(rig.host->callLog(), "undoBackup B; setSelection B none; insertTracks B at=1 n=3 select=1 -> 1; setFocusItem B 1",
                  "inserted, and nothing removed");
        CHECK_STR(listed(*rig.host, rig.b), "b0 a0 a1 a2 b1 b2 b3 b4 b5", "the tracks copied");
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0], "[SimPlaylist] source changed during the drag; tracks copied, not moved", "logged");
        }
    }

    {
        g_context = "local drop: the source edited during the drag, another playlist";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({4, 5})];
        showActive(rig, rig.b);
        rig.host->removeTracks(rig.a, 0, 1);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands receiveCapture:capture atInsertionIndex:-1 move:YES];
        CHECK_STR(rig.host->callLog(), "undoBackup B; setSelection B none; insertTracks B at=6 n=2 select=1 -> 6; setFocusItem B 6",
                  "appended at the count then, and nothing removed");
        CHECK_STR(listed(*rig.host, rig.a), "a1 a2 a3 a4 a5 a6 a7 a8 a9", "the source as the edit left it");
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0], "[SimPlaylist] source changed during the drag; tracks copied, not moved", "logged");
        }
    }

    {
        g_context = "local drop: the source changed inside the insert's callbacks";
        struct Change {
            const char *name;
            std::function<void(Rig &)> make;
            const char *line;
        };
        const std::vector<Change> changes = {
            {"edited", [](Rig &r) { r.host->removeTracks(r.a, 0, 1); },
             "[SimPlaylist] source changed during the drag; tracks copied, not moved"},
            {"removed", [](Rig &r) { r.host->removePlaylist(r.a); },
             "[SimPlaylist] source changed during the drag; tracks copied, not moved"},
            {"locked", [](Rig &r) { r.host->setLockMask(r.a, (uint32_t)LockFilter::Remove); },
             "[SimPlaylist] source is locked for removal; tracks copied, not moved"},
        };
        for (const Change &change : changes) {
            g_context = std::string("local drop: the source ") + change.name + " inside the insert's callbacks";
            Rig rig;
            SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3})];
            showActive(rig, rig.b);
            Rig *at = &rig;
            const std::function<void(Rig &)> make = change.make;
            rig.host->duringInsert = [at, make] { make(*at); };
            [rig.commands receiveCapture:capture atInsertionIndex:0 move:YES];
            rig.host->duringInsert = nullptr;
            CHECK_STR(rig.host->callLog(),
                      "undoBackup B; setSelection B none; insertTracks B at=0 n=2 select=1 -> 0; setFocusItem B 0",
                      "inserted, and nothing removed");
            CHECK_STR(listed(*rig.host, rig.b), "a2 a3 b0 b1 b2 b3 b4 b5", "the tracks copied");
            CHECK_EQ(rig.state->logged.size(), 1, "one line");
            if (rig.state->logged.size() == 1) CHECK_STR(rig.state->logged[0], change.line, "logged");
        }
    }

    {
        g_context = "local drop: the read-back misses";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3})];
        showActive(rig, rig.b);
        Rig *at = &rig;
        rig.host->duringInsert = [at] { at->host->removeTracks(at->b, 0, 1); };
        [rig.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        rig.host->duringInsert = nullptr;
        CHECK_STR(rig.host->callLog(), "undoBackup B; setSelection B none; insertTracks B at=0 n=2 select=1 -> 0; setFocusItem B 0",
                  "nothing removed");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "the source untouched");
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0],
                      "[SimPlaylist] dropped tracks not found where they were inserted; tracks copied, not moved",
                      "the inserted tracks aren't where the insert said: logged, and the source isn't read");
        }
    }

    {
        g_context = "local drop: a lock on the destination";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3})];
        showActive(rig, rig.b);
        rig.host->setLockMask(rig.b, (uint32_t)LockFilter::Add);
        rig.host->logLockReads = true;
        [rig.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK_STR(rig.host->callLog(), "lockMask B -> 1; lockMask B -> 1", "the lock read, and no write");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "nothing went in, so nothing came out");
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0], "[SimPlaylist] Playlist drop: destination is locked", "logged");
        }

        Rig same;
        same.host->setLockMask(same.a, (uint32_t)LockFilter::Add);
        capture = [same.commands captureIndices:indicesOf({2, 3})];
        same.host->insertTracks(same.a, 0, fakeAlbumTracks(1, 1, "x"));
        pumped(*same.host);
        same.host->calls.clear();
        [same.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK_STR(same.host->callLog(), "", "a Move inside the playlist whose tracks moved, under an add lock: no write");
        CHECK_EQ(same.state->logged.size(), 2, "two lines");
        if (same.state->logged.size() == 2) {
            CHECK_STR(same.state->logged[0], "[SimPlaylist] source changed during the drag; tracks copied, not moved",
                      "first the fallback to the copy");
            CHECK_STR(same.state->logged[1], "[SimPlaylist] Playlist drop: destination is locked", "then its lock");
        }
    }

    {
        g_context = "local drop: a lock on the source";
        Rig rig;
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Remove);
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3})];
        CHECK_STR(captureText(*rig.host, capture), "A at 2 3: a2 a3", "a capture asks no lock");
        showActive(rig, rig.b);
        rig.host->logLockReads = true;
        [rig.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK_STR(rig.host->callLog(),
                  "lockMask B -> 0; lockMask B -> 0; undoBackup B; setSelection B none; insertTracks B at=0 n=2 select=1 -> 0; "
                  "setFocusItem B 0; lockMask A -> 2",
                  "inserted, then the source's lock read, and no undo point or removal there");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "the source untouched");
        CHECK_EQ(rig.host->undoDepth(rig.a), 0, "no undo point on the source");
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0], "[SimPlaylist] source is locked for removal; tracks copied, not moved", "logged");
        }
    }

    {
        g_context = "local drop: an insert that fails";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3})];
        showActive(rig, rig.b);
        rig.host->failInserts = true;
        [rig.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK_STR(rig.host->callLog(), "undoBackup B; setSelection B none; insertTracks B at=0 n=2 select=1 -> failed",
                  "no focus set, and nothing read back or removed");
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "nothing went in, so nothing came out");
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0], "[SimPlaylist] Inserting 2 dropped tracks failed", "logged with the count");
        }
    }

    {
        g_context = "local drop: the gate";
        Rig rig;
        SimPlaylistDragCapture *capture = [rig.commands captureIndices:indicesOf({2, 3})];
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->calls.clear();
        rig.host->logLockReads = true;
        [rig.commands receiveCapture:capture atInsertionIndex:0 move:YES];
        CHECK_STR(rig.host->callLog(), "", "the panel trails the active playlist: nothing, not even a lock read");
        rig.state->showing = std::nullopt;
        [rig.commands receiveCapture:capture atInsertionIndex:0 move:NO];
        CHECK_STR(rig.host->callLog(), "", "nothing on screen: nothing");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "local drop: a capture with no tracks, or no source";
        Rig rig;
        rig.host->logLockReads = true;
        [rig.commands receiveCapture:[[SimPlaylistDragCapture alloc] initWithCapture:DragCapture()] atInsertionIndex:0 move:YES];
        CHECK_STR(rig.host->callLog(), "", "no tracks: nothing");

        DragCapture sourceless;
        sourceless.tracks = rig.host->tracksAt(rig.a, {2, 3});
        sourceless.indices = {2, 3};
        rig.host->logLockReads = false;
        [rig.commands receiveCapture:[[SimPlaylistDragCapture alloc] initWithCapture:sourceless] atInsertionIndex:0 move:YES];
        CHECK_STR(rig.host->callLog(), "undoBackup A; setSelection A none; insertTracks A at=0 n=2 select=1 -> 0; setFocusItem A 0",
                  "no source: not the same playlist, so inserted, and nothing removed");
        CHECK_STR(listed(*rig.host, rig.a), "a2 a3 a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "copied");
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0], "[SimPlaylist] source changed during the drag; tracks copied, not moved", "logged");
        }
    }

    {
        g_context = "paths drop";
        Rig rig;
        rig.host->logLockReads = true;
        [rig.commands insertPaths:@[@"file:///m/b/02.flac", @"file:///m/a/01.flac", @"mac-volume://v/m/03.flac"]
                 atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 0; importPaths A at=2 n=3",
                  "the add lock read as it lands, then the import, at the drop's index");
        CHECK_EQ(rig.host->pendingImports.size(), 1, "one import waits");
        if (rig.host->pendingImports.size() == 1) {
            const FakeImport &import = rig.host->pendingImports[0];
            CHECK(!import.urls, "as paths");
            CHECK(import.ref == rig.a, "for the playlist on screen, by ref");
            CHECK_STR(importItems(import), "file:///m/b/02.flac | file:///m/a/01.flac | mac-volume://v/m/03.flac",
                      "the paths as given: the host's import sorts them");
            CHECK(!import.keepOrder, "sorted");
        }
        CHECK_STR(listed(*rig.host, rig.a), "a0 a1 a2 a3 a4 a5 a6 a7 a8 a9", "nothing yet: the read runs in the background");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "paths drop: a negative index is the end";
        Rig rig;
        [rig.commands insertPaths:@[@"file:///m/a/01.flac"] atInsertionIndex:-1];
        CHECK_STR(rig.host->callLog(), "importPaths A at=end n=1", "nullopt, not a place");
        CHECK(rig.host->pendingImports.size() == 1 && !rig.host->pendingImports[0].at, "appended");
    }

    {
        g_context = "paths drop: the add lock, read when the drop lands";
        Rig rig;
        rig.host->logLockReads = true;
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Add);
        [rig.commands insertPaths:@[@"file:///m/a/01.flac"] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 1", "the lock read, and no import");
        CHECK(rig.host->pendingImports.empty(), "nothing waits");
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0], "[SimPlaylist] Cross-playlist drop: destination is locked", "logged");
        }

        rig.host->calls.clear();
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Remove | (uint32_t)LockFilter::Reorder);
        [rig.commands insertPaths:@[@"file:///m/a/01.flac"] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 6; importPaths A at=2 n=1",
                  "the lock lifted for adds since: read again, so the next drop imports");
    }

    {
        g_context = "paths drop: the gate, and nothing to drop";
        Rig rig;
        rig.host->logLockReads = true;
        [rig.commands insertPaths:@[] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "", "no paths: nothing, not even a lock read");
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands insertPaths:@[@"file:///m/a/01.flac"] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "", "the panel trails the active playlist: nothing, not even a lock read");
        rig.state->showing = std::nullopt;
        [rig.commands insertPaths:@[@"file:///m/a/01.flac"] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "", "nothing on screen: nothing");
        CHECK(rig.host->pendingImports.empty(), "nothing waits");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "URL drop";
        Rig rig;
        rig.host->logLockReads = true;
        NSArray<NSURL *> *urls = @[
            [NSURL fileURLWithPath:@"/Music/An Album/02 Two.flac"],
            [NSURL URLWithString:@"/Music/An%20Album/01%20One.flac"],
            [NSURL URLWithString:@"https://example.com/a.mp3?sig=a%2Fb"],
        ];
        [rig.commands importURLs:urls atInsertionIndex:2 keepOrder:NO];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 0; importURLs A at=2 n=3 keepOrder=0",
                  "the add lock read as it lands, then the import, at the drop's index");
        CHECK_EQ(rig.host->pendingImports.size(), 1, "one import waits");
        if (rig.host->pendingImports.size() == 1) {
            const FakeImport &import = rig.host->pendingImports[0];
            CHECK(import.urls, "as URLs");
            CHECK(import.ref == rig.a, "for the playlist on screen, by ref");
            CHECK_STR(importItems(import),
                      "file:///Music/An%20Album/02%20Two.flac | /Music/An%20Album/01%20One.flac | "
                      "https://example.com/a.mp3?sig=a%2Fb",
                      "each URL as its absoluteString, in the order given: the host's import sorts them");
            CHECK(!import.keepOrder, "sorted");
        }
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "URL drop: keepOrder passes through";
        Rig rig;
        NSArray<NSURL *> *urls = @[[NSURL URLWithString:@"tidal://track/2"], [NSURL URLWithString:@"tidal://track/1"]];
        [rig.commands importURLs:urls atInsertionIndex:4 keepOrder:YES];
        CHECK_STR(rig.host->callLog(), "importURLs A at=4 n=2 keepOrder=1", "kept in order");
        CHECK(rig.host->pendingImports.size() == 1 && rig.host->pendingImports[0].keepOrder, "the import keeps the order");
        if (rig.host->pendingImports.size() == 1) {
            CHECK_STR(importItems(rig.host->pendingImports[0]), "tidal://track/2 | tidal://track/1", "as given");
        }
    }

    {
        g_context = "URL drop: a negative index is the end";
        Rig rig;
        [rig.commands importURLs:@[[NSURL fileURLWithPath:@"/Music/x.flac"]] atInsertionIndex:-1 keepOrder:NO];
        CHECK_STR(rig.host->callLog(), "importURLs A at=end n=1 keepOrder=0", "nullopt, not a place");
        CHECK(rig.host->pendingImports.size() == 1 && !rig.host->pendingImports[0].at, "appended");
    }

    {
        g_context = "URL drop: the add lock, read when the drop lands";
        Rig rig;
        rig.host->logLockReads = true;
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Add);
        [rig.commands importURLs:@[[NSURL fileURLWithPath:@"/Music/x.flac"]] atInsertionIndex:2 keepOrder:YES];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 1", "the lock read, and no import");
        CHECK(rig.host->pendingImports.empty(), "nothing waits");
        CHECK(rig.state->logged.empty(), "nothing logged, as before");

        rig.host->calls.clear();
        rig.host->setLockMask(rig.a, 0);
        [rig.commands importURLs:@[[NSURL fileURLWithPath:@"/Music/x.flac"]] atInsertionIndex:2 keepOrder:YES];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 0; importURLs A at=2 n=1 keepOrder=1",
                  "the lock gone since: read again, so the next drop imports");
    }

    {
        g_context = "URL drop: the gate, and nothing to drop";
        Rig rig;
        rig.host->logLockReads = true;
        [rig.commands importURLs:@[] atInsertionIndex:2 keepOrder:NO];
        CHECK_STR(rig.host->callLog(), "", "no URLs: nothing, not even a lock read");
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands importURLs:@[[NSURL fileURLWithPath:@"/Music/x.flac"]] atInsertionIndex:2 keepOrder:NO];
        CHECK_STR(rig.host->callLog(), "", "the panel trails the active playlist: nothing, not even a lock read");
        CHECK(rig.host->pendingImports.empty(), "nothing waits");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "locations drop";
        Rig rig;
        rig.host->logLockReads = true;
        [rig.commands insertLocations:@[@"file://x0", @"file://x1", @"file://x0"] subsongs:@[@0, @2, @1] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(),
                  "lockMask A -> 0; undoBackup A; setSelection A none; insertTracks A at=2 n=3 select=1 -> 2; "
                  "setFocusItem A 2",
                  "the add lock read as it lands, then an undo point, the selection cleared, the insert, the first focused");
        CHECK_STR(listedWithSubsongs(*rig.host, rig.a, 2, 3), "file://x0#0 file://x1#2 file://x0#1",
                  "as they are: the order and each subsong exact, one file twice");
        CHECK_STR(listed(*rig.host, rig.a).substr(0, 5), "a0 a1", "before the track at the index");
        CHECK_STR(runsOf([rig.commands hostSelection]), "[2,5)", "only what went in is selected");
        CHECK_EQ([rig.commands hostFocus], 2, "the first focused");
        CHECK_EQ(rig.host->undoDepth(rig.a), 1, "one undo point");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "locations drop: a negative index is the end";
        Rig rig;
        [rig.commands insertLocations:@[@"file://x0"] subsongs:@[@0] atInsertionIndex:-1];
        CHECK_STR(rig.host->callLog(), "undoBackup A; setSelection A none; insertTracks A at=10 n=1 select=1 -> 10; "
                                       "setFocusItem A 10",
                  "appended: the end worked out before the undo point, as the local drop's insert does");
        CHECK_STR(listedWithSubsongs(*rig.host, rig.a, 10, 1), "file://x0#0", "at the end");
    }

    {
        g_context = "locations drop: the add lock, read when the drop lands";
        Rig rig;
        rig.host->logLockReads = true;
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Add | (uint32_t)LockFilter::Remove);
        [rig.commands insertLocations:@[@"file://x0"] subsongs:@[@0] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 3", "the lock read, and no write: no undo point either");
        CHECK(rig.state->logged.empty(), "nothing logged, as before");
        CHECK_EQ(rig.host->undoDepth(rig.a), 0, "no undo point");

        rig.host->calls.clear();
        rig.host->setLockMask(rig.a, (uint32_t)LockFilter::Remove);
        [rig.commands insertLocations:@[@"file://x0"] subsongs:@[@0] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "lockMask A -> 2; undoBackup A; setSelection A none; "
                                       "insertTracks A at=2 n=1 select=1 -> 2; setFocusItem A 2",
                  "adds allowed since: read again, so the next drop inserts");
    }

    {
        g_context = "locations drop: the gate, and what doesn't pair";
        Rig rig;
        rig.host->logLockReads = true;
        [rig.commands insertLocations:@[] subsongs:@[] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "", "no locations: nothing, not even a lock read");
        [rig.commands insertLocations:@[@"file://x0", @"file://x1"] subsongs:@[@0] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "", "more paths than subsongs: nothing");
        rig.host->activate(rig.b);
        pumped(*rig.host);
        rig.host->calls.clear();
        [rig.commands insertLocations:@[@"file://x0"] subsongs:@[@0] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "", "the panel trails the active playlist: nothing, not even a lock read");
        CHECK(rig.state->logged.empty(), "nothing logged");
    }

    {
        g_context = "locations drop: an insert that fails";
        Rig rig;
        rig.host->failInserts = true;
        [rig.commands insertLocations:@[@"file://x0", @"file://x1"] subsongs:@[@0, @0] atInsertionIndex:2];
        CHECK_STR(rig.host->callLog(), "undoBackup A; setSelection A none; insertTracks A at=2 n=2 select=1 -> failed",
                  "no focus set");
        CHECK_EQ(rig.state->logged.size(), 1, "one line");
        if (rig.state->logged.size() == 1) {
            CHECK_STR(rig.state->logged[0], "[SimPlaylist] Inserting 2 dropped tracks failed", "logged with the count");
        }
    }

    {
        g_context = "the hop defaults to the main queue";
        const auto host = std::make_shared<FakePlaylistHost>();
        const PlaylistRef a = host->createPlaylist("A", fakeAlbumTracks(4, 4, "m"));
        host->activate(a);
        pumped(*host);
        const auto state = std::make_shared<PanelState>();
        state->showing = a;
        PlaylistCommands *commands = [[PlaylistCommands alloc] initWithHost:host
            playlist:^std::optional<PlaylistRef> {
                return state->showing;
            }
            hop:nil
            log:nil];
        [commands pushSelection:indicesOf({1}) focusAfterHop:focusOf(state)];
        CHECK_STR(host->callLog(), "", "nothing before the hop");
        for (int turn = 0; turn < 100 && host->calls.empty(); turn++) {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
        }
        CHECK_STR(host->callLog(), "setSelection A [1,2)", "pushed from the main queue");
    }

    }
    TEST_MAIN_END();
}
