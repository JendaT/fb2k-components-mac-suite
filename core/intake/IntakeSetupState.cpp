//
//  IntakeSetupState.cpp
//  foo_jl_intake
//
//  See IntakeSetupState.h.
//

#include "intake/IntakeSetupState.h"

#include "intake/IntakeErrorMap.h"
#include "intake/IntakeSetupSpec.h"

#include <algorithm>

JL_COMPONENT_BEGIN(intake)

namespace {

RulesCardState card(RulesCardKind kind, std::string text, std::string hint = std::string(),
                    RulesCardButton button = RulesCardButton::None) {
    RulesCardState s;
    s.kind = kind;
    s.text = std::move(text);
    s.hint = std::move(hint);
    s.button = button;
    return s;
}

bool holds(const std::vector<std::string> &found, const char *name) {
    return std::find(found.begin(), found.end(), name) != found.end();
}

} // anonymous namespace

std::string setupRulesFolderDefault(const std::string &savedRulesDir, const std::string &noRulesPath,
                                    const std::string &home, path::Style style) {
    if (!savedRulesDir.empty()) return savedRulesDir;
    if (!noRulesPath.empty()) return noRulesPath;
    return defaultRulesDir(home, style);
}

RulesCardState rulesCardState(const RulesCardInput &in) {
    // 1. The loader has stopped (quit).
    if (in.loaderState == LoaderState::Stopped) return card(RulesCardKind::Hidden, "");

    // 2. The sheet is writing rules or building maps.
    if (in.setupBusy) return card(RulesCardKind::Busy, in.setupBusyText);

    const bool cliChosen = !in.cliPath.empty() || in.useBundledCli;
    const bool overrideCli = !in.cliPath.empty();
    if (!cliChosen) {
        // 3. Nothing to set up with.
        if (!in.bundledPresent) {
            return card(RulesCardKind::BundledMissing, "Intake is not set up.",
                        "The bundled CLI is missing from this copy of Intake: reinstall it, or set your own under "
                        "\"Use another CLI (advanced)\".");
        }
        // 4. Rules are there, only the CLI is off.
        if (!in.savedRulesDir.empty() && in.rulesFound == FileProbe::Present) {
            return card(RulesCardKind::RulesFound, "Rules found in " + in.savedRulesDir + ".",
                        "Turn on \"Use the bundled CLI\" above to use them.");
        }
        // 5. Not set up; with a rules folder only once its lstat answered.
        if (!in.savedRulesDir.empty() && in.rulesFound == FileProbe::Unknown) {
            return card(RulesCardKind::NotSetUp, "Intake is not set up.");
        }
        RulesCardState s = card(RulesCardKind::NotSetUp, "Intake is not set up.",
                                "Set Up writes new rules and turns on the bundled CLI. Already have rules? Turn on "
                                "\"Use the bundled CLI\" above and choose their folder under Rules folder.",
                                RulesCardButton::SetUp);
        s.setUpFolder = setupRulesFolderDefault(in.savedRulesDir, "", in.home, in.style);
        return s;
    }

    // 6. A CLI is chosen but cannot run.
    if (in.loaderState == LoaderState::NotConfigured && !in.noCliReason.empty()) {
        return card(RulesCardKind::CliCannotRun, "The CLI cannot run: see Command-line tool.");
    }

    if (in.rulesError && in.rulesError->code == "E_NO_RULES") {
        const CliError &e = *in.rulesError;
        // 7. A CLI that cannot set up.
        if (!e.noRules || !cliSupportsCommand(in.cliInfo, CliCommand::Init)) {
            std::string hint = "Set Up needs CLI 0.6.0 or later.";
            if (overrideCli) hint += " With your own CLI: clear \"CLI path\" to use the bundled one.";
            return card(RulesCardKind::OldCli, renderError(e), hint);
        }
        const NoRulesMembers &m = *e.noRules;
        RulesCardState s;
        // 8. No rules folder configured anywhere.
        if (!e.hasPath) {
            s = card(RulesCardKind::NoRulesYet, "Intake has no rules yet.",
                     "Set Up writes new rules to a folder you choose. Already have rules? Choose their folder under "
                     "Rules folder.",
                     RulesCardButton::SetUp);
            s.setUpFolder = setupRulesFolderDefault(in.savedRulesDir, "", in.home, in.style);
            return s;
        }
        // 9. The folder is not there.
        if (!m.pathExists) {
            s = card(RulesCardKind::FolderNotFound, "Rules folder not found: " + e.path,
                     "On a share? Mount it, then click Reload now. Set Up can also write new rules there.",
                     RulesCardButton::SetUp);
            s.setUpFolder = setupRulesFolderDefault(in.savedRulesDir, e.path, in.home, in.style);
            return s;
        }
        // 10. Empty.
        if (m.found.empty()) {
            s = card(RulesCardKind::FolderEmpty, "Rules folder " + e.path + " is empty.", "Set Up writes new rules there.",
                     RulesCardButton::SetUp);
            s.setUpFolder = setupRulesFolderDefault(in.savedRulesDir, e.path, in.home, in.style);
            return s;
        }
        // 11. income.yaml is there but names no income folder.
        if (holds(m.found, "income.yaml")) {
            // The Mac shows the CLI's spelling of the folder as it is.
            const std::string file = in.style == path::Style::Windows ? path::join(e.path, "income.yaml", in.style)
                                                                      : e.path + "/income.yaml";
            s = card(RulesCardKind::NoIncome, "No income folders in " + file + ".",
                     "Add an income folder to it, then click Reload now.", RulesCardButton::ShowInFinder);
            s.revealPath = file;
            return s;
        }
        // 12. Some rules, but no income.yaml.
        if (holds(m.found, "structure.yaml") || holds(m.found, "styles.yaml")) {
            s = card(RulesCardKind::Incomplete, "Rules folder " + e.path + " is incomplete: income.yaml is missing.",
                     "Set Up never overwrites rules. Add income.yaml by hand, or choose another folder under Rules "
                     "folder.",
                     RulesCardButton::ShowInFinder);
            s.revealPath = e.path;
            return s;
        }
        // 13. Only collection maps.
        s = card(RulesCardKind::MapsWithoutRules, "Rules folder " + e.path + " has collection maps but no rules.",
                 "Set Up writes the rules there and keeps the maps.", RulesCardButton::SetUp);
        s.setUpFolder = setupRulesFolderDefault(in.savedRulesDir, e.path, in.home, in.style);
        return s;
    }

    // 14. Set up, but no collection maps yet.
    if ((in.loaderState == LoaderState::Ready || in.loaderState == LoaderState::Stale) && !in.savedRulesDir.empty() &&
        in.maps.known && !in.maps.genre && !in.maps.label && cliSupportsCommand(in.cliInfo, CliCommand::Bootstrap)) {
        return card(RulesCardKind::NoMaps, "No collection maps yet.",
                    "Build them before you assign or place releases. After the first assignment or placement Intake "
                    "keeps its own genre map, and Build Maps is no longer offered.",
                    RulesCardButton::BuildMaps);
    }

    // 15. The first load is running.
    if (in.loaderState == LoaderState::Loading && !in.rulesError) {
        return card(RulesCardKind::Checking, "Checking the rules…");
    }

    // 16. Anything else: the Status card explains failures.
    return card(RulesCardKind::Hidden, "");
}

const char *rulesButtonTitle(RulesCardButton button, path::Style style) {
    switch (button) {
        case RulesCardButton::None: return "";
        case RulesCardButton::SetUp: return "Set Up…";
        case RulesCardButton::BuildMaps: return "Build Maps…";
        case RulesCardButton::ShowInFinder:
            return style == path::Style::Windows ? "Show in Explorer" : "Show in Finder";
    }
    return "";
}

const char *rulesButtonLabel(RulesCardButton button, path::Style style) {
    switch (button) {
        case RulesCardButton::None: return "";
        case RulesCardButton::SetUp: return "Intake Set Up";
        case RulesCardButton::BuildMaps: return "Intake Build Maps";
        case RulesCardButton::ShowInFinder:
            return style == path::Style::Windows ? "Intake Show rules in Explorer" : "Intake Show rules in Finder";
    }
    return "";
}

JL_COMPONENT_END
