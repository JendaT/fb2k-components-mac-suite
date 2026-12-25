//
//  IntakeCliChoice.h
//  foo_jl_intake
//
//  Which intake CLI runs: the one named by the cli_path preference, the one
//  the component ships (docs/intake-bundled-cli.md), or none.
//
//   - cli_path set: that CLI, whatever use_bundled_cli says (Override).
//   - cli_path empty and use_bundled_cli on: the CLI in the component's own
//     bundle, Contents/Helpers/intake (Bundled), when it can run.
//   - otherwise none: nothing is spawned and nothing is decorated.
//
//  Integration finds the bundle and passes its folder in, so the tests use a
//  temp dir. The service resolves this once per settings change and puts the
//  result into CliConfig; everything else asks that configuration, never the
//  preference.
//
//  No SDK. Thread-safety: reentrant; chooseCli and bundledFailureText read
//  the filesystem (a local path: the component's own bundle).
//

#pragma once

#include <string>

#include "IntakeNames.h"
#include "intake/IntakeCliSource.h"
#include "intake/IntakeProcessTypes.h"

namespace intake JL_HIDDEN {

// The CLI inside the component bundle at `bundleDir` (empty: no bundle was
// found, and both are empty).
struct BundledCli {
    std::string path;    // <bundle>/Contents/Helpers/intake, whether or not it is there
    std::string version; // from Contents/Resources/intake/cli-version; empty when that says nothing usable
};
BundledCli bundledCliIn(const std::string &bundleDir);

struct CliChoice {
    std::string path;                  // what runs; empty: no CLI runs
    CliSource source = CliSource::None;
    std::string reason;                // None: why
    bool operator==(const CliChoice &o) const {
        return path == o.path && source == o.source && reason == o.reason;
    }
};

// `cliPath` and `useBundled`: the preferences. Choosing the bundled CLI also
// gives it back the owner's execute bit when an installer dropped it, with
// one console line; no other file is ever touched.
CliChoice chooseCli(const std::string &cliPath, bool useBundled, const std::string &bundledPath);

// What a call of the bundled CLI at `path` that never got going has to say:
// on an Intel Mac (it is built for Apple silicon only), or quarantined and
// stopped by macOS. Empty: nothing special (interpretProcessResult's text
// stands).
std::string bundledFailureText(const ProcessResult &result, const std::string &path);

} // namespace intake
