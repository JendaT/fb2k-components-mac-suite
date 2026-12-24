//
//  RoleBandTextTests.cpp
//  foo_simplaylist_mac
//
//  What a bound panel's band says (core/simplaylist/RoleBandText.h, p7-design D224): a guid panel's playlist by its name, kept to
//  one line with UTF-8 whole, and "Playlist not found" once it's gone, neither with a button; a role panel's states
//  (W14): waiting, "Browsing isn't available yet" with no button while Browsing is hidden (D250, P9-D4; "Browsing is off"
//  with [Turn On...] was D226's), a role playlist removed with [Create], and "Browser" or
//  "Now Playing" with a label or plain (K18); W17's: [Save] on those two and on "Playing from ..." (plain "Now Playing"
//  with no label) only when the panel says it can save, "Saved as ...", and the name [Save] gives the new playlist; and
//  each state's name on the probe's line, which never carries the text, and back from it.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/RoleBandText.h"
#include "TestHarness.h"

#include <cstdio>
#include <cstring>
#include <string>

using namespace jl::simplaylist;

namespace {

#define CHECK_STR(actual, expected, what)                                                               \
    do {                                                                                                \
        g_checks++;                                                                                     \
        const std::string chk_a = (actual);                                                             \
        const std::string chk_e = (expected);                                                           \
        if (chk_a != chk_e) {                                                                           \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, chk_a.c_str(), chk_e.c_str()); \
        }                                                                                               \
    } while (0)

}  // namespace

