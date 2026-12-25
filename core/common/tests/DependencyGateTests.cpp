#include "common/DependencyGate.h"
#include "common/tests/Check.h"

using namespace jl::dependency;

namespace {
const std::string kRepo = "owner/suite";
std::string sums() { return std::string(64, 'a') + "  foo.fb2k-component\n"; }
std::string release(const std::string& tag, const std::string& more = "") {
    const std::string base = "https://github.com/" + kRepo + "/releases/download/" + tag + "/";
    return "{\"tag_name\":\"" + tag + "\",\"name\":\"T\",\"draft\":false,\"prerelease\":false" + more + ",\"assets\":["
           "{\"name\":\"foo.fb2k-component\",\"size\":123,\"browser_download_url\":\"" + base + "foo.fb2k-component\"},"
           "{\"name\":\"SHA256SUMS\",\"size\":9,\"digest\":\"sha256:x\",\"browser_download_url\":\"" + base + "SHA256SUMS\"}]}";
}
}

TEST(versions) {
    CHECK_EQ(toString(parseVersion("v1.12.3")), "1.12.3");
    for (const char* bad : {"", "1.2", "1.2.3-beta", " 1.2.3", "1..3", "1.2.99999999999"}) CHECK(!parseVersion(bad).valid);
    CHECK(compare(parseVersion("0.10.0"), parseVersion("0.9.9")) > 0);
    CHECK(compare(Version{}, parseVersion("0.0.1")) < 0);
}

TEST(releaseFromGitHub) {
    const std::vector<Release> all = releasesFromJson("[" + release("foo-v0.9.0") + "," + release("foo-v0.10.0") + "," +
        release("foo-v1.0.0", ",\"draft\":true") + ",3,{\"tag_name\":\"x\"}," + release("bar-v2.0.0") + "]");
    CHECK_EQ(all.size(), 4);
    CHECK(!all[2].draft);                                                            // of equal keys the first
    CHECK_EQ(all[0].assets[1].digest, "sha256:x");
    CHECK_EQ(all[0].assets[0].size, 123);
    const Pick pick = pickRelease({all[0], all[1], all[3]}, kRepo, "foo-v", "foo.fb2k-component");
    CHECK(pick.found);
    CHECK_EQ(toString(pick.version), "0.10.0");
    CHECK_EQ(releasesFromJson(release("foo-v1.0.0")).size(), 1);
    const auto flag = [](const char* value) {
        const std::vector<Release> r = releasesFromJson("{\"tag_name\":\"t\",\"assets\":[],\"prerelease\":false" + std::string(value) + "}");
        return r.at(0).draft;
    };
    CHECK(flag("") && flag(",\"draft\":null") && flag(",\"draft\":\"no\"") && flag(",\"draft\":1") && flag(",\"draft\":0.5"));
    CHECK(!flag(",\"draft\":false") && !flag(",\"draft\":0") && !flag(",\"draft\":0.0"));
    CHECK(releasesFromJson("").empty() && releasesFromJson("{\"message\":\"x\"}").empty() && releasesFromJson("[1").empty());
    CHECK(refNamesFromJson("[{\"ref\":\"refs/tags/a\"},{\"ref\":1},2,{\"ref\":\"b\"}]") == std::vector<std::string>({"refs/tags/a", "b"}));
    CHECK_EQ(releasesPageUrl(kRepo, "foo bar-v"), "https://github.com/owner/suite/releases?q=foo%20bar");
    CHECK_EQ(packageMegabytes(9017754), "8.6 MB");
    CHECK_EQ(findSha256(sums(), "foo.fb2k-component"), std::string(64, 'a'));
}

TEST(whatTheGateSays) {
    const GateNames names{"BPM Analyzer", "0.2.0", "0.1.0", "Waveform"};
    CHECK_EQ(gateMessage(GateState::Missing, names), "Needs BPM Analyzer, a free component from the same suite.");
    CHECK_EQ(gateMessage(GateState::TooOld, names), "BPM Analyzer 0.1.0 is installed; this needs 0.2.0 or later.");
    CHECK_EQ(gateMessage(GateState::RestartPending, names), "BPM Analyzer 0.1.0 is installed. Restart foobar2000 to load it.");
    CHECK_EQ(gateMessage(GateState::BusyElsewhere, names), "BPM Analyzer is being installed from Waveform...");
    CHECK_EQ(gateMessage(GateState::Failed, names), "");
    CHECK_EQ(gateButtons(GateState::Missing, "X").primary.title, "Install X...");
    CHECK_EQ(gateButtons(GateState::TooOld, "X").primary.title, "Update X...");
    CHECK(gateButtons(GateState::RestartPending, "X").primary.action == GateAction::Restart);
    CHECK(gateButtons(GateState::Failed, "X").secondary.action == GateAction::OpenReleasesPage);
    const GateButtons working = gateButtons(GateState::Working, "X");
    CHECK(working.progress && working.secondary.action == GateAction::Cancel && working.primary.action == GateAction::None);
}

TEST(resuming) {
    ResumeNote note;
    note.component = "foo_bpm";
    note.dependent = "Waveform";
    note.pageGuid = "{G}";
    note.version = "0.1.0";
    note.timestamp = 1000;
    const std::string text = encodeResume(note);
    ResumeNote read;
    CHECK(resumeFor(text, "foo_bpm", "Waveform", 1001, read) == Resume::Act);
    CHECK_EQ(read.version, "0.1.0");
    CHECK(resumeFor(text, "foo_bpm", "SimPlaylist", 1001, read) == Resume::Leave);
    CHECK(resumeFor(text, "foo_x", "Waveform", 1001, read) == Resume::Leave);
    CHECK(resumeFor(text, "foo_bpm", "Waveform", 1000 + 90 * 24 * 3600, read) == Resume::Drop);
    CHECK(resumeFor("", "foo_bpm", "Waveform", 1001, read) == Resume::Leave);
    CHECK(resumeFor("junk", "foo_bpm", "Waveform", 1001, read) == Resume::Leave);
}
