//
//  IntakeCliMac.h
//  foo_jl_intake
//
//  What the intake CLI needs of the Mac: where the bundled one lies and
//  whether it can run (IntakeCliChoice), where output files go, and
//  startCliCommand (IntakeCliRunner) with a dispatch queue.
//
//  Thread-safety: reentrant. Only the component's own bundle, a local path,
//  is read here.
//

#pragma once

#include <dispatch/dispatch.h>

#include <memory>
#include <string>

#include "IntakeNames.h"
#include "IntakeProcess.h"
#include "intake/IntakeCliChoice.h"
#include "intake/IntakeCliRunner.h"

namespace intake JL_HIDDEN {

// The CLI inside the component bundle at `bundleDir`,
// Contents/Helpers/intake, and its version from
// Contents/Resources/intake/cli-version.
BundledCli bundledCliIn(const std::string &bundleDir);

// chooseCli on the disk. Choosing the bundled CLI also gives it back the
// owner's execute bit when an installer dropped it, with one console line; no
// other file is ever touched.
CliChoice chooseCli(const std::string &cliPath, bool useBundled, const std::string &bundledPath);

// The bundled CLI at `path` could not be spawned on this processor, or macOS
// stopped it while its file is quarantined.
BundledFailure bundledFailure(const ProcessResult &result, const std::string &path);
std::string bundledFailureText(const ProcessResult &result, const std::string &path);

// ~/Library/Caches/foo_jl_intake (the user Caches directory plus
// foo_jl_intake): the production output directory for every class but
// ReadOnly. Only computed; IntakeProcess creates it on first use. Empty when
// Foundation reports no Caches directory.
std::string defaultCliOutputDirectory();

// cliFilesOnDisk() and bundledFailure(). Without an executor, so every call
// needs a lane.
const CliHost &cliHostOnMac();

// A lane that only posts, to `queue`: for handlers.
std::shared_ptr<jl::Lane> laneOn(dispatch_queue_t _Nonnull queue);

// IntakeCliRunner's, with the handlers on `queue` (nil: the main queue).
bool startCliCommand(ProcessRunner &runner, const CliConfig &config, const CliRequest &request,
                     const CliRunOptions &options, dispatch_queue_t _Nullable queue,
                     CliBudgetHandler onBudget, CliCompletion completion,
                     std::string *_Nullable refusal);

} // namespace intake
