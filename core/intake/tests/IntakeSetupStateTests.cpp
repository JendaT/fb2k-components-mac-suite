//
//  IntakeSetupStateTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakeSetupState (doc 04 "Card 2 states"): every row of
//  rulesCardState with its text, hint, button and folder, the precedence
//  between rows, and setupRulesFolderDefault.
//

#include "intake/IntakeSetupState.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

namespace {

const std::string kHome = "/Users/x";
const std::string kDefault = "/Users/x/.config/intake/rules";
const std::string kRules = "/Volumes/music/fixture-library/rules";

CliVersionInfo setupCli() {
    CliVersionInfo info;
    info.cli = "0.6.0";
    info.hasCommands = true;
    info.commands = {"scan", "status", "income", "version", "init", "bootstrap", "doctor"};
    info.hasFeatures = true;
    info.features = {"bootstrap-safe"};
    return info;
}

CliVersionInfo oldCli() {
    CliVersionInfo info;
    info.cli = "0.5.0";
    info.hasCommands = true;
    info.commands = {"scan", "status", "income", "version", "bootstrap"};
    return info;
}

// A bundled CLI in use, loaded.
RulesCardInput base() {
    RulesCardInput in;
    in.loaderState = LoaderState::Ready;
    in.cliInfo = setupCli();
    in.useBundledCli = true;
    in.savedRulesDir = kRules;
    in.maps = {true, true, true};
    in.home = kHome;
    in.style = kPosix;
    return in;
}

CliError noRules(bool hasPath, const std::string &path, bool exists, std::vector<std::string> found) {
    CliError e;
    e.code = "E_NO_RULES";
    e.msg = "no income folders configured";
    e.hasPath = hasPath;
    e.path = path;
    e.noRules = NoRulesMembers{exists, std::move(found)};
    return e;
}

RulesCardInput failedWith(const CliError &e) {
    RulesCardInput in = base();
    in.loaderState = LoaderState::Inert;
    in.rulesError = e;
    return in;
}

} // anonymous namespace

static void testNoCliRows() {
    g_context = "row-1";
    RulesCardInput in = base();
    in.loaderState = LoaderState::Stopped;
    in.setupBusy = true;
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden && rulesCardState(in).text.empty(), "stopped: hidden");

    g_context = "row-2";
    in = base();
    in.setupBusy = true;
    in.setupBusyText = "Writing the rules to " + kRules + "…";
    RulesCardState s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::Busy && s.text == in.setupBusyText && s.hint.empty() &&
              s.button == RulesCardButton::None,
          "busy: the flow's text, no button");
    in.useBundledCli = false;
    in.rulesError = noRules(false, "", false, {});
    CHECK(rulesCardState(in).kind == RulesCardKind::Busy, "busy wins over every later row");

    g_context = "row-3";
    in = base();
    in.useBundledCli = false;
    in.bundledPresent = false;
    in.rulesFound = FileProbe::Present;
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::BundledMissing && s.text == "Intake is not set up." &&
              s.hint ==
                  "The bundled CLI is missing from this copy of Intake: reinstall it, or set your own under \"Use "
                  "another CLI (advanced)\"." &&
              s.button == RulesCardButton::None,
          "no CLI chosen, bundled CLI missing");
    in.useBundledCli = true;
    CHECK(rulesCardState(in).kind != RulesCardKind::BundledMissing, "only while no CLI is chosen");

    g_context = "row-4";
    in = base();
    in.useBundledCli = false;
    in.rulesFound = FileProbe::Present;
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::RulesFound && s.text == "Rules found in " + kRules + "." &&
              s.hint == "Turn on \"Use the bundled CLI\" above to use them." && s.button == RulesCardButton::None,
          "rules found while no CLI is chosen");

    g_context = "row-5";
    in.rulesFound = FileProbe::Unknown;
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::NotSetUp && s.text == "Intake is not set up." && s.hint.empty() &&
              s.button == RulesCardButton::None,
          "until the lstat answers: the text only");
    in.rulesFound = FileProbe::Missing;
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::NotSetUp && s.button == RulesCardButton::SetUp && s.setUpFolder == kRules &&
              s.hint ==
                  "Set Up writes new rules and turns on the bundled CLI. Already have rules? Turn on \"Use the "
                  "bundled CLI\" above and choose their folder under Rules folder.",
          "no income.yaml there: Set Up into the saved folder");
    in.savedRulesDir.clear();
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::NotSetUp && s.button == RulesCardButton::SetUp && s.setUpFolder == kDefault,
          "no rules folder saved: Set Up, the default folder, no lstat needed");
}

