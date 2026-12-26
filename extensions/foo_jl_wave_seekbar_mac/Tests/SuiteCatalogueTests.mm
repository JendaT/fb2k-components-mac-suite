//
//  SuiteCatalogueTests.mm
//  foo_wave_seekbar_mac
//
//  The suite popover's list and row states (shared/jl_dependency/
//  jl_suite_core.h): the repository's release list as GitHub gave it on
//  2026-12-24 (78 releases, fields trimmed to those read), and crafted
//  releases that must not be offered. Also the set-aside clean-up for every
//  component, on a scratch folder.
//

#include "TestSupport.h"
#define JL_DEPENDENCY_PREFIX WaveSeekSuiteTest
#include "../../../shared/jl_dependency/JLComponentInstaller.mm"

using namespace jl_dep;

namespace {

const char *const kRepo = "JendaT/fb2k-components-mac-suite";
const std::string kHex(64, 'a');

const SuiteItem *find(const std::vector<SuiteItem> &items, const char *id) {
    for (const SuiteItem &i : items) {
        if (i.component == id) return &i;
    }
    return nullptr;
}

Release made(const std::string &tag, const std::string &asset, const std::string &digest) {
    Release r;
    r.tag = tag;
    r.title = "Some Name v9.9.9";
    Asset a;
    a.name = asset;
    a.size = 1000;
    a.url = releaseAssetURL(kRepo, tag, asset);
    a.digest = digest;
    r.assets.push_back(a);
    return r;
}

void testRecordedList() {
    TEST_CASE("the recorded release list");
    NSString *path = [[[@__FILE__ stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"fixtures"]
        stringByAppendingPathComponent:@"github_suite_releases.json"];
    const auto releases = [JLComponentInstaller releasesFromJSON:[NSData dataWithContentsOfFile:path]];
    CHECK(releases.size() == 78, "every release read");
    const auto items = suiteItems(releases, kRepo);
    CHECK(items.size() == 16, "16 components, one row each");
    const SuiteItem *wave = find(items, "foo_jl_wave_seekbar");
    CHECK(wave && wave->tag == "waveform-seekbar-v2.1.1", "the newest across both tag prefixes");
    const SuiteItem *bio = find(items, "foo_jl_biography");
    CHECK(bio && bio->displayName == "Biography" && bio->tag == "foo_jl_biography-v1.0.0", "Biography by its old tag");
    const SuiteItem *spl = find(items, "foo_jl_simplaylist");
    CHECK(spl && toString(spl->version) == "2.0.1" && spl->sha256.size() == 64, "SimPlaylist 2.0.1 with its digest");
    CHECK(!items.empty() && items.front().displayName == "Album Art", "sorted by name");
    bool described = true;
    for (const SuiteItem &i : items) described &= !i.summary.empty();
    CHECK(described, "every released component has a description");
}

void testRefused() {
    TEST_CASE("what is not offered");
    const std::string sha = "sha256:" + kHex, name = "foo_jl_new.fb2k-component";
    auto count = [&](const Release &r) { return suiteItems({ r }, kRepo).size(); };
    CHECK(count(made("new-v1.0.0", name, sha)) == 1, "a component this build does not know is offered");
    CHECK(suiteItems({ made("new-v1.0.0", name, sha) }, kRepo)[0].displayName == "Some Name", "under its release's title");
    CHECK(count(made("new-v1.0.0", name, "")) == 0, "no digest");
    CHECK(count(made("new-v1.0.0", name, "sha512:" + kHex)) == 0, "another algorithm");
    CHECK(count(made("new-v1.0.0", name, sha + "a")) == 0, "too long");
    CHECK(count(made("new-v1.0.0", name, "sha256:" + std::string(64, 'g'))) == 0, "not hex");
    CHECK(count(made("new-v1.0", name, sha)) == 0, "not X.Y.Z");
    CHECK(count(made("new/../x-v1.0.0", name, sha)) == 0, "a tag with a path in it");
    CHECK(count(made("new-v1.0.0", "foo_jl_../x.fb2k-component", sha)) == 0, "an asset with a path in it");
    CHECK(count(made("new-v1.0.0", "foo_other.fb2k-component", sha)) == 0, "not one of the suite");
    Release r = made("new-v1.0.0", name, sha);
    r.assets[0].url = "https://github.com/someone/else/releases/download/new-v1.0.0/" + name;
    CHECK(count(r) == 0, "served from another repository");
    r = made("new-v1.0.0", name, sha);
    r.draft = true;
    CHECK(count(r) == 0, "a draft");
    r = made("new-v1.0.0", name, sha);
    r.prerelease = true;
    CHECK(count(r) == 0, "a prerelease");
    const auto two = suiteItems({ made("new-v1.10.0", name, sha), made("old-v1.9.0", name, sha) }, kRepo);
    CHECK(two.size() == 1 && two[0].tag == "new-v1.10.0", "the newer of two prefixes, by number");
}

void testStates() {
    TEST_CASE("row states");
    const Version v1 = parseVersion("1.0.0"), v2 = parseVersion("2.0.0");
    auto state = [](bool loaded, bool onDisk, Version disk, bool changed, bool flat, Version released) {
        SuiteFacts f;
        f.loaded = loaded;
        f.onDisk = onDisk;
        f.diskVersion = disk;
        f.changedSinceLaunch = changed;
        f.flatCopy = flat;
        return suiteState(f, released);
    };
    CHECK(state(false, false, {}, false, false, v1) == SuiteState::Missing, "not there");
    CHECK(state(true, true, v1, false, false, v1) == SuiteState::Installed, "current");
    CHECK(state(true, true, v1, false, false, v2) == SuiteState::UpdateAvailable, "older");
    CHECK(state(true, true, v2, false, false, v1) == SuiteState::Installed, "a newer build is never downgraded");
    CHECK(state(true, true, {}, false, false, v2) == SuiteState::Installed, "an unreadable version is left alone");
    CHECK(state(true, true, v2, true, false, v2) == SuiteState::RestartPending, "just updated");
    CHECK(state(false, true, v2, true, false, v2) == SuiteState::RestartPending, "just installed");
    CHECK(state(false, true, v2, false, false, v2) == SuiteState::NotLoaded, "there at launch, not loaded");
    CHECK(state(true, false, {}, false, false, v2) == SuiteState::Elsewhere, "loaded from another place");
    CHECK(state(false, false, {}, false, true, v2) == SuiteState::Conflict, "a flat copy");
    CHECK(!suiteOffers(SuiteState::Conflict) && !suiteOffers(SuiteState::Elsewhere) && suiteOffers(SuiteState::Missing),
          "never a second copy");
}

void testRestartNote() {
    TEST_CASE("what a restart is for");
    CHECK(suiteRestartNote({}).empty() && suiteRestartReason({}).empty(), "nothing changed");
    CHECK(suiteRestartNote({ "SimPlaylist" }) == "Restart to load the new SimPlaylist", "one, by name");
    CHECK(suiteRestartNote({ "Tidal", "Plorg" }) == "Restart to load 2 new components", "more, by number");
    CHECK(suiteRestartReason({ "Tidal", "Plorg" }) == "Installed since foobar2000 started: Tidal, Plorg", "all names");
}

void testCleanUp() {
    TEST_CASE("set-aside bundles of every component");
    const std::string uuid = "01234567-89AB-CDEF-0123-456789ABCDEF";
    CHECK(componentFromSetAside("foo_jl_bpm-" + uuid + ".component") == "foo_jl_bpm", "named");
    CHECK(componentFromSetAside("foo_jl_bpm.component").empty() && componentFromSetAside("x-" + uuid + ".component").empty(),
          "anything else");
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    NSString *user = [root stringByAppendingPathComponent:@"user-components"];
    NSString *aside = [root stringByAppendingPathComponent:@".jl-install/set-aside"];
    auto make = [&](NSString *path) { [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil]; };
    NSString *suffix = [NSString stringWithFormat:@"-%s.component", uuid.c_str()];
    make([user stringByAppendingPathComponent:@"foo_jl_aa/foo_jl_aa.component"]);
    make([user stringByAppendingPathComponent:@"foo_jl_bb"]);
    make([aside stringByAppendingPathComponent:[@"foo_jl_aa" stringByAppendingString:suffix]]);
    make([aside stringByAppendingPathComponent:[@"foo_jl_bb" stringByAppendingString:suffix]]);
    make([aside stringByAppendingPathComponent:@"something else"]);
    [JLComponentInstaller cleanUpSuiteAtLaunch:user];
    [JLComponentInstaller cleanUpSuiteAtLaunch:user];   // the next component does the same
    NSArray *left = [fm contentsOfDirectoryAtPath:aside error:nil];
    CHECK(left.count == 1 && [left[0] isEqualToString:@"something else"], "the replaced ones are gone, nothing else");
    CHECK([fm fileExistsAtPath:[user stringByAppendingPathComponent:@"foo_jl_bb/foo_jl_bb.component"]],
          "a bundle whose replacement never arrived is back");
    [fm removeItemAtPath:root error:nil];
}

} // namespace

int main() {
    @autoreleasepool {
        testRecordedList();
        testRefused();
        testStates();
        testRestartNote();
        testCleanUp();
    }
    return testsupport::summarize("SuiteCatalogueTests");
}
