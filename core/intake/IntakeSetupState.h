//
//  IntakeSetupState.h
//  foo_jl_intake
//
//  The first-run state of the preferences page's Rules card (doc 04
//  "Setup", "Card 2 states"): which text, hint and button the section under
//  the Rules folder field shows. rulesCardState takes the first of 16 rows
//  that matches, top to bottom; the page only renders the result.
//
//  The page fills RulesCardInput from serviceStatus() (loader state,
//  noCliReason, cliInfo, rulesError), the saved settings, setupFlowBusy()
//  and the two lstats of refreshPathHints on the saved rules_dir (rules
//  found, maps), and calls rulesCardState again on every status change and
//  every settings change.
//
//  No SDK, no Foundation, no I/O. Thread-safety: pure.
//

#pragma once

#include "common/Base.h"
#include "common/Path.h"

#include <optional>
#include <string>

#include "intake/IntakeCapabilities.h"
#include "intake/IntakeEnvelope.h"
#include "intake/IntakeLoadPolicy.h"

JL_COMPONENT_BEGIN(intake)

// An lstat that may not have answered yet.
enum class FileProbe {
    Unknown,  // not run yet (or no rules_dir)
    Missing,
    Present,
};

// <rules_dir>/genre-map.yaml and label-map.yaml (any entry counts, a
// symlink too). `known` false until both lstats have answered.
struct MapsPresence {
    bool known = false;
    bool genre = false;
    bool label = false;
};

struct RulesCardInput {
    LoaderState loaderState = LoaderState::Loading;
    std::string noCliReason;              // LoaderStatus::noCliReason
    CliVersionInfo cliInfo;               // LoaderStatus::cliInfo
    std::optional<CliError> rulesError;   // LoaderStatus::rulesError

    bool setupBusy = false;               // setupFlowBusy()
    std::string setupBusyText;            // setupFlowBusyText()

    // The saved settings (not the fields' text).
    std::string cliPath;                  // cli_path
    bool useBundledCli = false;           // use_bundled_cli
    bool bundledPresent = true;           // the bundled CLI is in this copy
    std::string savedRulesDir;            // rules_dir

    FileProbe rulesFound = FileProbe::Unknown;  // <rules_dir>/income.yaml, while no CLI is chosen
    MapsPresence maps;
    std::string home;                     // for the default rules folder
    path::Style style = path::kNative;    // how `home` is written
};

enum class RulesCardKind {
    Hidden,          // rows 1 and 16
    Busy,            // 2
    BundledMissing,  // 3
    RulesFound,      // 4
    NotSetUp,        // 5
    CliCannotRun,    // 6
    OldCli,          // 7
    NoRulesYet,      // 8
    FolderNotFound,  // 9
    FolderEmpty,     // 10
    NoIncome,        // 11
    Incomplete,      // 12
    MapsWithoutRules,// 13
    NoMaps,          // 14
    Checking,        // 15
};

enum class RulesCardButton {
    None,
    SetUp,         // "Set Up…": setupFlowOpen(window, Full, {setUpFolder})
    BuildMaps,     // "Build Maps…": setupFlowOpen(window, MapsOnly, ...)
    ShowInFinder,  // "Show in Finder": reveal revealPath
};

struct RulesCardState {
    RulesCardKind kind = RulesCardKind::Hidden;
    std::string text;
    std::string hint;
    RulesCardButton button = RulesCardButton::None;
    std::string revealPath;   // ShowInFinder
    std::string setUpFolder;  // SetUp: the sheet's default rules folder
};

RulesCardState rulesCardState(const RulesCardInput &input);

// The sheet's default rules folder: `savedRulesDir` when set, else
// `noRulesPath` (the E_NO_RULES path of rows 9, 10 and 13, from the CLI's
// own config; pass "" otherwise), else <home>/.config/intake/rules.
std::string setupRulesFolderDefault(const std::string &savedRulesDir, const std::string &noRulesPath,
                                    const std::string &home, path::Style style = path::kNative);

// Accessibility labels of the card's buttons.
inline constexpr const char *kSetUpButtonLabel = "Intake Set Up";
inline constexpr const char *kBuildMapsButtonLabel = "Intake Build Maps";
inline constexpr const char *kShowRulesButtonLabel = "Intake Show rules in Finder";
inline constexpr const char *kCheckRequirementsButtonLabel = "Intake Check requirements";

JL_COMPONENT_END
