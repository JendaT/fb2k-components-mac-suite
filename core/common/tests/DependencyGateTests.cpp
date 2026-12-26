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
    CHECK_EQ(all[0].notes, "");
    CHECK_EQ(releasesFromJson(release("foo-v1.0.0", ",\"body\":\"## A\\r\\n- b\"")).at(0).notes, "## A\r\n- b");
    CHECK_EQ(releasesFromJson(release("foo-v1.0.0", ",\"body\":null")).at(0).notes, "");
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

TEST(whichRelease) {
    const auto made = [](const std::string& tag, bool draft = false, bool prerelease = false) {
        Release r{tag, "T", "", draft, prerelease, {}};
        for (const char* name : {"foo.fb2k-component", "SHA256SUMS"}) r.assets.push_back({name, 1, releaseAssetURL(kRepo, tag, name), ""});
        return r;
    };
    const auto tagOf = [](const std::vector<Release>& all) { return pickRelease(all, kRepo, "foo-v", "foo.fb2k-component").tag; };
    Release elsewhere = made("foo-v3.0.0"), sumsElsewhere = made("foo-v3.0.0"), bare = made("foo-v3.0.0");
    elsewhere.assets[0].url = "https://github.com/someone/else/releases/download/foo-v3.0.0/foo.fb2k-component";
    sumsElsewhere.assets[1].url = releaseAssetURL(kRepo, "foo-v1.0.0", "SHA256SUMS");
    bare.assets.pop_back();
    CHECK_EQ(tagOf({made("foo-v1.0.0"), made("foo-v1.2.0"), made("foo-v4.0.0", true), made("foo-v4.0.0", false, true), made("foo-v4.0.0-rc1"),
                    made("foox-v9.0.0"), elsewhere, sumsElsewhere, bare}), "foo-v1.2.0");
    CHECK_EQ(tagOf({elsewhere}), "");
    CHECK(!pickRelease({made("foo-v1.0.0")}, "someone/else", "foo-v", "foo.fb2k-component").found);
    CHECK(newestTags({"refs/tags/foo-v0.1.0", "refs/tags/foo-v0.10.0", "refs/tags/foo-v0.9.1", "refs/tags/foo-v1.0.0-rc1", "refs/tags/foox-v5.0.0",
                      "refs/heads/foo-v9.0.0"}, "foo-v", 2) == std::vector<std::string>({"foo-v0.10.0", "foo-v0.9.1"}));
}

TEST(checksums) {
    const std::string hex = std::string(32, 'a') + std::string(32, '7'), name = "foo.fb2k-component";
    CHECK_EQ(findSha256(hex + " *" + name + "\r\n", name), hex);
    CHECK_EQ(findSha256(std::string(32, 'A') + std::string(32, '7') + "  " + name, name), hex);
    CHECK_EQ(findSha256(sums() + sums(), name), "");                                 // listed twice
    CHECK_EQ(findSha256(sums() + hex + "  " + name, name), "");
    CHECK_EQ(findSha256(hex + "  " + name + ".bak\n" + hex + "  x\n", name), "");
    CHECK_EQ(findSha256(hex.substr(1) + "  " + name, name), "");
    CHECK_EQ(findSha256(std::string(64, 'g') + "  " + name, name), "");
}

TEST(downloadHosts) {
    for (const char* host : {"github.com", "api.github.com", "objects.githubusercontent.com", "Release-Assets.GitHubUserContent.com"}) {
        CHECK(allowedDownloadHost("https", host));
        CHECK(!allowedDownloadHost("http", host));
    }
    for (const char* host : {"", "example.com", "raw.githubusercontent.com", "gist.githubusercontent.com", "githubusercontent.com", "evilgithub.com",
                             "github.com.evil.example"}) {
        CHECK(!allowedDownloadHost("https", host));
    }
}

