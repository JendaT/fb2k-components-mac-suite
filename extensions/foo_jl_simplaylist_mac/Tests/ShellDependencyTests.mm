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
    }
    TEST_MAIN_END();
}
