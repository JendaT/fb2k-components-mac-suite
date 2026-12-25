//
//  IntakeCliChoice.h
//  foo_jl_intake
//
//  Which intake CLI runs: the one named by the cli_path preference, the one
//  the component ships (docs/intake-bundled-cli.md), or none.
//
//   - cli_path set: that CLI, whatever use_bundled_cli says (Override).
//   - cli_path empty and use_bundled_cli on: the component's own CLI
//     (Bundled), when it can run.
//   - otherwise none: nothing is spawned and nothing is decorated.
//
//  Integration finds the component's folder and passes the CLI's path in. The
//  service resolves this once per settings change and puts the result into
//  CliConfig; everything else asks that configuration, never the preference.
//  Where the CLI lies in the component, and what its file and the system say
//  of it, is IntakeCliMac's.
//
//  No SDK. Thread-safety: reentrant.
//

#pragma once

#include <functional>
#include <string>
#include <string_view>

#include "common/Base.h"
#include "intake/IntakeCliSource.h"
#include "intake/IntakeProcessTypes.h"
#include "intake/IntakeSettingsParse.h"  // PathCheck

JL_COMPONENT_BEGIN(intake)

// The CLI that the component ships. Both are empty when the component's folder
// was not found.
struct BundledCli {
    std::string path;    // whether or not it is there
    std::string version; // bundledCliVersion() of the cli-version file beside it
};

// What the start of a cli-version file says: its first line, when that is one
// word of at most 40 printable ASCII characters, else "". `text` needs no more
// than kBundledVersionBytes of the file.
std::string bundledCliVersion(std::string_view text);
inline constexpr size_t kBundledVersionBytes = 41;

struct CliChoice {
    std::string path;                  // what runs; empty: no CLI runs
    CliSource source = CliSource::None;
    std::string reason;                // None: why
    bool operator==(const CliChoice &o) const {
        return path == o.path && source == o.source && reason == o.reason;
    }
};

// `cliPath` and `useBundled`: the preferences. `checkBundled` is asked only
// when the bundled CLI is what they name, and may repair its file before it
// answers.
CliChoice chooseCli(const std::string &cliPath, bool useBundled, const std::string &bundledPath,
                    const std::function<PathCheck(const std::string &path)> &checkBundled);

// Why the system did not let the bundled CLI get going.
enum class BundledFailure {
    None,            // nothing special
    WrongProcessor,  // an Intel Mac: it is built for Apple silicon only
    Quarantined,     // stopped by macOS
};

// What a call of the bundled CLI that never got going has to say. `why` is
// asked only about a call that nobody stopped. Empty: nothing special
// (interpretProcessResult's text stands).
std::string bundledFailureText(const ProcessResult &result,
                               const std::function<BundledFailure(const ProcessResult &result)> &why);

JL_COMPONENT_END
