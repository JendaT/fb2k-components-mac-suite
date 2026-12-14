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

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeDoctor.h"
#include "TestHarness.h"

using namespace intake;

namespace {

NSMutableDictionary *fullData() {
    return [@{
        @"python" : [@{@"path" : @"/opt/homebrew/bin/python3", @"source" : @"beets", @"version" : @"3.13.1",
                       @"error" : [NSNull null]} mutableCopy],
        @"beets" : @"2.3.1",
        @"mutagen" : @"1.47.0",
        @"scripts" : [@{@"shim" : @"/x/scripts/beets_identify.py", @"tag_io" : @"/x/scripts/tag_io.py"} mutableCopy],
        @"shim_override" : @NO,
        @"tools" : [@{@"unar" : @"/opt/homebrew/bin/unar", @"flac" : @"/opt/homebrew/bin/flac",
                      @"7z" : @"/opt/homebrew/bin/7zz", @"metaflac" : @"/opt/homebrew/bin/metaflac"} mutableCopy],
        @"discogs_token" : @"ok",
        @"discogs_token_file" : @"/Users/x/.config/intake/discogs_token",
    } mutableCopy];
}

DoctorData parsed(NSDictionary *data) {
    DoctorData d;
    std::string why;
    CHECK(parseDoctorData(data, d, why), "parses");
    CHECK(why.empty(), "no reason");
    return d;
}

std::string whyNot(id data) {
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
    NSMutableDictionary *nulls = fullData();
    nulls[@"python"] = @{@"path" : @"python3", @"source" : @"path", @"version" : [NSNull null], @"error" : @"not_found"};
    nulls[@"beets"] = [NSNull null];
    nulls[@"mutagen"] = [NSNull null];
    nulls[@"scripts"] = @{@"shim" : [NSNull null], @"tag_io" : [NSNull null]};
    nulls[@"tools"] = @{@"flac" : [NSNull null], @"metaflac" : [NSNull null], @"7z" : [NSNull null], @"unar" : [NSNull null]};
    d = parsed(nulls);
    CHECK(d.python.path == "python3" && !d.python.version && d.python.error == std::optional<std::string>("not_found"),
          "a bare python name, no version, the error");
    CHECK(!d.beets && !d.mutagen && !d.shimScript && !d.tagIoScript, "nulls");
    CHECK(d.tools.size() == 4 && !d.tools[0].second && !d.tools[3].second, "null tools");

    g_context = "parse-open-sets";
    NSMutableDictionary *open = fullData();
    open[@"tools"][@"zstd"] = @"/opt/homebrew/bin/zstd";
    open[@"tools"][@"brotli"] = [NSNull null];
    [open[@"tools"] removeObjectForKey:@"unar"];
    open[@"python"][@"error"] = @"sandboxed";
    open[@"python"][@"version"] = [NSNull null];
    open[@"discogs_token"] = @"expired";
    open[@"extra"] = @{@"later" : @1};
    d = parsed(open);
    CHECK(d.tools.size() == 5 && d.tools[0].first == "flac" && d.tools[2].first == "7z" &&
              d.tools[3].first == "brotli" && d.tools[4].first == "zstd",
          "known tools first, then the others sorted; a missing known tool is skipped");
    CHECK(d.python.error == std::optional<std::string>("sandboxed"), "an unknown python error kept");
    CHECK(d.discogsToken == "expired", "an unknown token value kept");

    g_context = "parse-refused";
    CHECK(whyNot(nil) == "doctor data is not an object", "nil");
    CHECK(whyNot(@[]) == "doctor data is not an object", "an array");
    CHECK(whyNot([NSNull null]) == "doctor data is not an object", "null");
    NSMutableDictionary *bad = fullData();
    [bad removeObjectForKey:@"python"];
    CHECK(whyNot(bad) == "doctor data: python is not an object", "no python");
    bad = fullData();
    bad[@"python"][@"path"] = @3;
    CHECK(whyNot(bad) == "doctor data: python.path is not a string", "a python path that is a number");
    bad = fullData();
    bad[@"python"][@"version"] = @3;
    CHECK(whyNot(bad) == "doctor data: python.version is not a string or null", "a version that is a number");
    bad = fullData();
    bad[@"beets"] = @YES;
    CHECK(whyNot(bad) == "doctor data: beets is not a string or null", "beets a boolean");
    bad = fullData();
    bad[@"scripts"] = @[];
    CHECK(whyNot(bad) == "doctor data: scripts is not an object", "scripts an array");
    bad = fullData();
    bad[@"shim_override"] = @1;
    CHECK(whyNot(bad) == "doctor data: shim_override is not a boolean", "shim_override a number");
    bad = fullData();
    bad[@"tools"][@"flac"] = @0;
    CHECK(whyNot(bad) == "doctor data: tools.flac is not a string or null", "a tool that is a number");
    bad = fullData();
    [bad removeObjectForKey:@"discogs_token_file"];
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
    NSMutableDictionary *m = fullData();
    m[@"python"] = @{@"path" : @"python3", @"source" : @"path", @"version" : [NSNull null], @"error" : @"not_found"};
    m[@"beets"] = [NSNull null];
    m[@"mutagen"] = [NSNull null];
    m[@"scripts"] = @{@"shim" : [NSNull null], @"tag_io" : [NSNull null]};
    m[@"shim_override"] = @YES;
    m[@"tools"] = @{@"flac" : [NSNull null], @"metaflac" : [NSNull null], @"7z" : [NSNull null], @"unar" : [NSNull null],
                    @"zstd" : [NSNull null], @"lame" : @"/opt/homebrew/bin/lame"};
    m[@"discogs_token"] = @"missing";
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
    auto pythonDetail = [](NSString *error, NSString *path) {
        NSMutableDictionary *p = fullData();
        p[@"python"] = @{@"path" : path, @"source" : @"beets", @"version" : [NSNull null],
                         @"error" : error ? (id)error : (id)[NSNull null]};
        std::vector<DoctorFinding> pf = doctorFindings(parsed(p), false);
        return std::make_pair(pf[0].detail, pf[0].state);
    };
    auto r = pythonDetail(@"placeholder", @"/usr/bin/python3");
    CHECK(r.first == "Only macOS's placeholder Python (/usr/bin/python3). Install beets: brew install beets" &&
              r.second == DoctorState::Missing,
          "the placeholder");
    r = pythonDetail(@"failed", @"/opt/x/python3");
    CHECK(r.first == "Python at /opt/x/python3 did not run." && r.second == DoctorState::Problem, "failed");
    r = pythonDetail(@"timeout", @"/opt/x/python3");
    CHECK(r.first == "Python at /opt/x/python3 did not answer in time." && r.second == DoctorState::Problem,
          "timeout");
    r = pythonDetail(@"sandboxed", @"/opt/x/python3");
    CHECK(r.first == "Python: sandboxed (/opt/x/python3)" && r.second == DoctorState::Problem, "another error");
    r = pythonDetail(nil, @"/opt/x/python3");
    CHECK(r.first == "Python: no version (/opt/x/python3)" && r.second == DoctorState::Problem,
          "no version and no error");

    g_context = "findings-token";
    NSMutableDictionary *t = fullData();
    t[@"discogs_token"] = @"file_mode";
    f = doctorFindings(parsed(t), false);
    CHECK(f.back().detail ==
                  "The Discogs token file /Users/x/.config/intake/discogs_token can be read by other users, so it is "
                  "not used. Run chmod 600 on it." &&
              f.back().state == DoctorState::Problem,
          "a token file others can read");
    CHECK(doctorSummaryLine(f) == "1 missing: Discogs token.", "one problem");
    t[@"discogs_token"] = @"expired";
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
