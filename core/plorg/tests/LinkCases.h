//
//  LinkCases.h
//
//  What tests/fixtures/links.txt was recorded from: links files with every kind of value in every field, odd files,
//  and data with odd text that is saved. The same for the folder rules in the settings.
//  The file that includes this one says first where LinkStoreData and the others are, by a using directive.
//

#pragma once

#include <cstddef>
#include <string>
#include <utility>
#include <vector>

namespace link_cases {

inline const std::string kProfile = "/Users/test/Profile";

struct Case {
    std::string name, text;
};

inline const std::vector<std::string> &values() {
    static const std::vector<std::string> kValues = {
        "null", "true", "false", "0", "1", "-1", "1.9", "-1.9", "0.5", "0.0", "1e30", "-1e30", "1e2", "12345678901234567890", "9223372036854775807",
        "-9223372036854775808", "18446744073709551616", "1700000000000.5", "\"\"", "\"x\"", "\"5\"", "\"a\\u0000b\"", "\"\\ufeffx\"",
        "\"\\ufeff\xC3\xA9\"", "\"Caf\xC3\xA9 Cafe\xCC\x81\"", "\"\\ud83c\\udfb5 \\/ \\\\ \\\"\"", "[]", "{}", "[\"a\"]", "[\"a\",\"b\"]", "[\"a\",1]", "[null]", "[[]]",
        "[[\"a\"]]", "[[\"a\",\"b\"]]", "[[\"a\",\"b\",\"c\"]]", "[[\"a\",\"b\"],[\"a\",\"b\"]]", "[[\"a\",null]]", "[{\"a\":\"b\"}]",
        "{\"a\":1}", "{\"a\":{}}", "{\"a\":{\"id\":\"1\",\"how\":\"tag\",\"confirmed\":1}}", "{\"a\":{\"id\":1}}",
        "{\"a\":{\"confirmed\":\"x\"}}", "{\"a\\u0000b\":{\"id\":\"x\"}}",
    };
    return kValues;
}

inline const std::vector<std::string> &linkFields() {
    static const std::vector<std::string> kFields = {
        "linkId", "kind", "hubGuid", "hubName", "remoteId", "remotePath", "remoteName", "state", "createFolderPath", "firstSync",
        "baseHub", "baseRemote", "refused", "approvedRemovals", "skipped", "preWriteValid", "preWriteDoubtful", "preWriteRemote",
        "preWriteBaseHub", "preWriteBaseRemote", "preWriteTime", "lostWrite", "remoteStamp", "lastSync", "unknown",
    };
    return kFields;
}

// field = value in one link, or without the field if the value is empty.
inline std::string linkFile(const std::string &field, const std::string &value) {
    std::string link;
    const std::vector<std::pair<std::string, std::string>> plain = {
        {"linkId", "\"1\""}, {"kind", "\"traktor\""}, {"hubGuid", "\"g\""}, {"baseHub", "[]"}, {"baseRemote", "[]"},
    };
    for (const auto &p : plain) {
        if (p.first != field) link += (link.empty() ? "\"" : ",\"") + p.first + "\":" + p.second;
    }
    if (!value.empty()) link += (link.empty() ? "\"" : ",\"") + field + "\":" + value;
    return "{\"profile\":\"" + kProfile + "\",\"links\":[{" + link + "}]}";
}

inline std::vector<Case> files() {
    std::vector<Case> out;
    for (const std::string &field : linkFields()) {
        for (const std::string &value : values()) out.push_back({"link." + field + "=" + value, linkFile(field, value)});
        out.push_back({"link without " + field, linkFile(field, "")});
    }
    for (const std::string &value : values()) {
        const std::string profile = "\"profile\":\"" + kProfile + "\"";
        out.push_back({"profile=" + value, "{\"profile\":" + value + ",\"links\":[]}"});
        out.push_back({"links=" + value, "{" + profile + ",\"links\":" + value + "}"});
        out.push_back({"matches=" + value, "{" + profile + ",\"links\":[],\"matches\":" + value + "}"});
        out.push_back({"sessionRunning=" + value, "{" + profile + ",\"links\":[],\"sessionRunning\":" + value + "}"});
        out.push_back({"version=" + value, "{" + profile + ",\"links\":[],\"version\":" + value + "}"});
        out.push_back({"the file is " + value, value});
    }
    const std::string good = linkFile("lastSync", "5");
    const std::string head = "{\"profile\":\"" + kProfile + "\",\"links\":[]";
    const std::vector<Case> odd = {
        {"nothing", ""},
        {"white space", " \n\t"},
        {"byte order mark", "\xEF\xBB\xBF" + good},
        {"white space around", " \n" + good + "\r\n "},
        {"after the end", good + "x"},
        {"twice", good + good},
        {"cut", good.substr(0, good.size() - 3)},
        {"comma at the end of an object", head + ",}"},
        {"comma at the end of a list", "{\"profile\":\"" + kProfile + "\",\"links\":[],\"x\":[1,]}"},
        {"two commas", head + ",,\"x\":1}"},
        {"one key twice", head + ",\"sessionRunning\":true,\"sessionRunning\":false}"},
        {"profile twice", "{\"profile\":\"/other\",\"profile\":\"" + kProfile + "\",\"links\":[]}"},
        {"leading zero", head + ",\"x\":01}"},
        {"not a number", head + ",\"x\":NaN}"},
        {"plus sign", head + ",\"x\":+1}"},
        {"raw tab in text", head + ",\"x\":\"a\tb\"}"},
        {"lone surrogate", head + ",\"x\":\"\\ud800\"}"},
        {"bad UTF-8", head + ",\"x\":\"\xFF\"}"},
        {"lone 0xA9", head + ",\"x\":\"\xA9\"}"},
        {"NUL at the end", good + std::string(1, '\0')},
        {"comment", "/* x */" + good},
        {"single quotes", "{'profile':1}"},
        {"another profile", "{\"profile\":\"/other\",\"links\":7}"},
        {"another profile, longer", "{\"profile\":\"" + kProfile + "/\",\"links\":[]}"},
        {"profile with escapes", "{\"profile\":\"\\/Users\\u002ftest\\/Profile\",\"links\":[]}"},
        {"second link bad", "{\"profile\":\"" + kProfile + "\",\"links\":[{\"linkId\":\"1\",\"kind\":\"k\",\"hubGuid\":\"g\",\"baseHub\":[],\"baseRemote\":[]},{\"linkId\":\"2\"}]}"},
    };
    out.insert(out.end(), odd.begin(), odd.end());
    return out;
}

// Text that Foundation and a plain UTF-8 check don't see in the same way.
inline std::vector<std::string> texts() {
    return {
        "", "plain", "a/b\\c \"d\"", "line\nbreak\ttab\x01\x1F\x7F", std::string("a\0b", 3), "Caf\xC3\xA9", "Cafe\xCC\x81", "\xF0\x9F\x8E\xB5",
        "\xE2\x80\xA8", "\xEF\xBB\xBF", "\xEF\xBB\xBF" "abc", "\xEF\xBB\xBF" "\xC3\xA9", "a\xEF\xBB\xBF", "\xEF\xBB\xBF\xEF\xBB\xBF" "a", "\xA9", "\xA9 four", "a\xA9" "b", "\xC3\xA9\xA9", "\xA9\xA9",
        "\xA9\xFF", "\xFF", "a\xC3", "\xED\xA0\x80", "\xC0\xAF", "\xF4\x90\x80\x80", "\xEF\xBF\xBE", "\xEF\xBF\xBF", "\xEF\xBF\xBD", "\xC2\xA9", "\xC2\x85",
        "\xE2\xA9", "\xF0\x9F\xA9", "\xEF\xBB\xBF\xA9", "\xEF\xBB\xBF\xFF",
    };
}

template <typename Data, typename Link, typename Match>
std::vector<std::pair<std::string, Data>> saved() {
    std::vector<std::pair<std::string, Data>> out;
    auto link = [](const std::string &id) {
        Link l;
        l.linkId = id;
        l.kind = "traktor";
        l.hubGuid = "g";
        return l;
    };
    out.push_back({"nothing", Data()});
    for (const std::string &s : texts()) {
        const std::string name = std::to_string(out.size());
        Data d;
        d.links = {link("1")};
        d.links[0].hubName = s;
        d.links[0].refused = {s, "x", s};
        d.links[0].baseHub.push_back({s, "n"});
        out.push_back({"text " + name, d});
        Data ids;
        ids.links = {link(s), link("2")};
        out.push_back({"linkId " + name, ids});
        Data matches;
        Match m;
        m.id = s;
        matches.matches[s] = m;
        m.id = "other";
        matches.matches["\xEF\xBF\xBD"] = m;
        out.push_back({"match " + name, matches});
    }
    Data full;
    full.sessionRunning = true;
    full.links = {link("2"), link("1")};
    Link &l = full.links[0];
    l.remoteId = "r"; l.remotePath = "p/q"; l.remoteName = "q"; l.state = "createPending"; l.createFolderPath = {"a", "b"};
    l.firstSync = "merge"; l.baseRemote.push_back({"i", "n"}); l.approvedRemovals = {"z"}; l.skipped = "0123";
    l.preWriteValid = l.preWriteDoubtful = l.lostWrite = true; l.preWriteRemote = {"w"}; l.preWriteBaseHub.push_back({"1", "2"});
    l.preWriteBaseRemote.push_back({"3", "4"}); l.preWriteTime = INT64_MAX; l.remoteStamp = "1:2:3:4:5"; l.lastSync = INT64_MIN;
    out.push_back({"everything", full});
    return out;
}

// What is there when it is saved: nothing, or a file of a newer version.
inline const std::string &newerFile() {
    static const std::string kFile =
        "{\"version\":2,\"profile\":\"" + kProfile + "\",\"mood\":[1,{\"x\":null}],\"links\":["
        "{\"linkId\":\"1\",\"kind\":\"k\",\"hubGuid\":\"g\",\"baseHub\":[],\"baseRemote\":[],\"colour\":\"red\",\"lastSync\":7},"
        "{\"linkId\":\"2\",\"kind\":\"k\",\"hubGuid\":\"h\",\"baseHub\":[],\"baseRemote\":[],\"colour\":\"blue\"},"
        "{\"linkId\":\"2\",\"kind\":\"k\",\"hubGuid\":\"h\",\"baseHub\":[],\"baseRemote\":[],\"colour\":\"green\"}],"
        "\"matches\":{\"old\":{\"id\":\"1\",\"extra\":true}}}";
    return kFile;
}

template <typename Data>
std::string shown(const Data &data) {
    std::string out = data.sessionRunning ? "running" : "not running";
    auto add = [&](const std::string &s) { out += "|" + std::to_string(s.size()) + ":" + s; };
    auto list = [&](const auto &strings) { out += "|["; for (const auto &s : strings) add(s); out += "]"; };
    auto items = [&](const auto &all) { out += "|["; for (const auto &i : all) { add(i.id); add(i.native); } out += "]"; };
    for (const auto &l : data.links) {
        out += "\nlink";
        for (const std::string *s : {&l.linkId, &l.kind, &l.hubGuid, &l.hubName, &l.remoteId, &l.remotePath, &l.remoteName, &l.state,
                                     &l.firstSync, &l.skipped, &l.remoteStamp}) add(*s);
        list(l.createFolderPath); list(l.refused); list(l.approvedRemovals); list(l.preWriteRemote);
        items(l.baseHub); items(l.baseRemote); items(l.preWriteBaseHub); items(l.preWriteBaseRemote);
        out += l.preWriteValid ? "|1" : "|0";
        out += l.preWriteDoubtful ? "|1" : "|0";
        out += l.lostWrite ? "|1" : "|0";
        out += "|" + std::to_string(l.preWriteTime) + "|" + std::to_string(l.lastSync);
    }
    for (const auto &m : data.matches) {
        out += "\nmatch";
        add(m.first); add(m.second.id); add(m.second.how);
        out += m.second.confirmed ? "|1" : "|0";
    }
    return out;
}

inline std::vector<Case> ruleTexts() {
    std::vector<Case> out;
    for (const char *field : {"volume", "prefix", "folder", "volumeUUID", "newTracks", "unknown"}) {
        for (const std::string &value : values()) {
            out.push_back({std::string("rule.") + field + "=" + value, std::string("[{\"") + field + "\":" + value + "}]"});
        }
    }
    for (const std::string &value : values()) {
        out.push_back({"the rules are " + value, value});
        out.push_back({"a rule is " + value, "[{\"volume\":\"v\"}," + value + "]"});
    }
    out.push_back({"no text", ""});
    out.push_back({"comma at the end", "[{\"volume\":\"v\"},]"});
    out.push_back({"byte order mark", "\xEF\xBB\xBF[]"});
    return out;
}

template <typename Rule>
std::string shownRules(const std::vector<Rule> &rules) {
    std::string out;
    for (const Rule &r : rules) {
        for (const std::string *s : {&r.volume, &r.prefix, &r.folder, &r.volumeUUID}) out += std::to_string(s->size()) + ":" + *s + "|";
        out += r.newTracks ? "new\n" : "\n";
    }
    return out;
}

} // namespace link_cases
