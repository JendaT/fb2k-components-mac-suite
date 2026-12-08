//
//  ShellDependencyTests.mm
//  foo_simplaylist_mac
//
//  JL Shell as the Try JL Shell card's dependency (Core/ShellDependencyRules.h, p9-design P9-10, N10, N14): the shared
//  core's release pick and version checks (shared/jl_dependency/jl_dependency_core.h, under hidden visibility as every
//  SimPlaylist file includes it) on fixture JSON shaped as GitHub's answers, with the shell's names and minimum version.
//  No shell release exists yet, so the fixtures are made up, with the suite's repository and release_component.sh's
//  naming: tags shell-v<version>, the asset foo_jl_shell.fb2k-component and SHA256SUMS at each release's own download URL.
//
//  The release list: shell-v tags are picked, the newest one with both assets; a prerelease, a draft and a release with
//  no SHA256SUMS are skipped, as are another component's release, a malformed tag and a package served from elsewhere; a
//  newest release under the minimum version is refused. The tag list: only shell-v X.Y.Z tags, newest first. The service:
//  jl_shell resolving, with a loaded version at least the minimum when it can be read (N14). The gate: missing, too old,
//  waiting for a restart.
//
//  The set (P14): JL Shell with Album Art and Playback Controls. The table's names; each companion's release pick; a
//  member's componentversion entry; when a member counts as loaded and new enough (review I6); the combined state and
//  its precedence; what a click installs, the members foobar2000 did not load included (I2); every text the gate and
//  the sheets show, the confirmation's table rows and note included (P17, R8); the install's flow as a reducer, through lookups, the confirmation, installs, failures and cancels
//  (I1, I5, Q1); and the resume note's encoding, round trip and refusals (M5, M7).
//
//  The fixtures are read here with NSJSONSerialization into the core's Release and tag lists, the fields
//  JLComponentInstaller reads; JLComponentInstaller.mm itself isn't linked (N14). Run by Scripts/build.sh.
//

#import <Foundation/Foundation.h>

#include "../src/Core/ShellDependencyRules.h"
#import "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;

namespace {

const std::string kRepo = kShellRepository;

std::string utf8(id value) {
    return [value isKindOfClass:[NSString class]] ? std::string([(NSString *)value UTF8String] ?: "") : std::string();
}

// GitHub's release list (or one release object) as the core's Releases: the tag, draft and prerelease (anything not
// plainly false counts as set, as JLComponentInstaller reads them), and each asset's name, size and download URL.
std::vector<jl_dep::Release> releasesOf(const char *json) {
    std::vector<jl_dep::Release> out;
    NSData *data = [@(json) dataUsingEncoding:NSUTF8StringEncoding];
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([root isKindOfClass:[NSDictionary class]]) root = @[ root ];
    if (![root isKindOfClass:[NSArray class]]) return out;
    for (NSDictionary *item in (NSArray *)root) {
        if (![item isKindOfClass:[NSDictionary class]] || ![item[@"tag_name"] isKindOfClass:[NSString class]]) continue;
        jl_dep::Release release;
        release.tag = utf8(item[@"tag_name"]);
        id draft = item[@"draft"], pre = item[@"prerelease"];
        release.draft = ![draft isKindOfClass:[NSNumber class]] || [draft boolValue];
        release.prerelease = ![pre isKindOfClass:[NSNumber class]] || [pre boolValue];
        for (NSDictionary *a in item[@"assets"]) {
            if (![a isKindOfClass:[NSDictionary class]]) continue;
            jl_dep::Asset asset;
            asset.name = utf8(a[@"name"]);
            asset.url = utf8(a[@"browser_download_url"]);
            asset.size = [a[@"size"] isKindOfClass:[NSNumber class]] ? [a[@"size"] unsignedLongLongValue] : 0;
            release.assets.push_back(asset);
        }
        out.push_back(release);
    }
    return out;
}

// GitHub's matching-refs list as the refs it names.
std::vector<std::string> refsOf(const char *json) {
    std::vector<std::string> out;
    NSData *data = [@(json) dataUsingEncoding:NSUTF8StringEncoding];
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:[NSArray class]]) return out;
    for (NSDictionary *item in (NSArray *)root) {
        if ([item isKindOfClass:[NSDictionary class]] && [item[@"ref"] isKindOfClass:[NSString class]]) {
            out.push_back(utf8(item[@"ref"]));
        }
    }
    return out;
}

#define DL "https://github.com/JendaT/fb2k-components-mac-suite/releases/download/"

// Newest first as GitHub lists them. Picked: shell-v0.2.1, the newest published one with both assets.
const char *kReleases = R"([
  {"tag_name": "shell-v0.4.0", "draft": true, "prerelease": false, "assets": [
    {"name": "foo_jl_shell.fb2k-component", "size": 1700000, "browser_download_url": ")" DL R"(shell-v0.4.0/foo_jl_shell.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(shell-v0.4.0/SHA256SUMS"}]},
  {"tag_name": "shell-v0.3.0", "draft": false, "prerelease": true, "assets": [
    {"name": "foo_jl_shell.fb2k-component", "size": 1690000, "browser_download_url": ")" DL R"(shell-v0.3.0/foo_jl_shell.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(shell-v0.3.0/SHA256SUMS"}]},
  {"tag_name": "bpm-v1.0.0", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_bpm.fb2k-component", "size": 9000000, "browser_download_url": ")" DL R"(bpm-v1.0.0/foo_jl_bpm.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(bpm-v1.0.0/SHA256SUMS"}]},
  {"tag_name": "shell-v0.2.5", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_shell.fb2k-component", "size": 1680000, "browser_download_url": ")" DL R"(shell-v0.2.5/foo_jl_shell.fb2k-component"}]},
  {"tag_name": "shell-v0.2.3", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_shell.fb2k-component", "size": 1680000, "browser_download_url": "https://example.com/foo_jl_shell.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(shell-v0.2.3/SHA256SUMS"}]},
  {"tag_name": "shell-v0.2.2-beta", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_shell.fb2k-component", "size": 1680000, "browser_download_url": ")" DL R"(shell-v0.2.2-beta/foo_jl_shell.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(shell-v0.2.2-beta/SHA256SUMS"}]},
  {"tag_name": "shell-v0.2.1", "draft": false, "prerelease": false, "assets": [
    {"name": "SHA256SUMS", "size": 102, "browser_download_url": ")" DL R"(shell-v0.2.1/SHA256SUMS"},
    {"name": "foo_jl_shell.fb2k-component", "size": 1675000, "browser_download_url": ")" DL R"(shell-v0.2.1/foo_jl_shell.fb2k-component"}]},
  {"tag_name": "shell-v0.2.0", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_shell.fb2k-component", "size": 1670000, "browser_download_url": ")" DL R"(shell-v0.2.0/foo_jl_shell.fb2k-component"},
    {"name": "SHA256SUMS", "size": 101, "browser_download_url": ")" DL R"(shell-v0.2.0/SHA256SUMS"}]}
])";

// Only an older shell release, with both assets: found, but under the minimum version.
const char *kOldRelease = R"({"tag_name": "shell-v0.1.5", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_shell.fb2k-component", "size": 1600000, "browser_download_url": ")" DL R"(shell-v0.1.5/foo_jl_shell.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(shell-v0.1.5/SHA256SUMS"}]})";

