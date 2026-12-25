//
//  IntakeDoctorTests.mm
//  foo_jl_intake_mac
//
//  Unit tests for IntakeDoctor (doc 03 v1.4 doctor data, doc 04
//  "Requirements"): parsing full data, nulls, an unknown tool key, an
//  unknown python error, wrong types and a non-object; every findings row;
//  the card's summary line.
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//

// TEST_DEPS: src/Core/IntakeJsonNS.mm

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeDoctor.h"
#include "TestHarness.h"
#include "intake/IntakeJson.h"

using namespace intake;

namespace {

Json json(const char *text) {
    return parseJsonValue(text);
}

Json text(const char *value) {
    return Json::string(value);
}

const Json kNull;

Json fullData() {
    return json(R"({"python":{"path":"/opt/homebrew/bin/python3","source":"beets","version":"3.13.1","error":null},
        "beets":"2.3.1","mutagen":"1.47.0",
        "scripts":{"shim":"/x/scripts/beets_identify.py","tag_io":"/x/scripts/tag_io.py"},"shim_override":false,
        "tools":{"unar":"/opt/homebrew/bin/unar","flac":"/opt/homebrew/bin/flac",
                 "7z":"/opt/homebrew/bin/7zz","metaflac":"/opt/homebrew/bin/metaflac"},
        "discogs_token":"ok","discogs_token_file":"/Users/x/.config/intake/discogs_token"})");
}

// Sets data[object][key].
void setIn(Json &data, const char *object, const char *key, Json value) {
    Json inner = *data.find(object);
    inner.set(key, std::move(value));
    data.set(object, std::move(inner));
}

DoctorData parsed(const Json &data) {
    DoctorData d;
    std::string why;
    CHECK(parseDoctorData(data, d, why), "parses");
    CHECK(why.empty(), "no reason");
    return d;
}

std::string whyNot(const Json &data) {
    DoctorData d;
    std::string why;
    return parseDoctorData(data, d, why) ? std::string("<parsed>") : why;
}

const DoctorFinding *findingFor(const std::vector<DoctorFinding> &findings, const std::string &key) {
    for (const DoctorFinding &f : findings) {
        if (f.key == key) return &f;
    }
    return nullptr;
}

} // anonymous namespace

static void testParse() {
    g_context = "parse";
    DoctorData d = parsed(fullData());
    CHECK(d.python.path == "/opt/homebrew/bin/python3" && d.python.source == "beets", "python path and source");
    CHECK(d.python.version == std::optional<std::string>("3.13.1") && !d.python.error, "python version, no error");
    CHECK(d.beets == std::optional<std::string>("2.3.1") && d.mutagen == std::optional<std::string>("1.47.0"),
          "beets and mutagen");
    CHECK(d.shimScript && d.tagIoScript && !d.shimOverride, "scripts and no override");
    CHECK_EQ(d.tools.size(), 4, "four tools");
    CHECK(d.tools.size() == 4 && d.tools[0].first == "flac" && d.tools[1].first == "metaflac" &&
              d.tools[2].first == "7z" && d.tools[3].first == "unar",
          "tools in the fixed order");
    CHECK(d.tools.size() == 4 && d.tools[2].second == std::optional<std::string>("/opt/homebrew/bin/7zz"), "7z's path");
    CHECK(d.discogsToken == "ok" && d.discogsTokenFile == "/Users/x/.config/intake/discogs_token", "the token fields");

    g_context = "parse-nulls";
    Json nulls = fullData();
    nulls.set("python", json(R"({"path":"python3", "source":"path", "version":null, "error":"not_found"})"));
    nulls.set("beets", kNull);
    nulls.set("mutagen", kNull);
    nulls.set("scripts", json(R"({"shim":null, "tag_io":null})"));
    nulls.set("tools", json(R"({"flac":null, "metaflac":null, "7z":null, "unar":null})"));
    d = parsed(nulls);
    CHECK(d.python.path == "python3" && !d.python.version && d.python.error == std::optional<std::string>("not_found"),
          "a bare python name, no version, the error");
    CHECK(!d.beets && !d.mutagen && !d.shimScript && !d.tagIoScript, "nulls");
    CHECK(d.tools.size() == 4 && !d.tools[0].second && !d.tools[3].second, "null tools");

    g_context = "parse-open-sets";
    Json open = fullData();
    setIn(open, "tools", "zstd", text("/opt/homebrew/bin/zstd"));
    setIn(open, "tools", "brotli", kNull);
    Json tools = *open.find("tools");
    tools.erase("unar");
    open.set("tools", std::move(tools));
    setIn(open, "python", "error", text("sandboxed"));
    setIn(open, "python", "version", kNull);
    open.set("discogs_token", text("expired"));
    open.set("extra", json(R"({"later":1})"));
    d = parsed(open);
    CHECK(d.tools.size() == 5 && d.tools[0].first == "flac" && d.tools[2].first == "7z" &&
              d.tools[3].first == "brotli" && d.tools[4].first == "zstd",
          "known tools first, then the others sorted; a missing known tool is skipped");
    CHECK(d.python.error == std::optional<std::string>("sandboxed"), "an unknown python error kept");
    CHECK(d.discogsToken == "expired", "an unknown token value kept");

    g_context = "parse-refused";
    CHECK(whyNot(Json()) == "doctor data is not an object", "nothing");
    CHECK(whyNot(Json::array()) == "doctor data is not an object", "an array");
    CHECK(whyNot(json("[null]").asArray()->front()) == "doctor data is not an object", "null");
    Json bad = fullData();
    bad.erase("python");
    CHECK(whyNot(bad) == "doctor data: python is not an object", "no python");
    bad = fullData();
    setIn(bad, "python", "path", Json::integer(3));
    CHECK(whyNot(bad) == "doctor data: python.path is not a string", "a python path that is a number");
    bad = fullData();
    setIn(bad, "python", "version", Json::integer(3));
    CHECK(whyNot(bad) == "doctor data: python.version is not a string or null", "a version that is a number");
    bad = fullData();
    bad.set("beets", Json::boolean(true));
    CHECK(whyNot(bad) == "doctor data: beets is not a string or null", "beets a boolean");
    bad = fullData();
    bad.set("scripts", Json::array());
    CHECK(whyNot(bad) == "doctor data: scripts is not an object", "scripts an array");
    bad = fullData();
    bad.set("shim_override", Json::integer(1));
    CHECK(whyNot(bad) == "doctor data: shim_override is not a boolean", "shim_override a number");
    bad = fullData();
    setIn(bad, "tools", "flac", Json::integer(0));
    CHECK(whyNot(bad) == "doctor data: tools.flac is not a string or null", "a tool that is a number");
    bad = fullData();
    bad.erase("discogs_token_file");
    CHECK(whyNot(bad) == "doctor data: discogs_token_file is not a string", "no token file");
}

