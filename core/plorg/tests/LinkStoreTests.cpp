//
//  LinkStoreTests.cpp
//  foo_plorg
//
//  plorg_links.json and the folder rules against tests/fixtures/links.txt, a
//  line for each of LinkCases.h:
//
//    load ok|empty|other|damaged <hash of the message and of what was read>
//    save ok|failed <hash of the message and of the file, its keys sorted>
//    rules ok|refused <hash of what was read>
//    text <hash of the saved rules, keys sorted, and of what is wrong with it as a name>
//
//  "reader" stands for the message where the text is no JSON.
//

#include "common/Codec.h"
#include "common/Json.h"
#include "common/Numbers.h"
#include "common/tests/Check.h"
#include "plorg/LinkStore.h"
#include "plorg/TraktorSync.h"
#include "plorg/tests/FakeDisk.h"
#include "plorg/tests/LinkCases.h"

#include <algorithm>
#include <cstdint>
#include <fstream>
#include <string>

using namespace jl::plorg;

namespace {

const std::string kPath = "/profile/plorg_links.json";

std::string shownHash(const std::string &s) {
    jl::Fnv1a64 h;
    h.add(jl::ByteView(reinterpret_cast<const uint8_t *>(s.data()), s.size()));
    return jl::num::hex(h.state, 16);
}

std::ifstream &recorded() {
    static std::ifstream file(JL_FIXTURES "/links.txt", std::ios::binary);
    return file;
}

std::string nextLine() {
    std::string line;
    CHECK(static_cast<bool>(std::getline(recorded(), line)));
    return line;
}

// How NSJSONSerialization wrote it doesn't matter, what it says does.
std::string sorted(const std::string &json) {
    const auto parsed = jl::parseJson(json);
    if (!parsed) return "unreadable " + json;
    jl::JsonWriteOptions options;
    options.keys = jl::JsonWriteOptions::Keys::Bytes;
    options.escapeSlashes = false;
    return jl::writeJson(parsed.value(), options);
}

LinkStoreData someData(const std::string &id) {
    LinkRecord link;
    link.linkId = id;
    link.kind = "traktor";
    link.hubGuid = "g";
    link.baseHub = {{"a", "A"}};
    LinkStoreData data;
    data.links = {link};
    return data;
}

} // namespace

TEST(loading) {
    for (const link_cases::Case &c : link_cases::files()) {
        jl::MemoryFiles files;
        files.addFile(kPath, c.text);
        LinkStoreData data;
        std::string err;
        const LinkLoad result = loadLinks(files, kPath, link_cases::kProfile, data, err);
        const char *name = result == LinkLoad::Ok ? "ok" : result == LinkLoad::Empty ? "empty" : result == LinkLoad::OtherProfile ? "other" : "damaged";
        if (result == LinkLoad::Damaged && !c.text.empty() && !jl::parseJson(c.text)) {
            CHECK(err.starts_with("plorg_links.json is damaged (") && err.ends_with("); kept as plorg_links.json.bad"));
            err = "reader";
        }
        const std::string line = nextLine();
        // Foundation read an integer beyond 64 bits as 0. No time gets there.
        if (c.name.ends_with("Time=18446744073709551616") || c.name.ends_with("lastSync=18446744073709551616")) {
            CHECK(data.links.size() == 1 && std::max(data.links[0].preWriteTime, data.links[0].lastSync) == INT64_MAX);
        } else {
            CHECK_EQ(c.name + ": load " + name + " " + shownHash(err + "\n" + link_cases::shown(data)), c.name + ": " + line);
        }
        const bool damaged = result == LinkLoad::Damaged;
        CHECK_EQ(files.textAt(damaged ? kPath + ".bad" : kPath).value_or("(none)"), c.text);
        CHECK_EQ(files.exists(kPath), !damaged);
    }
}

TEST(saving) {
    for (const auto &s : link_cases::saved<LinkStoreData, LinkRecord, LinkMatch>()) {
        for (const bool newer : {false, true}) {
            jl::MemoryFiles files;
            plorg_tests::FakeDisk disk(files);
            files.addFolder("/profile");
            if (newer) files.addFile(kPath, link_cases::newerFile());
            std::string err;
            const bool ok = saveLinks(files, disk, kPath, link_cases::kProfile, s.second, err);
            const std::string file = files.exists(kPath) ? sorted(files.textAt(kPath).value_or("")) : "unreadable (none)";
            CHECK_EQ(s.first + ": save " + (ok ? "ok " : "failed ") + shownHash(err + "\n" + file), s.first + ": " + nextLine());
            CHECK(!files.exists(kPath + ".tmp"));
        }
    }
}

TEST(rules) {
    for (const link_cases::Case &c : link_cases::ruleTexts()) {
        std::vector<FolderRule> rules = {FolderRule()};
        const bool ok = rulesFromJSON(c.text, rules);
        CHECK_EQ(c.name + ": rules " + (ok ? "ok " : "refused ") + shownHash(link_cases::shownRules(rules)), c.name + ": " + nextLine());
    }
    for (const std::string &s : link_cases::texts()) {
        FolderRule rule;
        rule.volume = rule.volumeUUID = s;
        rule.prefix = "p";
        rule.folder = "/" + s;
        rule.newTracks = true;
        const std::string json = rulesToJSON({rule, FolderRule()});
        CHECK_EQ("text " + shownHash(sorted(json) + "\n" + traktorNameProblem(s)), nextLine());
    }
    std::string more;
    CHECK(!std::getline(recorded(), more));
}

