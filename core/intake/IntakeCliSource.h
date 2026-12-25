//
//  IntakeCliSource.h
//  foo_jl_intake
//
//  Where the CLI that runs comes from, and the text shown while there is
//  none.
//

#pragma once

#include <string>

#include "common/Base.h"

JL_COMPONENT_BEGIN(intake)

// The labels of the preferences page's Command-line tool card, which the
// texts below name.
inline constexpr const char *kUseBundledCliTitle = "Use the bundled CLI";
inline constexpr const char *kOwnCliTitle = "Use another CLI (advanced)";

// Why no CLI runs while none is chosen: the Status card, the status line,
// the console and E_NO_CLI all show this one text.
inline constexpr const char *kNotSetUpText = "Not set up: Preferences › Tools › Intake › Set Up…";

// CliChoice::reason as carried by CliConfig and LoaderStatus, where an empty
// one means kNotSetUpText.
inline std::string noCliText(const std::string &reason) {
    return reason.empty() ? std::string(kNotSetUpText) : reason;
}

enum class CliSource {
    None,
    Override, // the cli_path preference
    Bundled,  // the component's own
};

// What follows the CLI version on the Status card.
inline const char *cliSourceSuffix(CliSource source) {
    switch (source) {
        case CliSource::None: break;
        case CliSource::Override: return " (your CLI)";
        case CliSource::Bundled: return " (bundled)";
    }
    return "";
}

JL_COMPONENT_END