// The companions' releases among others, newest first. Picked: albumart-v1.2.0 and playback-controls-v0.2.0; a tag with
// an underscore is another prefix, and an Album Art release with the wrong asset name isn't Album Art's.
const char *kCompanionReleases = R"([
  {"tag_name": "playback_controls-v0.3.0", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_playback_controls.fb2k-component", "size": 500000, "browser_download_url": ")" DL R"(playback_controls-v0.3.0/foo_jl_playback_controls.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(playback_controls-v0.3.0/SHA256SUMS"}]},
  {"tag_name": "playback-controls-v0.2.0", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_playback_controls.fb2k-component", "size": 480000, "browser_download_url": ")" DL R"(playback-controls-v0.2.0/foo_jl_playback_controls.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(playback-controls-v0.2.0/SHA256SUMS"}]},
  {"tag_name": "albumart-v1.3.0", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_albumart.fb2k-component", "size": 900000, "browser_download_url": ")" DL R"(albumart-v1.3.0/foo_jl_albumart.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(albumart-v1.3.0/SHA256SUMS"}]},
  {"tag_name": "albumart-v1.2.0", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_album_art.fb2k-component", "size": 880000, "browser_download_url": ")" DL R"(albumart-v1.2.0/foo_jl_album_art.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(albumart-v1.2.0/SHA256SUMS"}]},
  {"tag_name": "albumart-v1.0.1", "draft": false, "prerelease": false, "assets": [
    {"name": "foo_jl_album_art.fb2k-component", "size": 860000, "browser_download_url": ")" DL R"(albumart-v1.0.1/foo_jl_album_art.fb2k-component"},
    {"name": "SHA256SUMS", "size": 100, "browser_download_url": ")" DL R"(albumart-v1.0.1/SHA256SUMS"}]}
])";

// GitHub's /git/matching-refs/tags/shell-v answer, and refs a looser match could bring.
const char *kRefs = R"([
  {"ref": "refs/tags/shell-v0.1.5", "object": {"type": "commit"}},
  {"ref": "refs/tags/shell-v0.2.0", "object": {"type": "commit"}},
  {"ref": "refs/tags/shell-v0.10.0", "object": {"type": "commit"}},
  {"ref": "refs/tags/shell-v0.2.1", "object": {"type": "commit"}},
  {"ref": "refs/tags/shell-v0.2.2-beta", "object": {"type": "commit"}},
  {"ref": "refs/tags/shell-vnext", "object": {"type": "commit"}},
  {"ref": "refs/tags/bpm-v1.0.0", "object": {"type": "commit"}},
  {"ref": "refs/heads/shell-v9.9.9", "object": {"type": "commit"}}
])";

using Members = std::vector<size_t>;
using States = std::vector<jl_dep::GateState>;
using Versions = std::vector<ShellSetVersion>;
using jl_dep::GateState;

constexpr size_t kAlbumArt = 1;
constexpr size_t kControls = 2;

ShellSetFacts facts(std::optional<std::string> entry, bool element, const std::string &onDisk) {
    ShellSetFacts f;
    f.entryVersion = std::move(entry);
    f.elementResolves = element;
    f.onDisk = onDisk;
    return f;
}

// A run for `members`, started.
ShellSetRun started(const Members &members, ShellSetAction &first) {
    ShellSetRun run;
    run.members = members;
    first = shellSetAdvance(run, ShellSetEvent::Start);
    return run;
}

}  // namespace

int main() {
    @autoreleasepool {
        g_context = "the shell's names (release_component.sh, p9-design section 5)";
        CHECK(std::string(kShellReleaseTagPrefix) == "shell-v", "tags shell-v<version>");
        CHECK(std::string(kShellReleaseAsset) == std::string(kShellComponentFile) + ".fb2k-component",
              "the asset is the component's file name with .fb2k-component");
        CHECK(std::string(kShellDisplayName) == "JL Shell" && std::string(kShellDependentName) == "SimPlaylist",
              "JL Shell, for SimPlaylist");
        CHECK(jl_dep::parseVersion(kShellMinVersion).valid, "the minimum version parses as X.Y.Z");
        CHECK(jl_dep::releaseAssetURL(kRepo, "shell-v0.2.1", kShellReleaseAsset) ==
                  DL "shell-v0.2.1/foo_jl_shell.fb2k-component",
              "the asset's only allowed URL");

        g_context = "the release list";
        const std::vector<jl_dep::Release> releases = releasesOf(kReleases);
        CHECK_EQ(releases.size(), 8u, "every release read");
        const jl_dep::Pick pick = pickShellRelease(releases);
        CHECK(pick.found, "a shell release found among the suite's releases");
        CHECK(pick.tag == "shell-v0.2.1", "the newest published one with both assets");
        CHECK(jl_dep::toString(pick.version) == "0.2.1", "its version");
        CHECK(pick.package.url == DL "shell-v0.2.1/foo_jl_shell.fb2k-component" && pick.package.size == 1675000,
              "its package, at the release's own URL, with its size");
        CHECK(pick.sums.url == DL "shell-v0.2.1/SHA256SUMS", "its SHA256SUMS");
        CHECK(shellReleaseMeetsMinimum(pick), "at least the minimum version: installable");

        g_context = "what the pick skips";
        auto only = [&](const char *tag) {
            std::vector<jl_dep::Release> one;
            for (const jl_dep::Release &r : releases) {
                if (r.tag == tag) one.push_back(r);
            }
            return one;
        };
        CHECK(!pickShellRelease(only("shell-v0.4.0")).found, "a draft");
        CHECK(!pickShellRelease(only("shell-v0.3.0")).found, "a prerelease");
        CHECK(!pickShellRelease(only("shell-v0.2.5")).found, "a release with no SHA256SUMS");
        CHECK(!pickShellRelease(only("shell-v0.2.3")).found, "a package served from somewhere else");
        CHECK(!pickShellRelease(only("shell-v0.2.2-beta")).found, "a tag that isn't X.Y.Z");
        CHECK(!pickShellRelease(only("bpm-v1.0.0")).found, "another component's release");
        CHECK(pickShellRelease(only("shell-v0.2.0")).found, "a plain published release is picked on its own");
        CHECK(!pickShellRelease(releasesOf("{\"message\": \"API rate limit exceeded\"}")).found, "an error answer");
        CHECK(!pickShellRelease(releasesOf("not json")).found, "not JSON");

        g_context = "under the minimum version";
        const std::vector<jl_dep::Release> old = releasesOf(kOldRelease);
        CHECK_EQ(old.size(), 1u, "one release object read as one release");
        const jl_dep::Pick oldPick = pickShellRelease(old);
        CHECK(oldPick.found && oldPick.tag == "shell-v0.1.5", "found");
        CHECK(!shellReleaseMeetsMinimum(oldPick), "but refused: older than the minimum");
        CHECK(!shellReleaseMeetsMinimum(jl_dep::Pick{}), "nothing found is nothing to install");

        g_context = "the tag list";
        const std::vector<std::string> refs = refsOf(kRefs);
        CHECK_EQ(refs.size(), 8u, "every ref read");
        const std::vector<std::string> tags = jl_dep::newestTags(refs, kShellReleaseTagPrefix, 5);
        CHECK(tags == std::vector<std::string>({"shell-v0.10.0", "shell-v0.2.1", "shell-v0.2.0", "shell-v0.1.5"}),
              "only shell-v X.Y.Z tags, newest first by version, not by text");

        g_context = "the service (N14)";
        CHECK(!shellServiceAvailable(false, std::string("0.2.0")), "no jl_shell: not available");
        CHECK(!shellServiceAvailable(false, std::nullopt), "no jl_shell, no version: not available");
        CHECK(shellServiceAvailable(true, std::nullopt), "jl_shell with no readable version: available (N14)");
        CHECK(shellServiceAvailable(true, std::string("garbage")), "a version that doesn't parse counts as unknown");
        CHECK(!shellServiceAvailable(true, std::string("0.1.3")), "a loaded version under the minimum: not available");
        CHECK(shellServiceAvailable(true, std::string(kShellMinVersion)), "the minimum itself: available");
        CHECK(shellServiceAvailable(true, std::string("0.10.0")), "a newer one, compared by number");

        g_context = "the gate";
        const jl_dep::Version minimum = jl_dep::parseVersion(kShellMinVersion);
        CHECK(jl_dep::gateState(false, jl_dep::Version{}, minimum, false, false, false) == jl_dep::GateState::Missing,
              "nothing on disk: Missing");
        CHECK(jl_dep::gateState(false, jl_dep::parseVersion("0.1.3"), minimum, false, false, false) ==
                  jl_dep::GateState::TooOld,
              "an older bundle on disk: TooOld");
        CHECK(jl_dep::gateState(false, minimum, minimum, false, false, false) == jl_dep::GateState::RestartPending,
              "a new enough bundle not loaded yet: RestartPending");
        CHECK(jl_dep::gateState(shellServiceAvailable(true, std::string("0.2.0")), minimum, minimum, false, false, false) ==
                  jl_dep::GateState::Available,
              "loaded and new enough: Available, no gate");

        // -------------------------------------------------------------------------------------------------------------
        // The set (P14)

        g_context = "the set's table";
        CHECK_EQ(kShellSetSize, 3u, "three members");
        CHECK(std::string(kShellSet[kShellSetShell].displayName) == kShellDisplayName &&
                  std::string(kShellSet[kShellSetShell].componentFile) == kShellComponentFile &&
                  std::string(kShellSet[kShellSetShell].tagPrefix) == kShellReleaseTagPrefix &&
                  std::string(kShellSet[kShellSetShell].assetName) == kShellReleaseAsset &&
                  std::string(kShellSet[kShellSetShell].minVersion) == kShellMinVersion,
              "the shell first, with its constants");
        CHECK(kShellSet[kShellSetShell].elementName && std::string(kShellSet[kShellSetShell].elementName) == "jl_shell",
              "the shell also by its element");
        CHECK(std::string(kShellSet[kAlbumArt].displayName) == "Album Art" &&
                  std::string(kShellSet[kAlbumArt].componentFile) == "foo_jl_album_art" &&
                  std::string(kShellSet[kAlbumArt].tagPrefix) == "albumart-v" &&
                  std::string(kShellSet[kAlbumArt].minVersion) == "1.2.0" && !kShellSet[kAlbumArt].elementName,
              "Album Art: foo_jl_album_art, albumart-v, 1.2.0, by its componentversion entry");
        CHECK(std::string(kShellSet[kControls].displayName) == "Playback Controls" &&
                  std::string(kShellSet[kControls].componentFile) == "foo_jl_playback_controls" &&
                  std::string(kShellSet[kControls].tagPrefix) == "playback-controls-v" &&
                  std::string(kShellSet[kControls].minVersion) == "0.2.0" && !kShellSet[kControls].elementName,
              "Playback Controls: foo_jl_playback_controls, playback-controls-v, 0.2.0, by its componentversion entry");
        for (const ShellSetMember &member : kShellSet) {
            g_context = std::string("the set's table: ") + member.displayName;
            CHECK(std::string(member.assetName) == std::string(member.componentFile) + ".fb2k-component",
                  "the asset is the component file with .fb2k-component");
            CHECK(jl_dep::parseVersion(member.minVersion).valid, "the minimum version parses");
            CHECK(std::string(member.tagPrefix).size() > 2 &&
                      std::string(member.tagPrefix).compare(std::string(member.tagPrefix).size() - 2, 2, "-v") == 0,
                  "the tag prefix ends in -v");
        }

        g_context = "the companions' releases";
        const std::vector<jl_dep::Release> companions = releasesOf(kCompanionReleases);
        CHECK_EQ(companions.size(), 5u, "every release read");
        const jl_dep::Pick art = jl_dep::pickRelease(companions, kRepo, kShellSet[kAlbumArt].tagPrefix,
                                                     kShellSet[kAlbumArt].assetName);
        CHECK(art.found && art.tag == "albumart-v1.2.0" && art.package.size == 880000,
              "Album Art 1.2.0: the newest with its own asset name");
        const jl_dep::Pick controls = jl_dep::pickRelease(companions, kRepo, kShellSet[kControls].tagPrefix,
                                                          kShellSet[kControls].assetName);
        CHECK(controls.found && controls.tag == "playback-controls-v0.2.0",
              "Playback Controls 0.2.0: a tag with an underscore is another prefix");
        CHECK(!jl_dep::pickRelease(companions, kRepo, kShellReleaseTagPrefix, kShellReleaseAsset).found,
              "no shell release among them");

        g_context = "a member's componentversion entry (M8)";
        const std::vector<ComponentVersionEntry> entries = {
            {"foo_jl_shell", "0.2.0"}, {"foo_jl_album_art.component", ""}, {"playback-controls", "2.0"},
            {"foo_jl_album_art_ext", "9.9.9"}};
        CHECK(componentVersionFrom(entries, "foo_jl_shell") == std::string("0.2.0"), "the shell's version");
        CHECK(componentVersionFrom(entries, "foo_jl_album_art") == std::string(""),
              "Album Art's entry with an empty version: loaded, version unknown");
        CHECK(!componentVersionFrom(entries, "foo_jl_playback_controls").has_value(),
              "foobar2000's own playback-controls is not Playback Controls");
        CHECK(!componentVersionFrom({{"foo_jl_album_art_ext", "1.2.0"}}, "foo_jl_album_art").has_value(), "a longer name");
        CHECK(componentVersionFrom({{"foo_jl_album_art", ""}, {"FOO_JL_ALBUM_ART.component", "1.2.0"}},
                                   "foo_jl_album_art") == std::string("1.2.0"),
              "a later entry with a version wins over an empty one");
        CHECK(shellVersionFrom(entries) == std::string("0.2.0") && !shellVersionFrom({{"foo_jl_shell", ""}}).has_value(),
              "shellVersionFrom as before: an empty version is unknown");

        g_context = "loaded and new enough (I6)";
        const ShellSetMember &shell = kShellSet[kShellSetShell];
        const ShellSetMember &albumArt = kShellSet[kAlbumArt];
        CHECK(!shellSetMemberLoaded(albumArt, facts(std::nullopt, true, "1.2.0")),
              "a companion with no entry isn't loaded, whatever resolves");
        CHECK(shellSetMemberLoaded(albumArt, facts(std::string(""), false, "")), "an entry with no version is loaded");
        CHECK(shellSetMemberLoaded(shell, facts(std::nullopt, true, "")), "the shell by jl_shell resolving (N14)");
        CHECK(!shellSetMemberLoaded(shell, facts(std::string("0.2.0"), false, "0.2.0")),
              "an entry without jl_shell doesn't make the shell loaded");
        CHECK(shellSetMemberAvailable(albumArt, facts(std::string("1.2.0"), false, "1.2.0")), "loaded 1.2.0: available");
        CHECK(!shellSetMemberAvailable(albumArt, facts(std::string("1.0.1"), false, "1.0.1")),
              "loaded 1.0.1: not available");
        CHECK(!shellSetMemberAvailable(albumArt, facts(std::string(""), false, "1.0.1")),
              "loaded, version unreadable, 1.0.1 on disk: the disk's version decides");
        CHECK(shellSetMemberAvailable(albumArt, facts(std::string(""), false, "")),
              "loaded, no version anywhere: available");
        CHECK(!shellSetMemberAvailable(albumArt, facts(std::string("1.0.1"), false, "1.2.0")),
              "1.0.1 loaded, 1.2.0 on disk: the loaded version decides");
        CHECK(shellSetMemberAvailable(shell, facts(std::nullopt, true, "")) &&
                  !shellSetMemberAvailable(shell, facts(std::string("0.1.3"), true, "0.1.3")),
              "the shell: jl_shell with no version, or an older loaded one");
        CHECK(shellSetMemberState(albumArt, facts(std::nullopt, false, "")) == GateState::Missing, "nothing: Missing");
        CHECK(shellSetMemberState(albumArt, facts(std::string("1.0.1"), false, "1.0.1")) == GateState::TooOld,
              "1.0.1 loaded and on disk: TooOld");
        CHECK(shellSetMemberState(albumArt, facts(std::string("1.0.1"), false, "1.2.0")) == GateState::RestartPending,
              "1.2.0 installed over a loaded 1.0.1: RestartPending");
        CHECK(shellSetMemberState(albumArt, facts(std::nullopt, false, "1.2.0")) == GateState::RestartPending,
              "1.2.0 on disk, not loaded: RestartPending");
        CHECK(shellSetMemberState(albumArt, facts(std::string("1.2.0"), false, "1.2.0")) == GateState::Available,
              "loaded 1.2.0: Available");

        g_context = "the set's state (M3)";
        const States allIn = {GateState::Available, GateState::Available, GateState::Available};
        const States mixed = {GateState::RestartPending, GateState::TooOld, GateState::Missing};
        CHECK(shellSetState(mixed, true, true, true) == GateState::Working, "running: Working before anything");
        CHECK(shellSetState(allIn, false, true, true) == GateState::Available,
              "every member available: Available, a failure or lock aside (the core's order)");
        CHECK(shellSetState(mixed, false, true, true) == GateState::BusyElsewhere, "then another dependent's lock");
        CHECK(shellSetState(mixed, false, true, false) == GateState::Failed, "then the failure");
        CHECK(shellSetState(mixed, false, false, false) == GateState::Missing, "then any member missing");
        CHECK(shellSetState({GateState::RestartPending, GateState::TooOld, GateState::Available}, false, false, false) ==
                  GateState::TooOld,
              "then any too old");
        CHECK(shellSetState({GateState::RestartPending, GateState::Available, GateState::RestartPending}, false, false,
                            false) == GateState::RestartPending,
              "otherwise waiting for a restart");

        g_context = "what a click installs (I2)";
        CHECK(shellSetMembersToInstall(mixed, {}) == Members({kAlbumArt, kControls}),
              "too old and missing, in table order; waiting for a restart skipped");
        CHECK(shellSetMembersToInstall({GateState::Missing, GateState::Missing, GateState::Missing}, {}) ==
                  Members({0, kAlbumArt, kControls}),
              "nothing installed: all three, the shell first");
        CHECK(shellSetMembersToInstall({GateState::Available, GateState::RestartPending, GateState::Missing},
                                       {false, true, false}) == Members({kAlbumArt, kControls}),
              "a member foobar2000 did not load is reinstalled although it is on disk");
        CHECK(shellSetMembersToInstall({GateState::Available, GateState::Available, GateState::RestartPending},
                                       {false, true, false})
                  .empty(),
              "unless it has loaded since; waiting for a restart alone: nothing");

        g_context = "the gate's texts";
        CHECK(shellSetNameList({}) == "" && shellSetNameList({"A"}) == "A" && shellSetNameList({"A", "B"}) == "A and B" &&
                  shellSetNameList({"A", "B", "C"}) == "A, B and C",
              "names joined");
        CHECK(shellSetNames({0, kAlbumArt, kControls}) == "JL Shell, Album Art and Playback Controls",
              "the button's list: Install JL Shell, Album Art and Playback Controls...");
        const std::vector<std::string> none = {"", "", ""};
        CHECK(shellSetMessage(GateState::Missing, {GateState::Missing, GateState::Missing, GateState::Missing}, none,
                              {0, kAlbumArt, kControls}, "") ==
                  "Needs JL Shell, Album Art and Playback Controls, free components from the same suite.",
              "missing: every member to install");
        CHECK(shellSetMessage(GateState::Missing, {GateState::Available, GateState::Available, GateState::Missing}, none,
                              {kControls}, "") == "Needs Playback Controls, a free component from the same suite.",
              "missing: one member");
        CHECK(shellSetMessage(GateState::TooOld, {GateState::Available, GateState::TooOld, GateState::Available},
                              {"0.2.0", "1.1.0", "0.2.0"}, {kAlbumArt}, "") ==
                  "Album Art 1.1.0 is installed; this needs 1.2.0 or later.",
              "too old: one member, as the plan words it");
        CHECK(shellSetMessage(GateState::TooOld, {GateState::Available, GateState::TooOld, GateState::TooOld},
                              {"0.2.0", "1.0.1", "0.1.0"}, {kAlbumArt, kControls}, "") ==
                  "Album Art 1.0.1 and Playback Controls 0.1.0 are installed; this needs Album Art 1.2.0 and "
                  "Playback Controls 0.2.0 or later.",
              "too old: two members, each with its minimum");
        CHECK(shellSetMessage(GateState::RestartPending,
                              {GateState::RestartPending, GateState::RestartPending, GateState::RestartPending},
                              {"0.2.0", "1.2.0", "0.2.0"}, {}, "") ==
                  "JL Shell 0.2.0, Album Art 1.2.0 and Playback Controls 0.2.0 are installed. Restart foobar2000 to load "
                  "them.",
              "waiting for a restart: every member waiting");
        CHECK(shellSetMessage(GateState::RestartPending,
                              {GateState::Available, GateState::RestartPending, GateState::Available},
                              {"0.2.0", "1.2.0", "0.2.0"}, {}, "") ==
                  "Album Art 1.2.0 is installed. Restart foobar2000 to load it.",
              "waiting for a restart: one member");
        CHECK(shellSetMessage(GateState::BusyElsewhere, mixed, none, {}, "Waveform Seekbar") ==
                  "A suite component is being installed from Waveform Seekbar...",
              "another dependent's install, without a member name (M3)");
        CHECK(shellSetMessage(GateState::Failed, mixed, none, {}, "").empty() &&
                  shellSetMessage(GateState::Working, mixed, none, {}, "").empty(),
              "Working and Failed carry the manager's step and failure");

        g_context = "the confirmation";
        ShellSetOffer offerShell;
        offerShell.member = 0;
        offerShell.found = true;
        offerShell.version = "0.2.0";
        offerShell.tag = "shell-v0.2.0";
        offerShell.size = 1677722;  // 1.6 MB
        ShellSetOffer offerArt;
        offerArt.member = kAlbumArt;
        offerArt.found = true;
        offerArt.version = "1.2.0";
        offerArt.tag = "albumart-v1.2.0";
        offerArt.size = 880000;
        offerArt.installed = "1.0.1";
        ShellSetOffer offerControls;
        offerControls.member = kControls;
        CHECK(shellSetMegabytes(1677722) == "1.6 MB" && shellSetMegabytes(0) == "0.0 MB", "sizes in MB");
        const std::vector<ShellSetOffer> offers = {offerShell, offerArt, offerControls};
        CHECK(shellSetConfirmTitle(offers) == "Install JL Shell and update Album Art?", "installs and updates");
        CHECK(shellSetConfirmTitle({offerShell}) == "Install JL Shell?" && shellSetConfirmTitle({offerArt}) == "Update Album Art?",
              "installs only, updates only");
        CHECK(shellSetConfirmButton(offers) == "Install" && shellSetConfirmButton({offerArt}) == "Update",
              "the button: Install when anything is new");
        g_context = "the confirmation's table (P17)";
        {
            const std::vector<ShellSetConfirmRow> rows = shellSetConfirmRows(offers);
            CHECK(rows.size() == 3, "a row per member, the one left out included");
            CHECK(rows[0].name == "JL Shell" && rows[0].version == "0.2.0" && rows[0].size == "1.6 MB" && !rows[0].skipped,
                  "a new install: its name, version and size");
            CHECK(rows[0].detail == "foo_jl_shell.fb2k-component from release shell-v0.2.0",
                  "its tooltip: the asset and the release's tag");
            CHECK(rows[1].name == "Album Art" && rows[1].version == "1.0.1 \xE2\x86\x92 1.2.0" && rows[1].size == "0.8 MB" &&
                      rows[1].detail == "foo_jl_album_art.fb2k-component from release albumart-v1.2.0",
                  "an update: what it replaces, U+2192, the new version");
            CHECK(rows[2].name == "Playback Controls" && rows[2].skipped &&
                      rows[2].version == "not found or not reachable; skipped" && rows[2].size.empty() &&
                      rows[2].detail.empty(),
                  "a member whose release wasn't found or reached: skipped, no size, no tooltip (Q1)");
            ShellSetOffer outside;
            outside.member = kShellSetSize;
            outside.found = true;
            CHECK(shellSetConfirmRows({outside, offerShell}).size() == 1, "a member outside the table is left out");
        }

        g_context = "the confirmation's note (P17, R8)";
        {
            const ShellSetConfirmNote several = shellSetConfirmNote(2, kShellRepository, "~/Library/foobar2000-v2/user-components");
            CHECK(several.source == "Each is downloaded from its GitHub release on JendaT/fb2k-components-mac-suite and "
                                    "checked against that release's SHA-256 checksum.",
                  "several: each, from its release, checked against that release's checksum");
            CHECK(several.folder == "Installs to ~/Library/foobar2000-v2/user-components.", "where they go");
            CHECK(several.restart == "foobar2000 then needs a restart to load them.", "the restart: them");
            const ShellSetConfirmNote one = shellSetConfirmNote(1, kShellRepository, "~/uc");
            CHECK(one.source == "Downloaded from its GitHub release on JendaT/fb2k-components-mac-suite and checked "
                                "against the release's SHA-256 checksum.",
                  "one: reads right for a single component");
            CHECK(one.folder == "Installs to ~/uc." && one.restart == "foobar2000 then needs a restart to load it.",
                  "one: it");
            CHECK(shellSetConfirmNote(1, "someone/other", "/x").source.find("on someone/other and") != std::string::npos,
                  "the repository as given");
        }

        g_context = "the steps";
        CHECK(shellSetLookupText(kAlbumArt) == "Looking up the latest Album Art release...", "a lookup");
        CHECK(shellSetStepText(kAlbumArt, 1, 3, "Downloading") == "Album Art (2 of 3): Downloading",
              "an installer's step, with the member and where it is");
        CHECK(shellSetStepText(kControls, 0, 1, "Verifying") == "Playback Controls: Verifying", "the only install");
        CHECK(std::string(kShellSetWaiting) == "Waiting for confirmation...", "while the sheet is up (I1)");
        CHECK_DOUBLE_EQ(shellSetProgress(1, 3, -1), -1.0, "an unknown fraction stays unknown (M4)");
        CHECK_DOUBLE_EQ(shellSetProgress(0, 2, 0.5), 0.25, "half of the first of two");
        CHECK_DOUBLE_EQ(shellSetProgress(1, 2, 1.0), 1.0, "the second of two done");
        CHECK_DOUBLE_EQ(shellSetProgress(0, 0, 0.5), -1.0, "nothing to install");
        CHECK(shellSetInstallFailedText(kAlbumArt, "The download does not match the release's checksum.") ==
                  "Album Art could not be installed: The download does not match the release's checksum.",
              "a failed install names the member and the installer's error");

        g_context = "the restart and after";
        const Versions three = {{0, "0.2.0"}, {kAlbumArt, "1.2.0"}, {kControls, "0.2.0"}};
        CHECK(shellSetRestartTitle(three) == "JL Shell 0.2.0, Album Art 1.2.0 and Playback Controls 0.2.0 are installed." &&
                  shellSetRestartQuestion(three) == "Restart foobar2000 now to load them?",
              "one question for every member waiting");
        CHECK(shellSetRestartTitle({{kAlbumArt, "1.2.0"}}) == "Album Art 1.2.0 is installed." &&
                  shellSetRestartQuestion({{kAlbumArt, "1.2.0"}}) == "Restart foobar2000 now to load it?",
              "one member");
        CHECK(shellSetInstalledNote(three) == "JL Shell 0.2.0, Album Art 1.2.0 and Playback Controls 0.2.0 installed.",
              "the note after the restart");
        CHECK(shellSetNotLoadedText({kAlbumArt}) == "Installed, but foobar2000 did not load Album Art." &&
                  shellSetNotLoadedText({kAlbumArt, kControls}) ==
                      "Installed, but foobar2000 did not load Album Art and Playback Controls.",
              "or which members foobar2000 did not load");
        CHECK(std::string(kShellSetRestartFailed) == "foobar2000 could not restart itself; quit and open it again.",
              "a restart that didn't run (M1)");
        CHECK(std::string(kShellSetReleasesPage) == "https://github.com/" + kRepo + "/releases",
              "the repository's releases page");

        g_context = "the flow: all three (I5)";
        {
            ShellSetAction a;
            ShellSetRun run = started({0, kAlbumArt, kControls}, a);
            CHECK(a.step == ShellSetStep::LookUp && a.member == 0, "the shell's lookup first");
            a = shellSetAdvance(run, ShellSetEvent::LookupDone);
            CHECK(a.step == ShellSetStep::LookUp && a.member == kAlbumArt, "then Album Art's");
            a = shellSetAdvance(run, ShellSetEvent::LookupDone);
            CHECK(a.step == ShellSetStep::LookUp && a.member == kControls, "then Playback Controls'");
            CHECK(shellSetAdvance(run, ShellSetEvent::InstallDone).step == ShellSetStep::Wait,
                  "an install's report while looking up is ignored");
            a = shellSetAdvance(run, ShellSetEvent::LookupDone);
            CHECK(a.step == ShellSetStep::Confirm, "every release found: the one confirmation");
            a = shellSetAdvance(run, ShellSetEvent::Confirmed);
            CHECK(a.step == ShellSetStep::Install && a.member == 0 && a.ordinal == 0 && a.count == 3, "install 1 of 3");
            a = shellSetAdvance(run, ShellSetEvent::InstallDone);
            CHECK(a.step == ShellSetStep::Install && a.member == kAlbumArt && a.ordinal == 1 && a.count == 3,
                  "install 2 of 3");
            a = shellSetAdvance(run, ShellSetEvent::InstallDone);
            CHECK(a.step == ShellSetStep::Install && a.member == kControls && a.ordinal == 2, "install 3 of 3");
            a = shellSetAdvance(run, ShellSetEvent::InstallDone);
            CHECK(a.step == ShellSetStep::AskRestart, "all installed: the one restart question");
            CHECK(run.installed == Members({0, kAlbumArt, kControls}), "every member installed");
            CHECK(shellSetAdvance(run, ShellSetEvent::Confirmed).step == ShellSetStep::Wait &&
                      shellSetAdvance(run, ShellSetEvent::CancelRequested).step == ShellSetStep::Wait &&
                      !run.cancelRequested,
                  "the run is over: anything later is ignored");
        }

        g_context = "the flow: nothing to install";
        {
            ShellSetAction a;
            ShellSetRun run = started({}, a);
            CHECK(a.step == ShellSetStep::Stop && run.phase == ShellSetPhase::Ended,
                  "an empty list stops at once (Try Again after a failed restart shows the restart again)");
        }

        g_context = "the flow: lookups that fail (Q1)";
        {
            ShellSetAction a;
            ShellSetRun run = started({0, kAlbumArt, kControls}, a);
            a = shellSetAdvance(run, ShellSetEvent::LookupFailed, "No JL Shell release with a checksum was found on GitHub.");
            CHECK(a.step == ShellSetStep::Fail && a.message == "No JL Shell release with a checksum was found on GitHub.",
                  "the shell's lookup fails: nothing installs, its error shown");
            CHECK(shellSetAdvance(run, ShellSetEvent::LookupDone).step == ShellSetStep::Wait, "and nothing more is looked up");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({0, kAlbumArt, kControls}, a);
            shellSetAdvance(run, ShellSetEvent::LookupDone);
            shellSetAdvance(run, ShellSetEvent::LookupDone);
            a = shellSetAdvance(run, ShellSetEvent::LookupFailed, "No Playback Controls release with a checksum was found on GitHub.");
            CHECK(a.step == ShellSetStep::Confirm, "a companion not found: left out, the others confirmed");
            CHECK(run.found == std::vector<int>({1, 1, 0}), "the confirmation knows which");
            a = shellSetAdvance(run, ShellSetEvent::Confirmed);
            CHECK(a.member == 0 && a.ordinal == 0 && a.count == 2, "install 1 of 2");
            a = shellSetAdvance(run, ShellSetEvent::InstallDone);
            CHECK(a.member == kAlbumArt && a.ordinal == 1 && a.count == 2, "install 2 of 2");
            CHECK(shellSetAdvance(run, ShellSetEvent::InstallDone).step == ShellSetStep::AskRestart,
                  "then the restart, Playback Controls skipped");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({kAlbumArt, kControls}, a);
            CHECK(a.member == kAlbumArt, "the shell installed: the companions alone");
            a = shellSetAdvance(run, ShellSetEvent::LookupFailed, "first problem");
            CHECK(a.step == ShellSetStep::LookUp && a.member == kControls, "a companion's failure doesn't stop the lookups");
            a = shellSetAdvance(run, ShellSetEvent::LookupFailed, "second problem");
            CHECK(a.step == ShellSetStep::Fail && a.message == "first problem", "none found: the first error");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({kControls}, a);
            a = shellSetAdvance(run, ShellSetEvent::LookupFailed);
            CHECK(a.step == ShellSetStep::Fail && a.message == kShellSetLookupFailed, "an error without text");
        }

        g_context = "the flow: declined, failed, cancelled (I1)";
        {
            ShellSetAction a;
            ShellSetRun run = started({kAlbumArt}, a);
            shellSetAdvance(run, ShellSetEvent::LookupDone);
            CHECK(shellSetAdvance(run, ShellSetEvent::Declined).step == ShellSetStep::Stop, "declined: stop");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({0, kAlbumArt, kControls}, a);
            for (int i = 0; i < 3; i++) shellSetAdvance(run, ShellSetEvent::LookupDone);
            shellSetAdvance(run, ShellSetEvent::Confirmed);
            shellSetAdvance(run, ShellSetEvent::InstallDone);
            a = shellSetAdvance(run, ShellSetEvent::InstallFailed, "Download failed (offline).");
            CHECK(a.step == ShellSetStep::Fail && a.message == "Album Art could not be installed: Download failed (offline).",
                  "a failed install stops the rest, naming the member");
            CHECK(run.installed == Members({0}), "the member installed before stays installed");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({0, kAlbumArt}, a);
            CHECK(shellSetAdvance(run, ShellSetEvent::CancelRequested).step == ShellSetStep::Wait && run.cancelRequested,
                  "Cancel during a lookup: wait for it to report");
            CHECK(shellSetAdvance(run, ShellSetEvent::Cancelled).step == ShellSetStep::Stop,
                  "the lookup stopped (nil, nil): stop, no failure");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({0, kAlbumArt}, a);
            shellSetAdvance(run, ShellSetEvent::CancelRequested);
            CHECK(shellSetAdvance(run, ShellSetEvent::LookupDone).step == ShellSetStep::Stop,
                  "a lookup that finished anyway: stop, nothing more looked up");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({0, kAlbumArt}, a);
            shellSetAdvance(run, ShellSetEvent::LookupDone);
            shellSetAdvance(run, ShellSetEvent::LookupDone);
            shellSetAdvance(run, ShellSetEvent::Confirmed);
            shellSetAdvance(run, ShellSetEvent::CancelRequested);
            a = shellSetAdvance(run, ShellSetEvent::InstallDone);
            CHECK(a.step == ShellSetStep::Stop && run.installed == Members({0}),
                  "Cancel while the bundle moved into place: that install counts, the next one doesn't start");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({0, kAlbumArt}, a);
            shellSetAdvance(run, ShellSetEvent::LookupDone);
            shellSetAdvance(run, ShellSetEvent::LookupDone);
            shellSetAdvance(run, ShellSetEvent::Confirmed);
            shellSetAdvance(run, ShellSetEvent::CancelRequested);
            CHECK(shellSetAdvance(run, ShellSetEvent::InstallFailed, "Cancelled.").step == ShellSetStep::Stop,
                  "an install that failed after Cancel: stop, not a failure");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({0}, a);
            shellSetAdvance(run, ShellSetEvent::LookupDone);
            CHECK(shellSetAdvance(run, ShellSetEvent::Cancelled).step == ShellSetStep::Wait,
                  "nothing in flight while the sheet is up: a stray Cancelled is ignored");
            shellSetAdvance(run, ShellSetEvent::CancelRequested);
            CHECK(shellSetAdvance(run, ShellSetEvent::Confirmed).step == ShellSetStep::Stop,
                  "Cancel before the answer: confirmed or not, nothing installs");
        }
        {
            ShellSetAction a;
            ShellSetRun run = started({0}, a);
            shellSetAdvance(run, ShellSetEvent::CancelRequested);
            shellSetAdvance(run, ShellSetEvent::Cancelled);
            a = shellSetAdvance(run, ShellSetEvent::Start);
            CHECK(a.step == ShellSetStep::LookUp && !run.cancelRequested && run.installed.empty(),
                  "a new start forgets the last run");
        }

        g_context = "the resume note (M5, M7)";
        CHECK(std::string(kShellSetResumeKey) == "jl.dependency.simplaylist_set",
              "in jl_dependency's domain, apart from the core's jl.dependency.resume");
        CHECK(encodeShellSetMembers(three) == "foo_jl_shell 0.2.0;foo_jl_album_art 1.2.0;foo_jl_playback_controls 0.2.0",
              "component file and version, by ;");
        CHECK(encodeShellSetMembers({{kAlbumArt, "1.2|0"}, {kControls, "v0.2.0"}, {7, "1.0.0"}}) ==
                  "foo_jl_playback_controls 0.2.0",
              "a version that doesn't parse, or an unknown member, is left out");
        CHECK(decodeShellSetMembers("foo_jl_album_art 1.2.0;foo_other 1.0.0;foo_jl_shell x;foo_jl_album_art 1.3.0;"
                                    "foo_jl_playback_controls 0.2.0") ==
                  Versions({{kAlbumArt, "1.2.0"}, {kControls, "0.2.0"}}),
              "unknown components, bad versions and repeats skipped");
        const int64_t now = 1800000000;
        const std::string note = encodeShellSetResume(three, "{01234567-89ab-cdef-0123-456789abcdef}", now);
        CHECK(note.compare(0, 16, "v1|foo_jl_shell|") == 0, "the core's format, component foo_jl_shell");
        Versions read;
        std::string page;
        CHECK(decodeShellSetResume(note, now + 30, read, page) && read == three &&
                  page == "{01234567-89ab-cdef-0123-456789abcdef}",
              "round trip: every member waiting, and the page to reopen");
        CHECK(!decodeShellSetResume(note, now + jl_dep::kResumeMaxAgeSeconds + 1, read, page),
              "older than ten minutes: dropped");
        jl_dep::ResumeNote other;
        jl_dep::decodeResume(note, other);
        other.dependent = "Waveform Seekbar";
        CHECK(!decodeShellSetResume(jl_dep::encodeResume(other), now, read, page), "written by another dependent");
        other.dependent = kShellDependentName;
        other.component = "foo_jl_bpm";
        CHECK(!decodeShellSetResume(jl_dep::encodeResume(other), now, read, page), "for another component");
        CHECK(!decodeShellSetResume(encodeShellSetResume({}, "", now), now, read, page), "naming no member");
        CHECK(!decodeShellSetResume("", now, read, page) && !decodeShellSetResume("garbage", now, read, page),
              "empty or garbage");
    }
    TEST_MAIN_END();
}
