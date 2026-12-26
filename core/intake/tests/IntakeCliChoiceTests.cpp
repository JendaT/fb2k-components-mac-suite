//
//  IntakeCliChoiceTests.cpp
//  foo_jl_intake
//
//  Which CLI runs, and what a bundled one that never got going has to say.
//  The Mac's answers about the file are IntakeCliMac's.
//

#include "intake/IntakeCliChoice.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

TEST(choice) {
    int asked = 0;
    PathCheck answer = PathCheck::Ok;
    const auto check = [&](const std::string &path) {
        asked++;
        CHECK_EQ(path, "/bundle/intake", "the bundled CLI is asked about");
        return answer;
    };
    const auto choose = [&](const std::string &own, bool bundled) { return chooseCli(own, bundled, "/bundle/intake", check); };

    g_context = "own";
    CHECK(choose("/own/intake", true) == (CliChoice{"/own/intake", CliSource::Override, ""}), "the user's own wins");
    CHECK(choose("/own/intake", false) == (CliChoice{"/own/intake", CliSource::Override, ""}), "with the bundled one off");
    g_context = "none";
    CHECK(choose("", false) == (CliChoice{"", CliSource::None, kNotSetUpText}), "not set up");
    CHECK_EQ(asked, 0, "the bundled CLI's file is left alone while it isn't chosen");
    g_context = "bundled";
    CHECK(choose("", true) == (CliChoice{"/bundle/intake", CliSource::Bundled, ""}), "it can run");
    CHECK_EQ(asked, 1, "asked once");
    const std::string tail = "): reinstall Intake, or set your own CLI under \"Use another CLI (advanced)\"";
    for (const auto &[why, text] : {std::pair(PathCheck::Missing, "not found"), {PathCheck::Empty, "not found"},
                                    {PathCheck::NotExecutable, "not executable"}, {PathCheck::NotFile, "not a file"}}) {
        answer = why;
        CHECK(choose("", true) == (CliChoice{"", CliSource::None, "The bundled CLI cannot run (" + std::string(text) + tail}),
              "why it cannot");
    }
}

TEST(version) {
    g_context = "version";
    CHECK_EQ(bundledCliVersion("0.6.0\nmore"), "0.6.0", "the first line");
    CHECK_EQ(bundledCliVersion("0.6.0"), "0.6.0", "without a line break");
    CHECK_EQ(bundledCliVersion(""), "", "an empty file");
    CHECK_EQ(bundledCliVersion("\n0.6.0"), "", "an empty first line");
    const std::string longest(40, '1');
    CHECK_EQ(bundledCliVersion(longest + "\n"), longest, "40 characters");
    CHECK_EQ(bundledCliVersion(longest + "1\n"), "", "41");
    for (const std::string text : {"0.6 0\n", "0.6.0\r\n", "0.6.\xC3\xA9\n", "0.6\t\n"}) {
        CHECK_EQ(bundledCliVersion(text), "", "not one word of printable ASCII");
    }
    CHECK_EQ(bundledCliVersion(std::string("0\0", 2) + "6\n"), "", "a NUL");
}

TEST(failure) {
    g_context = "failure";
    int asked = 0;
    BundledFailure answer = BundledFailure::None;
    const auto why = [&](const ProcessResult &) {
        asked++;
        return answer;
    };
    ProcessResult result;
    CHECK_EQ(bundledFailureText(result, why), "", "nothing special");
    answer = BundledFailure::WrongProcessor;
    CHECK_EQ(bundledFailureText(result, why),
             "The bundled CLI needs an Apple silicon Mac; set your own CLI under \"Use another CLI (advanced)\"", "an Intel Mac");
    answer = BundledFailure::Quarantined;
    CHECK_EQ(bundledFailureText(result, why),
             "macOS blocked the bundled CLI (quarantine); allow it in System Settings › Privacy & Security, then "
             "click Reload now",
             "quarantined");
    CHECK_EQ(asked, 3, "asked each time");
    result.cancelled = true;
    CHECK_EQ(bundledFailureText(result, why), "", "a call that was stopped at quit");
    result.cancelled = false;
    result.killedForTimeout = true;
    CHECK_EQ(bundledFailureText(result, why), "", "a call that ran out of time");
    CHECK_EQ(asked, 3, "nobody asks about those");
}