TEST(archives) {
    const std::string inside = "mac/foo.component/", fields = "  3.0 unx      243 bx defN 26-Nov-03 23:39 ";
    const std::string exe = "-rwxr-xr-x" + fields + inside + "Contents/MacOS/foo\n";
    const auto check = [&](const std::string& listing) { return checkArchiveListing(listing, "foo.component", "foo"); };
    const std::string good = "Archive:  /tmp/foo.fb2k-component\nZip file size: 1 bytes, number of entries: 3\n"
                             "drwxr-xr-x" + fields + "mac/\ndrwxr-xr-x" + fields + inside + "\n" + exe;
    const ArchiveCheck ok = check(good + "-rw-r--r--" + fields + inside + "with space.txt\r\n4 files, 9 bytes uncompressed, 8 bytes compressed:  1.0%\n");
    CHECK(ok.ok);
    CHECK_EQ(ok.reason, "");
    CHECK_EQ(ok.files, 2);
    CHECK(check(exe + "1 file, 1 bytes uncompressed, 1 bytes compressed:  0.0%\n").ok);
    for (const std::string& name : {inside + "../../evil", inside + "..", std::string("/etc/evil"), std::string("evil"), std::string("mac/evil"),
                                    std::string("mac/other.component/x"), inside + "a\\b", inside + "a\tb", inside + "folder/", std::string()}) {
        const ArchiveCheck refused = check(good + "-rw-r--r--" + fields + name + "\n");
        CHECK(!refused.ok && !refused.reason.empty());
    }
    CHECK(!check(good + "lrwxr-xr-x" + fields + inside + "link\n").ok);
    CHECK(!check(good + "prw-r--r--" + fields + inside + "pipe\n").ok);
    CHECK(!check(good + "drwxr-xr-x" + fields + inside + "folder\n").ok);
    CHECK(!check(good + "-rw-a--     2.0 fat      243 bx defN 26-Nov-03 23:39 " + inside + "x\n").ok);
    CHECK(!check(good + "-rw-r--r--  3.0 fat      243 bx defN 26-Nov-03 23:39 " + inside + "x\n").ok);
    CHECK(!check(good + "junk\n").ok);
    CHECK(!check("").ok);
    CHECK(!check("-rw-r--r--" + fields + inside + "Contents/MacOS/foo\n").ok);       // can't be run
    CHECK(!check("-rwxr-xr-x" + fields + inside + "Contents/MacOS/other\n").ok);
}

TEST(gateStates) {
    const Version none, older = parseVersion("0.0.9"), least = parseVersion("0.1.0");
    CHECK(gateState(true, least, least, false, false, false) == GateState::Available);
    CHECK(gateState(true, older, least, false, false, true) == GateState::Available);
    CHECK(gateState(true, least, least, true, false, false) == GateState::Working);
    CHECK(gateState(false, none, least, false, false, false) == GateState::Missing);
    CHECK(gateState(false, older, least, false, false, false) == GateState::TooOld);
    CHECK(gateState(false, least, least, false, false, false) == GateState::RestartPending);
    CHECK(gateState(false, none, least, false, true, false) == GateState::Failed);
    CHECK(gateState(false, none, least, false, true, true) == GateState::BusyElsewhere);
}

TEST(resumeNotes) {
    ResumeNote note{"foo", "{G}", "W", "0.1.0", 1000};
    CHECK(resumeIsFresh(note, 1000 + kResumeMaxAgeSeconds) && !resumeIsFresh(note, 1001 + kResumeMaxAgeSeconds));
    CHECK(resumeIsFresh(note, 940) && !resumeIsFresh(note, 939));                    // from the future
    CHECK_EQ(encodeResume(note), "v1|foo|{G}|W|0.1.0|1000");
    for (const char* bad : {"", "v2|foo|g|W|0.1.0|1", "v1|foo|g|W|0.1.0|12x", "v1|foo|g|W|0.1.0|", "v1||g|W|0.1.0|1", "v1|foo|g|W|0.1.0|1|2"}) {
        CHECK(!decodeResume(bad, note));
    }
}

TEST(theSuite) {
    const std::string sha = "sha256:" + std::string(64, 'A'), name = "foo_jl_new.fb2k-component";
    const auto made = [&](const std::string& tag, const std::string& asset, const std::string& digest) {
        return Release{tag, "Some Name v9.9.9", "", false, false, {{asset, 1000, releaseAssetURL(kRepo, tag, asset), digest}}};
    };
    const auto offered = [](const Release& r) { return suiteItems({r}, kRepo).size(); };
    const std::vector<SuiteItem> one = suiteItems({made("new-v1.0.0", name, sha)}, kRepo);
    CHECK_EQ(one.size(), 1);
    CHECK_EQ(one.at(0).displayName, "Some Name");                                    // unknown to this build: its release's title
    CHECK_EQ(one.at(0).sha256, std::string(64, 'a'));
    for (const std::string& digest : {std::string(), "sha512:" + std::string(64, 'a'), sha + "a", "sha256:" + std::string(64, 'g')}) {
        CHECK_EQ(offered(made("new-v1.0.0", name, digest)), 0);
    }
    for (const char* tag : {"new-v1.0", "new/../x-v1.0.0", "v1.0.0", "-v1.0.0"}) CHECK_EQ(offered(made(tag, name, sha)), 0);
    for (const char* asset : {"foo_jl_../x.fb2k-component", "foo_other.fb2k-component", "foo_jl_.fb2k-component", "foo_jl_New.fb2k-component"}) {
        CHECK_EQ(offered(made("new-v1.0.0", asset, sha)), 0);
    }
    Release r = made("new-v1.0.0", name, sha);
    r.assets[0].url = "https://github.com/someone/else/releases/download/new-v1.0.0/" + name;
    CHECK_EQ(offered(r), 0);
    r = made("new-v1.0.0", name, sha);
    r.draft = true;
    CHECK_EQ(offered(r), 0);
    r.draft = false;
    r.prerelease = true;
    CHECK_EQ(offered(r), 0);
    const std::vector<SuiteItem> sorted = suiteItems({made("new-v1.10.0", name, sha), made("old-v1.9.0", name, sha),
                                                      made("bpm-v0.1.0", "foo_jl_bpm.fb2k-component", sha)}, kRepo);
    CHECK_EQ(sorted.size(), 2);
    CHECK_EQ(sorted.at(0).displayName, "BPM Analyzer");
    CHECK_EQ(sorted.at(1).tag, "new-v1.10.0");
    const std::string uuid = "-01234567-89AB-CDEF-0123-456789ABCDEF.component";
    CHECK_EQ(componentFromSetAside("foo_jl_bpm" + uuid), "foo_jl_bpm");
    CHECK(componentFromSetAside("foo_jl_bpm.component").empty() && componentFromSetAside("x" + uuid).empty());
}

