//
//  RoleReadsTests.cpp
//  foo_simplaylist_mac
//
//  RoleReads.h over a fake that logs its reads. The band's stale-label rule (K18, D238): the origin's label only
//  while the playlist holds the list it was written with, by count and then order hash, and plain otherwise; the order
//  hash read only at a matching count; nothing but the mode in mode 0. From W18b a list known held reads no order hash, and
//  one a hash finds held is noted (RoleListMemo.h). The echo's rows (p7-design W17, D225): which
//  Browser row a panel marks while Now Playing plays, for each way it can't, and what each case reads: Browsing off reads
//  the mode alone, nothing playing the playing item's place and nothing more, and the handle reads come only once
//  everything else says yes. 
//

#include "simplaylist/RoleReads.h"
#include "TestHarness.h"

#include <optional>
#include <string>
#include <utility>
#include <vector>

using namespace jl::simplaylist;

namespace {

// Playlist 2 is the Browser and 5 Now Playing, both their roles' owners; Now Playing plays its item 3, which it was
// filled with from the Browser's Show 77, holding the same 10 tracks.
struct FakeReads {
    bool on = true;
    std::optional<std::pair<size_t, size_t>> playing = std::make_pair(size_t(5), size_t(3));
    std::optional<size_t> browser = 2;
    std::optional<size_t> nowPlaying = 5;
    std::optional<jl::router::Origin> browserOrigin;
    std::optional<jl::router::Origin> nowPlayingOrigin;
    size_t browserCount = 10;
    uint64_t browserOrder = 0;  // the list the Browser holds; FakeReads() makes it the one its origin records
    bool known = false;         // W18b: whether the memo knows the Browser holds its origin's list
    bool radio = false;         // S50: whether it held its origin's radio and no track came or went since
    bool same = true;
    std::vector<std::string> log;

    FakeReads() {
        jl::router::Origin shown;
        shown.label = "Test Album";
        shown.gen = 77;
        shown.hasList = true;
        shown.count = 10;
        shown.order = 0x1234;
        browserOrder = shown.order;
        browserOrigin = shown;
        jl::router::Origin played = shown;
        played.via = std::string(jl::router::kViaBrowser);
        nowPlayingOrigin = played;
    }

    bool browsingOn() {
        log.push_back("mode");
        return on;
    }
    std::optional<std::pair<size_t, size_t>> playingItem() {
        log.push_back("playing");
        return playing;
    }
    std::optional<size_t> find(jl::router::Role role) {
        log.push_back(role == jl::router::Role::Browser ? "find:browser" : "find:nowplaying");
        return role == jl::router::Role::Browser ? browser : nowPlaying;
    }
    std::optional<jl::router::Origin> origin(size_t playlist) {
        log.push_back("origin:" + std::to_string(playlist));
        if (browser && playlist == *browser) return browserOrigin;
        if (nowPlaying && playlist == *nowPlaying) return nowPlayingOrigin;
        return std::nullopt;
    }
    size_t itemCount(size_t playlist) {
        log.push_back("count:" + std::to_string(playlist));
        return browser && playlist == *browser ? browserCount : 0;
    }
    uint64_t orderHash(size_t playlist) {
        log.push_back("order:" + std::to_string(playlist));
        return browser && playlist == *browser ? browserOrder : 0;
    }
    bool knownHeld(size_t playlist, const jl::router::Origin &) {
        log.push_back("known:" + std::to_string(playlist));
        return known;
    }
    void noteHeld(size_t playlist, const jl::router::Origin &) { log.push_back("note:" + std::to_string(playlist)); }
    bool knownRadio(size_t playlist, const jl::router::Origin &) {
        log.push_back("radio:" + std::to_string(playlist));
        return radio;
    }
    void noteRadio(size_t playlist, const jl::router::Origin &) { log.push_back("noteradio:" + std::to_string(playlist)); }
    bool sameTrack(size_t a, size_t b, size_t item) {
        log.push_back("same:" + std::to_string(a) + "," + std::to_string(b) + "," + std::to_string(item));
        return same;
    }
};

std::string joined(const std::vector<std::string> &log) {
    std::string said;
    for (const std::string &entry : log) said += (said.empty() ? "" : " ") + entry;
    return said;
}

#define CHECK_LOG(reads, expected, what)                                                                              \
    do {                                                                                                              \
        g_checks++;                                                                                                   \
        const std::string chk_a = joined((reads).log);                                                                \
        if (chk_a != (expected)) {                                                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: read \"%s\", expected \"%s\"", what, chk_a.c_str(), std::string(expected).c_str()); \
        }                                                                                                             \
    } while (0)

const char *kAllReads = "mode playing find:nowplaying find:browser origin:5 origin:2 count:2 same:2,5,3";

}  // namespace