static void testCliRows() {
    g_context = "row-6";
    RulesCardInput in = base();
    in.cliPath = "/Users/x/bin/intake";
    in.useBundledCli = false;
    in.loaderState = LoaderState::NotConfigured;
    in.noCliReason = "CLI not found: /Users/x/bin/intake";
    RulesCardState s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::CliCannotRun && s.text == "The CLI cannot run: see Command-line tool." &&
              s.button == RulesCardButton::None,
          "a chosen CLI that cannot run");
    in.rulesError = noRules(false, "", false, {});
    CHECK(rulesCardState(in).kind == RulesCardKind::CliCannotRun, "before the rules rows");

    g_context = "row-7";
    in = failedWith(noRules(false, "", false, {}));
    in.rulesError->noRules.reset();
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::OldCli &&
              s.text == "Intake rules not configured: no income folders configured" &&
              s.hint == "Set Up needs CLI 0.6.0 or later." && s.button == RulesCardButton::None,
          "E_NO_RULES without members: renderError, no Set Up");
    in.cliPath = "/Users/x/bin/intake";
    s = rulesCardState(in);
    CHECK(s.hint == "Set Up needs CLI 0.6.0 or later. With your own CLI: clear \"CLI path\" to use the bundled one.",
          "the second sentence with an override");
    in = failedWith(noRules(true, kRules, true, {}));
    in.cliInfo = oldCli();
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::OldCli &&
              s.text == "Intake rules not configured: no income folders configured (" + kRules + ")",
          "members but init not listed: renderError with the path");
}

static void testNoRulesRows() {
    g_context = "row-8";
    RulesCardState s = rulesCardState(failedWith(noRules(false, "", false, {})));
    CHECK(s.kind == RulesCardKind::NoRulesYet && s.text == "Intake has no rules yet." &&
              s.hint ==
                  "Set Up writes new rules to a folder you choose. Already have rules? Choose their folder under "
                  "Rules folder." &&
              s.button == RulesCardButton::SetUp && s.setUpFolder == kRules,
          "path null: Set Up into the saved folder");
    RulesCardInput in = failedWith(noRules(false, "", false, {}));
    in.savedRulesDir.clear();
    CHECK(rulesCardState(in).setUpFolder == kDefault, "path null, nothing saved: the default");

    g_context = "row-9";
    const std::string cliPath = "/Volumes/music/rules-from-config";
    in = failedWith(noRules(true, cliPath, false, {}));
    in.savedRulesDir.clear();
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::FolderNotFound && s.text == "Rules folder not found: " + cliPath &&
              s.hint == "On a share? Mount it, then click Reload now. Set Up can also write new rules there." &&
              s.button == RulesCardButton::SetUp && s.setUpFolder == cliPath,
          "not found: Set Up into the CLI's folder when none is saved");
    in.savedRulesDir = kRules;
    CHECK(rulesCardState(in).setUpFolder == kRules, "a saved folder comes first");

    g_context = "row-10";
    in = failedWith(noRules(true, cliPath, true, {}));
    in.savedRulesDir.clear();
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::FolderEmpty && s.text == "Rules folder " + cliPath + " is empty." &&
              s.hint == "Set Up writes new rules there." && s.button == RulesCardButton::SetUp &&
              s.setUpFolder == cliPath,
          "empty");

    g_context = "row-11";
    in = failedWith(noRules(true, kRules, true, {"income.yaml", "structure.yaml", "styles.yaml"}));
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::NoIncome && s.text == "No income folders in " + kRules + "/income.yaml." &&
              s.hint == "Add an income folder to it, then click Reload now." &&
              s.button == RulesCardButton::ShowInFinder && s.revealPath == kRules + "/income.yaml" &&
              s.setUpFolder.empty(),
          "income.yaml without folders: Show in Finder on the file");
    in = failedWith(noRules(true, kRules, true, {"income.yaml"}));
    CHECK(rulesCardState(in).kind == RulesCardKind::NoIncome, "income.yaml alone");
    in = failedWith(noRules(true, "/m//rules/", true, {"income.yaml"}));
    CHECK_EQ(rulesCardState(in).revealPath, "/m//rules//income.yaml", "the CLI's spelling of the folder stays");
    for (const std::string folder : {"D:\\Music\\rules", "\\\\nas\\music\\rules"}) {
        in = failedWith(noRules(true, folder, true, {"income.yaml"}));
        in.style = kWindows;
        s = rulesCardState(in);
        CHECK_EQ(s.revealPath, folder + "\\income.yaml", "the file in Windows' spelling");
        CHECK_EQ(s.text, "No income folders in " + folder + "\\income.yaml.", "in the text too");
    }

    g_context = "row-12";
    in = failedWith(noRules(true, kRules, true, {"structure.yaml", "genre-map.yaml"}));
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::Incomplete &&
              s.text == "Rules folder " + kRules + " is incomplete: income.yaml is missing." &&
              s.hint ==
                  "Set Up never overwrites rules. Add income.yaml by hand, or choose another folder under Rules "
                  "folder." &&
              s.button == RulesCardButton::ShowInFinder && s.revealPath == kRules,
          "structure.yaml without income.yaml: Show in Finder on the folder");
    in = failedWith(noRules(true, kRules, true, {"styles.yaml"}));
    CHECK(rulesCardState(in).kind == RulesCardKind::Incomplete, "styles.yaml alone");

    g_context = "row-13";
    in = failedWith(noRules(true, cliPath, true, {"genre-map.yaml", "label-map.yaml"}));
    in.savedRulesDir.clear();
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::MapsWithoutRules &&
              s.text == "Rules folder " + cliPath + " has collection maps but no rules." &&
              s.hint == "Set Up writes the rules there and keeps the maps." && s.button == RulesCardButton::SetUp &&
              s.setUpFolder == cliPath,
          "only maps");
    in = failedWith(noRules(true, kRules, true, {"label-map.yaml"}));
    CHECK(rulesCardState(in).kind == RulesCardKind::MapsWithoutRules, "one map");

    g_context = "rules-error-states";
    in = failedWith(noRules(false, "", false, {}));
    in.loaderState = LoaderState::Loading;
    CHECK(rulesCardState(in).kind == RulesCardKind::NoRulesYet, "a retry in progress keeps the rules row");
    in.loaderState = LoaderState::Stale;
    CHECK(rulesCardState(in).kind == RulesCardKind::NoRulesYet, "stale with the error too");
    CliError bad;
    bad.code = "E_BAD_RULES";
    bad.msg = "income.yaml: bad";
    in = failedWith(bad);
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "E_BAD_RULES: hidden, the Status card explains it");
}