TEST(guidesAndNotes) {
    CHECK_EQ(guideFile("foo_jl_wave_seekbar"), "waveform.md");
    CHECK_EQ(guideFile("foo_jl_remote"), "remote.md");
    CHECK_EQ(guideFile("foo_jl_new_one"), "new_one.md");
    CHECK_EQ(guideFile("../x"), "");
    CHECK(knownComponent("foo_jl_new_one") == nullptr);
    CHECK_EQ(std::string(knownComponent("foo_jl_remote")->displayName), "LAN Remote");
    CHECK_EQ(std::string(knownComponent("foo_jl_playback_controls")->page), "playback-controls");

    const auto made = [](const std::string& tag, const std::string& component) {
        Release r;
        r.tag = tag;
        r.notes = tag;
        r.assets.push_back({component + ".fb2k-component", 1, "", ""});
        return r;
    };
    std::vector<Release> all = {made("a-v1.0.0", "foo_jl_a"), made("a-v1.2.0", "foo_jl_a"), made("b-v3.0.0", "foo_jl_b"),
                                made("a-v1.1.0", "foo_jl_a"), made("a-v2.0.0", "foo_jl_a"), made("a-v3.0.0", "foo_jl_a")};
    all[4].draft = true;
    all[5].prerelease = true;
    const auto notes = [&](const char* component, const char* installed) {
        std::string s;
        for (const SuiteNotes& n : suiteNotes(all, component, parseVersion(installed))) s += n.markdown + " ";
        return s;
    };
    CHECK_EQ(notes("foo_jl_a", "1.0.0"), "a-v1.2.0 a-v1.1.0 ");
    CHECK_EQ(notes("foo_jl_a", "1.2.0"), "a-v1.2.0 ");       // current: the newest
    CHECK_EQ(notes("foo_jl_a", ""), "a-v1.2.0 ");            // not installed
    CHECK_EQ(notes("foo_jl_c", ""), "");
}

TEST(whatARestartIsFor) {
    CHECK(suiteRestartNote({}).empty() && suiteRestartReason({}).empty());
    CHECK_EQ(suiteRestartNote({"SimPlaylist"}), "Restart to load the new SimPlaylist");
    CHECK_EQ(suiteRestartNote({"Tidal", "Plorg"}), "Restart to load 2 new components");
    CHECK_EQ(suiteRestartReason({"Tidal", "Plorg"}), "Installed since foobar2000 started: Tidal, Plorg");
}

TEST(suiteRows) {
    const Version one = parseVersion("1.0.0"), two = parseVersion("2.0.0");
    const auto state = [](bool loaded, bool onDisk, Version disk, bool changed, bool flat, Version released) {
        return suiteState({loaded, onDisk, disk, changed, flat}, released);
    };
    CHECK(state(false, false, {}, false, false, one) == SuiteState::Missing);
    CHECK(state(true, true, one, false, false, one) == SuiteState::Installed);
    CHECK(state(true, true, one, false, false, two) == SuiteState::UpdateAvailable);
    CHECK(state(true, true, two, false, false, one) == SuiteState::Installed);       // never a downgrade
    CHECK(state(true, true, {}, false, false, two) == SuiteState::Installed);        // an unreadable version isn't an old one
    CHECK(state(true, true, two, true, false, two) == SuiteState::RestartPending);
    CHECK(state(false, true, two, false, false, two) == SuiteState::NotLoaded);
    CHECK(state(true, false, {}, false, false, two) == SuiteState::Elsewhere);
    CHECK(state(true, true, one, false, true, two) == SuiteState::Conflict);
    for (SuiteState s : {SuiteState::Installed, SuiteState::RestartPending, SuiteState::NotLoaded, SuiteState::Elsewhere, SuiteState::Conflict}) {
        CHECK(!suiteOffers(s));
    }
    CHECK(suiteOffers(SuiteState::Missing) && suiteOffers(SuiteState::UpdateAvailable));
}