// A file as the Mac component writes it: read whole, nothing left over to be
// written again, and saved without a change.
TEST(existingFile) {
    const std::string text =
        R"({"sessionRunning":false,"version":1,"links":[{"refused":["r"],"baseHub":[["\/music\/a.mp3","file:///Music/A.mp3"]],)"
        R"("preWriteTime":0,"lostWrite":false,"approvedRemovals":[],"remoteStamp":"16777233:42:1024:1767225600000000000:1767225600000000001",)"
        R"("kind":"traktor","baseRemote":[["/music/a.mp3","Disk/:Music/:A.mp3"]],"preWriteBaseHub":[],"remoteName":"List","hubName":"Sets/List",)"
        R"("skipped":"","state":"ok","linkId":"1","lastSync":1767225600,"preWriteDoubtful":false,"preWriteRemote":[],"preWriteBaseRemote":[],)"
        R"("hubGuid":"{00112233-4455-6677-8899-AABBCCDDEEFF}","firstSync":"","remotePath":"Sets/List","preWriteValid":false,"createFolderPath":[],)"
        R"("remoteId":"0123456789abcdef0123456789abcdef"}],"profile":"/Users/test/Profile","matches":{"file:///Music/A.mp3":{"how":"isrc","id":"7","confirmed":true}}})";
    jl::MemoryFiles files;
    plorg_tests::FakeDisk disk(files);
    files.addFile(kPath, text);
    LinkStoreData data;
    std::string err;
    CHECK(loadLinks(files, kPath, link_cases::kProfile, data, err) == LinkLoad::Ok);
    CHECK_EQ(err, "");
    CHECK_EQ(data.links.size(), 1u);
    if (data.links.size() != 1) return;
    const LinkRecord &link = data.links[0];
    CHECK(!data.sessionRunning && link.state == "ok" && link.createFolderPath.empty() && link.firstSync.empty());
    CHECK(!link.preWriteValid && !link.preWriteDoubtful && !link.lostWrite && link.preWriteTime == 0 && link.preWriteRemote.empty());
    CHECK(link.approvedRemovals.empty() && link.skipped.empty() && link.lastSync == 1767225600);
    CHECK_EQ(link.remoteStamp, "16777233:42:1024:1767225600000000000:1767225600000000001");
    CHECK_EQ(link.baseHub[0].native, "file:///Music/A.mp3");
    CHECK(saveLinks(files, disk, kPath, link_cases::kProfile, data, err));
    CHECK(jl::parseJson(files.textAt(kPath).value_or("")).value() == jl::parseJson(text).value());
}

// Whichever call fails, the file is the old one or the new one.
TEST(savingFails) {
    std::string wanted;
    int failed = 0;
    for (int n = 0;; n++) {  // 0: none
        jl::MemoryFiles files;
        plorg_tests::FakeDisk disk(files);
        files.addFolder("/profile");
        std::string err;
        CHECK(saveLinks(files, disk, kPath, link_cases::kProfile, someData("1"), err));
        const std::string before = files.textAt(kPath).value_or("");
        const int calls = files.calls();
        if (n > 0) files.failCall(n, {jl::ErrorKind::NoSpace, 28, kPath + ": No space left on device"});
        const bool ok = saveLinks(files, disk, kPath, link_cases::kProfile, someData("2"), err);
        const std::string after = files.textAt(kPath).value_or("(none)");
        if (n == 0) wanted = after;
        CHECK_EQ(after, ok ? wanted : before);
        CHECK_EQ(files.paths().size(), 2u);
        if (!ok) {
            failed++;
            CHECK(err.starts_with("cannot ") && err.ends_with(".json: No space left on device") + err.ends_with(".tmp: No space left on device") == 1);
        } else if (n > 0 && files.calls() - calls < n) {
            break;
        }
    }
    CHECK_EQ(failed, 3);
}

TEST(damagedFileThatStays) {
    jl::MemoryFiles files;
    files.addFile(kPath, "x");
    files.failCall(3);
    LinkStoreData data;
    std::string err;
    CHECK(loadLinks(files, kPath, link_cases::kProfile, data, err) == LinkLoad::Damaged);
    CHECK(err.ends_with("; it could not be moved aside"));
    CHECK(files.exists(kPath));

    files.failCall(1, {jl::ErrorKind::Denied, 13, kPath + ": Permission denied"});
    CHECK(loadLinks(files, kPath, link_cases::kProfile, data, err) == LinkLoad::Damaged);
    CHECK_EQ(err, "cannot open plorg_links.json: Permission denied");
    files.setUnreachable("/profile", true);
    CHECK(loadLinks(files, kPath, link_cases::kProfile, data, err) == LinkLoad::Damaged);
    files.setUnreachable("/profile", false);
    CHECK_EQ(files.textAt(kPath).value_or(""), "x");
}

// A known defect: Foundation reads a lone byte 0xA9 as a character, so such a
// tag passes for text that Traktor can store, and the whole edit is refused.
TEST(loneCopyrightByte) {
    CHECK_EQ(traktorNameProblem("\xA9 four"), "");
    CHECK_EQ(traktorNameProblem("\xA8 four"), "Traktor doesn't allow this name.");
}