static void testLoadedRows() {
    g_context = "row-14";
    RulesCardInput in = base();
    in.maps = {true, false, false};
    RulesCardState s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::NoMaps && s.text == "No collection maps yet." &&
              s.hint ==
                  "Build them before you assign or place releases. After the first assignment or placement Intake "
                  "keeps its own genre map, and Build Maps is no longer offered." &&
              s.button == RulesCardButton::BuildMaps,
          "both maps missing: Build Maps");
    in.loaderState = LoaderState::Stale;
    CHECK(rulesCardState(in).kind == RulesCardKind::NoMaps, "stale too");
    in.loaderState = LoaderState::Inert;
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "not when inert");
    in = base();
    in.maps = {true, true, false};
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "one map is enough");
    in.maps = {true, false, true};
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "the other map too");
    in.maps = {false, false, false};
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "until the lstats answer");
    in = base();
    in.maps = {true, false, false};
    in.savedRulesDir.clear();
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "no saved rules folder");
    in = base();
    in.maps = {true, false, false};
    in.cliInfo.features.clear();
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "bootstrap without bootstrap-safe");
    in.cliInfo = oldCli();
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "an old CLI");

    g_context = "row-15";
    in = base();
    in.loaderState = LoaderState::Loading;
    s = rulesCardState(in);
    CHECK(s.kind == RulesCardKind::Checking && s.text == "Checking the rules…" && s.button == RulesCardButton::None,
          "loading");

    g_context = "row-16";
    CHECK(rulesCardState(base()).kind == RulesCardKind::Hidden, "ready with maps: hidden");
    in = base();
    in.loaderState = LoaderState::Failed;
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "another failure: hidden");
    in.loaderState = LoaderState::NotConfigured;
    CHECK(rulesCardState(in).kind == RulesCardKind::Hidden, "not configured without a reason");
}

static void testDefaultFolder() {
    g_context = "default-folder";
    CHECK(setupRulesFolderDefault(kRules, "/a", kHome, kPosix) == kRules, "the saved folder first");
    CHECK(setupRulesFolderDefault("", "/a", kHome, kPosix) == "/a", "then the CLI's");
    CHECK(setupRulesFolderDefault("", "", kHome, kPosix) == kDefault, "then ~/.config/intake/rules");
    CHECK(setupRulesFolderDefault("", "", "", kPosix).empty(), "no home: nothing");
    CHECK(setupRulesFolderDefault("", "", "C:\\Users\\x", kWindows) == "C:\\Users\\x\\.config\\intake\\rules",
          "in Windows' spelling");
}

static void testButtons() {
    g_context = "buttons";
    const auto is = [](RulesCardButton b, jl::path::Style style, const char *title, const char *label) {
        CHECK_EQ(std::string(rulesButtonTitle(b, style)), std::string(title), "the title");
        CHECK_EQ(std::string(rulesButtonLabel(b, style)), std::string(label), "the accessibility label");
    };
    for (const auto style : {kPosix, kWindows}) {
        is(RulesCardButton::None, style, "", "");
        is(RulesCardButton::SetUp, style, "Set Up…", "Intake Set Up");
        is(RulesCardButton::BuildMaps, style, "Build Maps…", "Intake Build Maps");
    }
    is(RulesCardButton::ShowInFinder, kPosix, "Show in Finder", "Intake Show rules in Finder");
    is(RulesCardButton::ShowInFinder, kWindows, "Show in Explorer", "Intake Show rules in Explorer");
}

TEST(suite) {
    testNoCliRows();
    testCliRows();
    testNoRulesRows();
    testLoadedRows();
    testDefaultFolder();
    testButtons();
}