int main() {
    g_context = "name";
    {
        const RoleBandText band = roleBandText(RoleBandState::Name, "Test Playlist");
        CHECK_STR(band.text, "Test Playlist", "the playlist's name, as it is");
        CHECK(band.button.empty(), "no button");
    }
    CHECK_STR(roleBandText(RoleBandState::Name, "").text, "", "an empty name stays empty");
    CHECK_STR(roleBandText(RoleBandState::Name, "Two\nLines").text, "Two Lines", "a line break becomes a space");
    CHECK_STR(roleBandText(RoleBandState::Name, "a\r\nb\tc").text, "a  b c", "each control character one space");
    CHECK_STR(roleBandText(RoleBandState::Name, std::string("x\x7Fy")).text, "x y", "DEL too");
    CHECK_STR(roleBandText(RoleBandState::Name, std::string("nul\0end", 7)).text, "nul end", "a NUL in the name too");
    // U+00E9 and U+266B as UTF-8: every byte of a multibyte sequence is 0x80 or above, so none is touched.
    const std::string accented = "Caf\xC3\xA9 \xE2\x99\xAB";
    CHECK_STR(roleBandText(RoleBandState::Name, accented).text, accented, "UTF-8 passes through whole");
    CHECK_EQ(roleBandText(RoleBandState::Name, accented).text.size(), accented.size(), "byte for byte");

    g_context = "not found";
    {
        const RoleBandText band = roleBandText(RoleBandState::NotFound, "Test Playlist");
        CHECK_STR(band.text, "Playlist not found", "D205's text, whatever name is passed");
        CHECK(band.button.empty(), "no button");
    }
    CHECK_STR(roleBandText(RoleBandState::NotFound, "").text, "Playlist not found", "with none");

    // W14's role states. The ellipsis (U+2026) and the middle dot (U+00B7) as UTF-8.
    g_context = "waiting";
    {
        const RoleBandText band = roleBandText(RoleBandState::Waiting, "anything");
        CHECK_STR(band.text, "", "nothing to say before the mode is known");
        CHECK(band.button.empty(), "no button");
    }

    g_context = "browsing off";
    {
        // U2-2 (design 4.2): Browsing is offered again, so the band says it is off and offers [Turn On...] (D226), which
        // opens Preferences. 2.0 said "Browsing isn't available yet" with no button (D250, P9-D4).
        CHECK(kBrowsingOffered, "Browsing is offered in this build");
        for (const char *passed : {"label", ""}) {
            const RoleBandText band = roleBandText(RoleBandState::BrowsingOff, passed);
            CHECK_STR(band.text, "Browsing is off", "whatever is passed");
            CHECK_STR(band.button, kBandTurnOnTitle, "[Turn On...]");
            CHECK_STR(roleBandText(RoleBandState::BrowsingOff, passed, true).button, kBandTurnOnTitle,
                      "the same with canSave: Browsing off has no [Save]");
        }
        CHECK_STR(kBandTurnOnTitle, "Turn On\xE2\x80\xA6", "[Turn On...] with an ellipsis");
    }

    g_context = "removed";
    {
        const RoleBandText browser = roleBandText(RoleBandState::BrowserRemoved, "");
        CHECK_STR(browser.text, "Browser was removed", "the Browser's");
        CHECK_STR(browser.button, "Create", "[Create]");
        const RoleBandText nowPlaying = roleBandText(RoleBandState::NowPlayingRemoved, "label");
        CHECK_STR(nowPlaying.text, "Now Playing was removed", "Now Playing's, whatever is passed");
        CHECK_STR(nowPlaying.button, kBandCreateTitle, "[Create]");
    }

    g_context = "browser";
    {
        const RoleBandText plain = roleBandText(RoleBandState::Browser, "");
        CHECK_STR(plain.text, "Browser", "with no label, or one naming a list it no longer holds (K18): plain");
        CHECK(plain.button.empty(), "no button unless it can save: an empty Browser");
        CHECK_STR(roleBandText(RoleBandState::Browser, "", true).button, "Save as Playlist", "[Save] when it can (W17)");
        CHECK_STR(roleBandText(RoleBandState::Browser, "Test Album", true).button, kBandSaveTitle, "with a label too");
        CHECK_STR(roleBandText(RoleBandState::Browser, "Test Album", true).text, "Browser \xC2\xB7 Test Album",
                  "the text as without it");
        CHECK_STR(roleBandText(RoleBandState::Browser, "Test Album").text, "Browser \xC2\xB7 Test Album",
                  "the label after a middle dot");
        CHECK_STR(roleBandText(RoleBandState::Browser, "A\nB").text, "Browser \xC2\xB7 A B", "kept to one line");
        CHECK_STR(roleBandText(RoleBandState::Browser, accented).text, "Browser \xC2\xB7 " + accented, "UTF-8 whole");
    }

    g_context = "now playing";
    {
        const RoleBandText plain = roleBandText(RoleBandState::NowPlaying, "");
        CHECK_STR(plain.text, "Now Playing", "plain");
        CHECK(plain.button.empty(), "no button unless it can save");
        CHECK_STR(roleBandText(RoleBandState::NowPlaying, "Test Album", true).button, "Save as Playlist", "[Save] when it can");
        CHECK_STR(roleBandText(RoleBandState::NowPlaying, "Test Album").text, "Now Playing \xC2\xB7 Test Album",
                  "with its label");
    }

    g_context = "playing from";
    {
        const RoleBandText band = roleBandText(RoleBandState::PlayingFrom, "Test Album", true);
        CHECK_STR(band.text, "Playing from Test Album", "D224: while Now Playing plays, its list's label");
        CHECK_STR(band.button, "Save as Playlist", "with [Save]");
        CHECK_STR(roleBandText(RoleBandState::PlayingFrom, "A\nB").text, "Playing from A B", "kept to one line");
        CHECK_STR(roleBandText(RoleBandState::PlayingFrom, accented).text, "Playing from " + accented, "UTF-8 whole");
        const RoleBandText plain = roleBandText(RoleBandState::PlayingFrom, "");
        CHECK_STR(plain.text, "Now Playing", "no label, or one naming a list it no longer holds (K18): plain, never \"from\"");
        CHECK(plain.button.empty(), "no [Save] unless it can save");
    }

    g_context = "saved";
    {
        const RoleBandText band = roleBandText(RoleBandState::Saved, "Test Album", true);
        CHECK_STR(band.text, "Saved as Test Album", "the note after [Save], with the new playlist's name");
        CHECK(band.button.empty(), "and no button, whatever canSave says");
        CHECK_STR(roleBandText(RoleBandState::Saved, "Browser copy").text, "Saved as Browser copy", "a fallback name");
        CHECK_STR(roleBandText(RoleBandState::Saved, "x\ty").text, "Saved as x y", "kept to one line");
    }

    g_context = "Save on its states only";
    {
        const RoleBandState states[] = {RoleBandState::Name,        RoleBandState::NotFound,
                                        RoleBandState::Waiting,     RoleBandState::BrowsingOff,
                                        RoleBandState::BrowserRemoved, RoleBandState::NowPlayingRemoved,
                                        RoleBandState::Browser,     RoleBandState::NowPlaying,
                                        RoleBandState::PlayingFrom, RoleBandState::Saved};
        for (RoleBandState state : states) {
            const bool saves = state == RoleBandState::Browser || state == RoleBandState::NowPlaying ||
                               state == RoleBandState::PlayingFrom;
            CHECK(roleBandSaves(state) == saves, roleBandStateName(state));
            const RoleBandText with = roleBandText(state, "Test Album", true);
            const RoleBandText without = roleBandText(state, "Test Album", false);
            CHECK((with.button == kBandSaveTitle) == saves, "[Save] exactly on the role playlists' own states");
            CHECK(with.text == without.text, "canSave changes no text");
            CHECK(without.button != kBandSaveTitle, "and without it no [Save]");
            CHECK(roleBandText(state, "Test Album").button == without.button, "canSave is off unless given");
        }
    }

    g_context = "roleSaveName";
    CHECK_STR(roleSaveName(RoleBandState::Browser, "Test Album"), "Test Album", "section 12 item 11: the label");
    CHECK_STR(roleSaveName(RoleBandState::NowPlaying, "Test Album"), "Test Album", "Now Playing's too");
    CHECK_STR(roleSaveName(RoleBandState::PlayingFrom, "Test Album"), "Test Album", "and while it plays");
    CHECK_STR(roleSaveName(RoleBandState::Browser, "Two\nLines"), "Two Lines", "kept to one line");
    CHECK_STR(roleSaveName(RoleBandState::Browser, accented), accented, "UTF-8 whole");
    CHECK_STR(roleSaveName(RoleBandState::Browser, ""), "Browser copy", "no label (K18): the Browser's fallback");
    CHECK_STR(roleSaveName(RoleBandState::NowPlaying, ""), "Now Playing copy", "Now Playing's");
    CHECK_STR(roleSaveName(RoleBandState::PlayingFrom, ""), "Now Playing copy", "and while it plays");
    CHECK_STR(roleSaveName(RoleBandState::Name, "Test Playlist"), "", "no [Save], no name");
    CHECK_STR(roleSaveName(RoleBandState::BrowsingOff, ""), "", "nor here");
    CHECK_STR(roleSaveName(RoleBandState::Saved, "Test Album"), "", "nor during the note");

    g_context = "roleBandTitle";
    CHECK_STR(roleBandTitle("Browser", ""), "Browser", "no label");
    CHECK_STR(roleBandTitle("Now Playing", "x\ty"), "Now Playing \xC2\xB7 x y", "a tab becomes a space");

    g_context = "probe names";
    CHECK_STR(roleBandStateName(RoleBandState::Name), "name", "name");
    CHECK_STR(roleBandStateName(RoleBandState::NotFound), "not_found", "not_found");
    CHECK_STR(roleBandStateName(RoleBandState::Waiting), "waiting", "waiting");
    CHECK_STR(roleBandStateName(RoleBandState::BrowsingOff), "browsing_off", "browsing_off");
    CHECK_STR(roleBandStateName(RoleBandState::BrowserRemoved), "browser_removed", "browser_removed");
    CHECK_STR(roleBandStateName(RoleBandState::NowPlayingRemoved), "nowplaying_removed", "nowplaying_removed");
    CHECK_STR(roleBandStateName(RoleBandState::Browser), "browser", "browser");
    CHECK_STR(roleBandStateName(RoleBandState::NowPlaying), "nowplaying", "nowplaying");
    CHECK_STR(roleBandStateName(RoleBandState::PlayingFrom), "playing_from", "playing_from");
    CHECK_STR(roleBandStateName(RoleBandState::Saved), "saved", "saved");
    // One token each on the "# panel" line: no space, no '='; no two states share a name; and each name reads back.
    const RoleBandState all[] = {RoleBandState::Name,           RoleBandState::NotFound,          RoleBandState::Waiting,
                                 RoleBandState::BrowsingOff,    RoleBandState::BrowserRemoved,    RoleBandState::NowPlayingRemoved,
                                 RoleBandState::Browser,        RoleBandState::NowPlaying,        RoleBandState::PlayingFrom,
                                 RoleBandState::Saved};
    for (RoleBandState state : all) {
        const char *name = roleBandStateName(state);
        CHECK(std::strchr(name, ' ') == nullptr && std::strchr(name, '=') == nullptr, "one token");
        int same = 0;
        for (RoleBandState other : all) same += std::strcmp(name, roleBandStateName(other)) == 0 ? 1 : 0;
        CHECK_EQ(same, 1, "a name of its own");
        CHECK(roleBandStateNamed(name) == state, "read back by its name (the probe's shots)");
    }
    CHECK(!roleBandStateNamed(""), "no state for an empty name");
    CHECK(!roleBandStateNamed("-"), "nor for the no-band dash");
    CHECK(!roleBandStateNamed("Browser"), "nor for the text, case and all");
    CHECK(!roleBandStateNamed("browser "), "nor with a space");

    g_context = "bandLine";
    CHECK_STR(bandLine(""), "", "empty");
    CHECK_STR(bandLine("plain"), "plain", "nothing to change");
    CHECK_STR(bandLine("\x01\x1F "), "   ", "the control range's ends; a space stays a space");

    TEST_MAIN_END();
}