int main() {
    g_context = "the band's label";
    {
        FakeReads reads;
        CHECK(heldLabel(reads, 2) == "Test Album", "the Browser holds its origin's list: its label");
        CHECK_LOG(reads, "mode origin:2 count:2 known:2 order:2 note:2",
                  "the origin, the count, the memo, then the order hash, and the list held noted");
    }
    {
        FakeReads reads;
        reads.known = true;
        CHECK(heldLabel(reads, 2) == "Test Album", "a list known held (W18b): its label");
        CHECK_LOG(reads, "mode origin:2 count:2 known:2", "with no order hash, and nothing noted");
    }
    {
        FakeReads reads;
        reads.known = true;
        reads.browserOrigin->label.clear();
        CHECK(heldLabel(reads, 2).empty(), "a list known held with no label: none");
    }
    {
        FakeReads reads;
        reads.on = false;
        CHECK(heldLabel(reads, 2).empty(), "mode 0: none");
        CHECK_LOG(reads, "mode", "with nothing read but the mode (3.12)");
    }
    {
        FakeReads reads;
        reads.browserOrigin = std::nullopt;
        CHECK(heldLabel(reads, 2).empty(), "no origin: none, so plain \"Browser\"");
        CHECK_LOG(reads, "mode origin:2", "and nothing more read");
    }
    {
        FakeReads reads;
        reads.browserOrigin->hasList = false;
        CHECK(heldLabel(reads, 2).empty(), "an origin that records no list: none");
        CHECK_LOG(reads, "mode origin:2", "and nothing more read");
    }
    {
        FakeReads reads;
        reads.browserCount = 11;
        CHECK(heldLabel(reads, 2).empty(), "another count (a track added since the Show): none, never a stale label (K18)");
        CHECK_LOG(reads, "mode origin:2 count:2", "and neither the memo nor the order hash read");
    }
    {
        FakeReads reads;
        reads.browserOrder = 0x4321;
        CHECK(heldLabel(reads, 2).empty(), "the same count in another order (the Browser's undo to a list of as many): none");
        CHECK_LOG(reads, "mode origin:2 count:2 known:2 order:2", "after the memo and the order hash, nothing noted");
    }
    {
        FakeReads reads;
        reads.browserOrigin->label.clear();
        CHECK(heldLabel(reads, 2).empty(), "a held list with no label: none");
    }
    {
        FakeReads reads;
        CHECK(heldLabel(reads, 5).empty(), "Now Playing, emptied since its origin was written: none");
    }

    g_context = "the Browser's radio (S50)";
    {
        FakeReads reads;
        CHECK(heldRadio(reads, 2).empty(), "a list that is no radio");
        CHECK_LOG(reads, "origin:2", "told by its origin alone");
    }
    {
        FakeReads reads;
        reads.browserOrigin->entity = "{GUID}/radio/source://track/1";
        CHECK(heldRadio(reads, 2) == "{GUID}/radio/source://track/1", "a radio, held: its entity");
        CHECK_LOG(reads, "origin:2 radio:2 count:2 known:2 order:2 note:2 noteradio:2",
                  "the entity, then as the label's check, and the radio noted");
    }
    {
        FakeReads reads;
        reads.browserOrigin->entity = "{GUID}/radio/source://track/1";
        reads.browserCount = 11;
        CHECK(heldRadio(reads, 2).empty(), "a radio with a track more is none");
        CHECK_LOG(reads, "origin:2 radio:2 count:2", "with no order hash, and nothing noted");
        reads.browserCount = reads.browserOrigin->count;
        reads.browserOrder = 0x4321;
        CHECK(heldRadio(reads, 2).empty(), "nor another list of as many, an undo's, or a sorted one not known, a restart's");
    }
    {
        FakeReads reads;
        reads.browserOrigin->entity = "{GUID}/radio/source://track/1";
        reads.browserOrder = 0x4321;
        reads.radio = true;
        CHECK(heldRadio(reads, 2) == "{GUID}/radio/source://track/1", "a known one, sorted since: one still");
        CHECK_LOG(reads, "origin:2 radio:2", "with no count and no hash");
        CHECK(heldLabel(reads, 2).empty(), "its label goes with the order, as any list's");
        reads.browserOrigin->entity = "{GUID}";
        CHECK(heldRadio(reads, 2).empty(), "a known one is asked about only for a radio's entity");
    }
    {
        // S52: Back writes an edited list's origin without its text, and an unedited one's as it was, its list recorded.
        FakeReads reads;
        reads.browserOrigin->entity = "{GUID}/radio/source://track/1";
        const jl::router::Origin whole = *reads.browserOrigin;
        reads.browserOrigin = jl::router::detail::withoutText(whole);
        CHECK(heldRadio(reads, 2).empty(), "a radio that was edited before Back: none");
        reads.browserOrigin = whole;
        reads.browserOrder = 0x4321;
        reads.browserOrigin->order = 0x4321;
        CHECK(!heldRadio(reads, 2).empty(), "one that was only sorted: a radio, by its list as recorded anew");
    }
    {
        FakeReads reads;
        reads.browserOrigin = std::nullopt;
        CHECK(heldRadio(reads, 2).empty(), "no origin");
    }

    g_context = "the echo";
    {
        FakeReads reads;
        CHECK(browserEcho(reads, 2) == std::optional<size_t>(3), "the Browser's row at Now Playing's playing item");
        CHECK_LOG(reads, kAllReads, "every read, in order, the handles last");
    }
    {
        FakeReads reads;
        reads.playing = std::make_pair(size_t(5), size_t(0));
        CHECK(browserEcho(reads, 2) == std::optional<size_t>(0), "the first row");
        reads.log.clear();
        reads.playing = std::make_pair(size_t(5), size_t(9));
        CHECK(browserEcho(reads, 2) == std::optional<size_t>(9), "and the last");
    }

    g_context = "Browsing off";
    {
        FakeReads reads;
        reads.on = false;
        CHECK(!browserEcho(reads, 2), "none");
        CHECK_LOG(reads, "mode", "and nothing read but the mode (3.12)");
    }

    g_context = "nothing playing";
    {
        FakeReads reads;
        reads.playing = std::nullopt;
        CHECK(!browserEcho(reads, 2), "none");
        CHECK_LOG(reads, "mode playing", "nothing read past the playing item's place");
    }

    g_context = "the panel's own playlist plays";
    {
        FakeReads reads;
        reads.playing = std::make_pair(size_t(2), size_t(3));
        CHECK(!browserEcho(reads, 2), "the playing row shows there, no echo");
        CHECK_LOG(reads, "mode playing", "and no role read");
    }

    g_context = "another playlist plays";
    {
        FakeReads reads;
        reads.playing = std::make_pair(size_t(7), size_t(3));
        CHECK(!browserEcho(reads, 2), "a user playlist playing: none");
        CHECK_LOG(reads, "mode playing find:nowplaying", "Now Playing's owner read, the Browser's not");
    }
    {
        FakeReads reads;
        reads.nowPlaying = std::nullopt;
        CHECK(!browserEcho(reads, 2), "no Now Playing (removed, or never made): none");
    }

    g_context = "the panel doesn't show the Browser";
    {
        FakeReads reads;
        CHECK(!browserEcho(reads, 4), "a user playlist's panel: none");
        CHECK_LOG(reads, "mode playing find:nowplaying find:browser", "and no origin read");
    }
    {
        FakeReads reads;
        reads.browser = std::nullopt;
        CHECK(!browserEcho(reads, 2), "a tagged copy of the Browser, the owner gone (K15): none");
    }

    g_context = "origins";
    {
        FakeReads reads;
        reads.nowPlayingOrigin = std::nullopt;
        CHECK(!browserEcho(reads, 2), "Now Playing with no origin: none");
        CHECK_LOG(reads, "mode playing find:nowplaying find:browser origin:5", "the Browser's origin not read");
    }
    {
        FakeReads reads;
        reads.browserOrigin = std::nullopt;
        CHECK(!browserEcho(reads, 2), "the Browser with no origin: none");
    }
    {
        FakeReads reads;
        reads.nowPlayingOrigin->gen = 78;
        CHECK(!browserEcho(reads, 2), "Now Playing from another Show (a Show since the Play): none");
        CHECK_LOG(reads, "mode playing find:nowplaying find:browser origin:5 origin:2 count:2", "and no handle read");
    }
    {
        FakeReads reads;
        reads.nowPlayingOrigin->via.clear();
        CHECK(!browserEcho(reads, 2), "Now Playing not filled through the Browser: none");
    }
    {
        FakeReads reads;
        reads.nowPlayingOrigin->gen = 0;
        reads.browserOrigin->gen = 0;
        CHECK(!browserEcho(reads, 2), "generation 0 on both: none");
    }

    g_context = "the Browser's list";
    {
        FakeReads reads;
        reads.browserCount = 9;
        CHECK(!browserEcho(reads, 2), "a count other than its origin's (K18: an undo or an edit since the Show): none");
        CHECK_LOG(reads, "mode playing find:nowplaying find:browser origin:5 origin:2 count:2", "and no handle read");
    }
    {
        FakeReads reads;
        reads.playing = std::make_pair(size_t(5), size_t(10));
        reads.browserOrigin->hasList = false;
        CHECK(!browserEcho(reads, 2), "an item past the Browser's end: none");
    }
    {
        FakeReads reads;
        reads.same = false;
        CHECK(!browserEcho(reads, 2), "another track at that item (a sorted Now Playing, or the same count edited): none");
        CHECK_LOG(reads, kAllReads, "after every read");
    }

    TEST_MAIN_END();
}