static void testFindings() {
    g_context = "findings-found";
    std::vector<DoctorFinding> f = doctorFindings(parsed(fullData()), false);
    std::vector<std::string> keys;
    for (const DoctorFinding &x : f) keys.push_back(x.key);
    CHECK(keys == std::vector<std::string>({"python", "beets", "mutagen", "tools.flac", "tools.metaflac", "tools.7z",
                                            "tools.unar", "discogs_token"}),
          "the order, no script rows when found");
    for (const DoctorFinding &x : f) CHECK(x.state == DoctorState::Found, x.key.c_str());
    CHECK(f[0].title == "Python" && f[0].detail == "Python 3.13.1: /opt/homebrew/bin/python3", "python found");
    CHECK(f[1].title == "beets" && f[1].detail == "beets 2.3.1", "beets found");
    CHECK(f[2].detail == "mutagen 1.47.0", "mutagen found");
    CHECK(f[3].detail == "flac: /opt/homebrew/bin/flac", "flac found");
    CHECK(f[4].detail == "metaflac: /opt/homebrew/bin/metaflac", "metaflac found");
    CHECK(f[5].title == "7-Zip" && f[5].detail == "7-Zip: /opt/homebrew/bin/7zz", "7-Zip found");
    CHECK(f[6].detail == "unar: /opt/homebrew/bin/unar", "unar found");
    CHECK(f[7].title == "Discogs token" && f[7].detail == "Discogs token: found.", "token found");
    CHECK(doctorSummaryLine(f) == "All found.", "all found");
    CHECK(doctorProblems(f).empty(), "no problems");

    g_context = "findings-missing";
    Json m = fullData();
    m.set("python", json(R"({"path":"python3", "source":"path", "version":null, "error":"not_found"})"));
    m.set("beets", kNull);
    m.set("mutagen", kNull);
    m.set("scripts", json(R"({"shim":null, "tag_io":null})"));
    m.set("shim_override", Json::boolean(true));
    m.set("tools", json(R"({"flac":null, "metaflac":null, "7z":null, "unar":null, "zstd":null, "lame":"/opt/homebrew/bin/lame"})"));
    m.set("discogs_token", text("missing"));
    f = doctorFindings(parsed(m), false);
    auto detail = [&](const std::string &key) {
        const DoctorFinding *x = findingFor(f, key);
        return x ? x->detail : std::string("<none>");
    };
    auto state = [&](const std::string &key) {
        const DoctorFinding *x = findingFor(f, key);
        return x ? x->state : DoctorState::Info;
    };
    CHECK(detail("python") == "Python not found. Install beets with Homebrew: brew install beets" &&
              state("python") == DoctorState::Missing,
          "python not found");
    CHECK(detail("beets") == "beets not found: Intake cannot identify albums with beets. brew install beets" &&
              state("beets") == DoctorState::Missing,
          "beets missing");
    CHECK(detail("mutagen") == "mutagen not found: tag writes fail. It comes with beets: brew install beets",
          "mutagen missing");
    CHECK(detail("scripts.shim") == "Part of the CLI is missing: beets_identify.py. Reinstall Intake." &&
              state("scripts.shim") == DoctorState::Problem,
          "the shim missing");
    CHECK(detail("scripts.tag_io") == "Part of the CLI is missing: tag_io.py. Reinstall Intake.", "tag_io missing");
    CHECK(detail("shim_override") == "INTAKE_BEETS_SHIM is set; the CLI uses that script for beets." &&
              state("shim_override") == DoctorState::Info,
          "the override is Info");
    CHECK(detail("tools.flac") == "flac not found: FLAC files without a checksum cannot be checked. brew install flac",
          "flac missing");
    CHECK(detail("tools.metaflac") == "metaflac not found: placed files get no provenance tags. brew install flac",
          "metaflac missing");
    CHECK(detail("tools.7z") ==
              "7-Zip not found: .7z archives and zips with non-ASCII names are not unpacked. brew install sevenzip",
          "7-Zip missing");
    CHECK(detail("tools.unar") == "unar not found: solid RAR archives are not unpacked. brew install unar",
          "unar missing");
    CHECK(detail("tools.zstd") == "zstd not found." && state("tools.zstd") == DoctorState::Missing,
          "another tool missing");
    CHECK(detail("tools.lame") == "lame: /opt/homebrew/bin/lame" && state("tools.lame") == DoctorState::Found,
          "another tool found");
    CHECK(detail("discogs_token") ==
              "No Discogs token: Discogs lookups are skipped. Put your token in "
              "/Users/x/.config/intake/discogs_token, readable only by you (chmod 600).",
          "token missing");
    CHECK(doctorSummaryLine(f) ==
              "11 missing: Python, beets, mutagen, beets_identify.py, tag_io.py, flac, metaflac, 7-Zip, unar, zstd, "
              "Discogs token.",
          "the summary counts Missing and Problem, not Info or Found");
    CHECK_EQ(doctorProblems(f).size(), 11, "eleven problems");

    std::vector<DoctorFinding> own = doctorFindings(parsed(m), true);
    const DoctorFinding *shim = findingFor(own, "scripts.shim");
    CHECK(shim && shim->detail == "Part of the CLI is missing: beets_identify.py. Check your CLI's checkout.",
          "with the user's own CLI");

    g_context = "findings-python";
    auto pythonDetail = [](const char *error, const char *path) {
        Json p = fullData();
        p.set("python", Json::object({{"path", text(path)}, {"source", text("beets")}, {"version", kNull},
                                      {"error", error ? text(error) : kNull}}));
        std::vector<DoctorFinding> pf = doctorFindings(parsed(p), false);
        return std::make_pair(pf[0].detail, pf[0].state);
    };
    auto r = pythonDetail("placeholder", "/usr/bin/python3");
    CHECK(r.first == "Only macOS's placeholder Python (/usr/bin/python3). Install beets: brew install beets" &&
              r.second == DoctorState::Missing,
          "the placeholder");
    r = pythonDetail("failed", "/opt/x/python3");
    CHECK(r.first == "Python at /opt/x/python3 did not run." && r.second == DoctorState::Problem, "failed");
    r = pythonDetail("timeout", "/opt/x/python3");
    CHECK(r.first == "Python at /opt/x/python3 did not answer in time." && r.second == DoctorState::Problem,
          "timeout");
    r = pythonDetail("sandboxed", "/opt/x/python3");
    CHECK(r.first == "Python: sandboxed (/opt/x/python3)" && r.second == DoctorState::Problem, "another error");
    r = pythonDetail(nullptr, "/opt/x/python3");
    CHECK(r.first == "Python: no version (/opt/x/python3)" && r.second == DoctorState::Problem,
          "no version and no error");

    g_context = "findings-token";
    Json t = fullData();
    t.set("discogs_token", text("file_mode"));
    f = doctorFindings(parsed(t), false);
    CHECK(f.back().detail ==
                  "The Discogs token file /Users/x/.config/intake/discogs_token can be read by other users, so it is "
                  "not used. Run chmod 600 on it." &&
              f.back().state == DoctorState::Problem,
          "a token file others can read");
    CHECK(doctorSummaryLine(f) == "1 missing: Discogs token.", "one problem");
    t.set("discogs_token", text("expired"));
    f = doctorFindings(parsed(t), false);
    CHECK(f.back().detail == "Discogs token: expired" && f.back().state == DoctorState::Problem, "another value");
}

static void testTexts() {
    g_context = "texts";
    CHECK(std::string(doctorStateWord(DoctorState::Found)) == "Found" &&
              std::string(doctorStateWord(DoctorState::Missing)) == "Missing" &&
              std::string(doctorStateWord(DoctorState::Problem)) == "Problem" &&
              std::string(doctorStateWord(DoctorState::Info)) == "Info",
          "the VoiceOver words");
    CHECK(doctorFailedCardText("the CLI did not answer in time") == "Could not be checked: the CLI did not answer in time.",
          "the card's failure");
    CHECK(doctorFailedSheetText("E_INTERNAL") == "The requirements could not be checked: E_INTERNAL.",
          "the sheet's failure");
    CHECK(std::string(kDoctorNotListedText) == "This CLI cannot check requirements (needs CLI 0.6.0).", "not listed");
}

int main(void) {
    @autoreleasepool {
        testParse();
        testFindings();
        testTexts();
    }
    TEST_MAIN_END();
}
