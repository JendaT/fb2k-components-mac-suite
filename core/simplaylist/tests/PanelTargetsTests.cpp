//
//  PanelTargetsTests.cpp
//  foo_simplaylist_mac
//
//  PanelTargets.h's panelTarget: which playlist each jl_bind shows, and what the console says of one that doesn't parse.
//  The targets themselves: RolePanelPlanTests.cpp and PlaylistViewportSessionTests.cpp.
//

#include "simplaylist/PanelTargets.h"
#include "FakePlaylistHost.h"
#include "TestHarness.h"

using namespace jl::simplaylist;
using simplaylist_test::FakePlaylistHost;

namespace {

const std::string kGuid = "4FA6D2C1-0B3E-4C5D-8E7F-112233445566";

PanelTarget bound(const std::string &bind, FakePlaylistHost &host, std::vector<PanelRole> &asked) {
    const PanelHostParams params = parsePanelHostParams({{"jl_bind", bind}});
    return panelTarget(params, host, [&asked](PanelRole role) {
        asked.push_back(role);
        return PlaylistRef::parse(kGuid);
    });
}

std::string noted(const std::string &bind) {
    FakePlaylistHost host;
    std::vector<PanelRole> asked;
    const PanelTarget made = bound(bind, host, asked);
    CHECK(!made.target && !made.role, "the active playlist");
    return made.note;
}

}  // namespace

int main() {
    FakePlaylistHost host;
    std::vector<PanelRole> asked;

    g_context = "the active playlist";
    CHECK(noted("active").empty() && noted("ACTIVE").empty(), "asked for");
    CHECK(!panelTarget({}, host, nullptr).target, "no jl_bind");

    g_context = "a playlist's GUID";
    PanelTarget made = bound("guid:{" + kGuid + "}", host, asked);
    CHECK(made.target && !made.role && made.note.empty(), "that one");
    const auto *guid = dynamic_cast<const GuidTarget *>(made.target.get());
    CHECK(guid && guid->ref() == *PlaylistRef::parse(kGuid), "by its GUID");
    CHECK(!made.target->resolve(), "none while the host hasn't got it");

    g_context = "a role";
    made = bound("role:browser", host, asked);
    CHECK(made.role && made.role == made.target.get() && made.panelRole == PanelRole::Browser, "the Browser");
    CHECK(asked.empty(), "nothing is asked before the first open");
    CHECK(made.target->resolve() == PlaylistRef::parse(kGuid), "what the router finds");
    made = bound("role:nowplaying", host, asked);
    CHECK(made.role && made.panelRole == PanelRole::NowPlaying, "Now Playing");
    made.target->resolve();
    CHECK((asked == std::vector<PanelRole>{PanelRole::Browser, PanelRole::NowPlaying}), "each asks for its own");

    g_context = "one that doesn't parse";
    const std::string before = "[SimPlaylist] jl_bind=", after = " isn't guid:{8-4-4-4-12 hex}; the panel shows the active playlist";
    CHECK(noted("guid:" + kGuid) == before + "guid:" + kGuid + after, "without the braces");
    CHECK(noted(std::string(64, 'x')) == before + std::string(64, 'x') + after, "64 bytes are all said");
    CHECK(noted(std::string(65, 'x')) == before + std::string(64, 'x') + after, "no more than that");
    CHECK(noted(std::string(63, 'x') + "\xC5\x99!") == before + std::string(63, 'x') + after, "and no half of a character");
    CHECK(noted(std::string(62, 'x') + "\xC5\x99!") == before + std::string(62, 'x') + "\xC5\x99" + after, "a whole one stays");
    CHECK(noted(std::string(70, '\x99')) == before + after, "one with no start has nothing to say");
    TEST_MAIN_END();
}
