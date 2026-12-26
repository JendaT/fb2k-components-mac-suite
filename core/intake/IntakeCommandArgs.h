//
//  IntakeCommandArgs.h
//  foo_jl_intake
//
//  Builds the argv and environment for one intake CLI call (PLAN.md 3.4).
//  No shell is ever involved: the result is an argv array for posix_spawn,
//  and every value (a collection name such as "[A & B]", a reject reason)
//  reaches the CLI byte for byte. Every call gets --json.
//
//  HARD INVARIANT (PLAN.md risk 3a): a mutating command (propose, assign,
//  approve, reject, execute, resume, gc; dry runs included) with no ids is
//  refused, and nothing is spawned. With no roots the CLI can act on
//  everything: up to CLI 0.2.1 a bare `gc` collects every placed root in
//  every income folder (commands-p3.ts:491-493; from 0.3.0, contract v1.2,
//  it is E_BAD_ARGS without --all), and `execute --approved` places every
//  approved root.
//  scan (B12) takes no ids: it names exactly one income folder
//  (CliRequest::income), and one without is refused (the only other form
//  is `scan --all`). The argument is the income's name, or its absolute
//  path from `income --json` when the name starts with "-": the CLI's
//  parseArgs would take "--all" or "--json" as a flag (cli.ts:89-92), and
//  it matches an income by name or by that path (commands.ts:181). No dry
//  run is built for scan.
//  For the same reason this module never emits --all-resolved, --approved,
//  --all or a bare `gc` or `scan`, and it only accepts sidecar ids
//  (^itk_[0-9a-f]{8}$, commands-p2.ts:30): a directory would select every
//  virtual root in it (commands-p2.ts:62-73), and a value starting with "-"
//  would be parsed as a flag. Duplicate ids are passed once (the CLI answers
//  a repeat from the state the first occurrence left behind).
//  Ids bound `execute <ids> --resume` only from CLI 0.2.1 (5a665e93); older
//  CLIs ignore them and resume every placing root. So Resume is refused
//  unless CliConfig::cliVersion is 0.2.1 or later (cliSupportsPerRootResume)
//  or the CLI lists `commands` (CliConfig::cliListsCommands, contract v1.2).
//
//  Tag commands (doc 03 v1.3, amendment 004; feature-detect both with
//  cliSupportsCommand): `tags` and `tag-apply` always name exactly one
//  release, by one sidecar id or by `--release-dir <abs>` (never both,
//  never neither; a second id is refused: one album at a time).
//   - `--release-dir`: absolute, no NUL byte, lexically clean (no "//",
//     "." or ".." segment, no trailing "/"), not "/", and not at or under
//     any of CliRequest::incomeFolders (whole components, byte for byte).
//     The caller maps the folder into the CLI's namespace and NFC first
//     (IntakeTagAddress releaseDirForCli), and passes the income folders in
//     the same form; the CLI refuses the same thing by real path.
//   - `--mb` must be a UUID (8-4-4-4-12 hex), `--discogs` match
//     ^[1-9][0-9]{0,15}$, `--undo` match ^u_[0-9a-f]{12}$, `--choices` be an
//     absolute path with no NUL byte; `--files-from` is `income` or
//     `library`.
//   - `tags`: `--offline`, `--mb`, `--discogs`; no dry run (the CLI ignores
//     one), no `--refresh` (no UI for it in v1).
//   - `tag-apply`: one form (TagApplyForm). Choices: `--choices F`
//     [`--remember-artist`]. AllBetter: only with `--dry-run` (Pick all
//     better fills picks; a real `--all-better` is never sent), with
//     `--files-from S` and optional `--mb`/`--discogs`. Clear, Undo
//     (`--undo U`), Recover: nothing else, never a dry run. `--offline`
//     with any form. Options of another form are refused.
//  Classes: `tags` and `tag-apply --dry-run` are read-only (doc 03 v1.3:
//  killable); a real `tag-apply` is TagWrite: never killed.
//
//  Setup commands (doc 03 v1.4 "Setup commands", amendment 005; feature-
//  detect them with cliSupportsCommand). None takes ids, and every value is
//  a clean absolute path, so none can start with "-". Every command but
//  Init and Bootstrap refuses the setup options (hasSetupOptions).
//   - Init: `init --rules-dir <targetRulesDir> --spec <specFile>
//     [--dry-run] --json`. targetRulesDir is lexically clean, absolute, not
//     "/" and has no NUL byte; specFile is clean absolute, its name is a
//     setup spec file name (isSetupSpecFileName) and its folder is
//     specDirectory, which must be given. No trees or library roots. Class
//     Mutating, its dry run too (doc 03 "Timeouts": never killed before
//     the 15-minute cap).
//   - Bootstrap: `bootstrap --tree <t1> [--tree <t2>] --out
//     <targetRulesDir> --json`. One or two trees, each clean absolute, not
//     "/", no NUL byte, neither at or under the other (pathAtOrUnder), and
//     each byte for byte one of libraryRoots; targetRulesDir as for Init. No
//     spec file, no dry run. `--force` and `--prior-weight` are never
//     emitted. Class Bootstrap: pipes, killed at its budget and at quit.
//   - Doctor: `doctor --json`. No ids, no dry run, no setup options.
//     Read-only.
//
//  Executable:
//   - The configured CLI path must be absolute. A path ending in ".ts" runs
//     as [bun, cli.ts, ...], because `#!/usr/bin/env bun` fails from the GUI
//     (cli.ts:1). Anything else is executed directly.
//   - bun is the configured bun path when one is set, otherwise the first
//     executable `bun` in the search directories (default ~/.bun/bin,
//     /opt/homebrew/bin, /usr/local/bin; findBun, which the
//     preferences page shows too). It is probed for every call, so a
//     non-.ts CLI with a bun shebang finds it on PATH too. A configured bun
//     path that is not an executable file is an error (NoCli) only for a .ts
//     CLI; any other CLI does not need bun, so it is ignored and bun probed.
//
//  Environment: the base environment (CliConfig::baseEnvironment, a
//  snapshot taken on the main thread), with
//   - PATH = the bun directory (when bun was found), then
//     /opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin, then
//     the remaining entries of the inherited PATH; duplicates dropped. Child
//     tools (metaflac, python3 for the beets shim; providers.ts:168,
//     provenance.ts:22) then resolve the same way whether foobar2000 was
//     started from Finder or from a terminal.
//   - INTAKE_RULES_DIR = the configured rules folder, only when one is
//     configured (config.ts:15-16). Otherwise an inherited value is kept.
//
//  Results:
//   - Refused: the request breaks an invariant (a caller bug). Nothing may
//     be spawned; IntakeCliRunner returns the refusal synchronously.
//   - NoCli: the configuration cannot run (no CLI path, bun missing, ...).
//     IntakeCliRunner reports it as host-synthesized E_NO_CLI (doc 03).
//
//  On Windows (path::Style::Windows) the CLI runs natively, so every path is
//  a drive or share path with "\" ("D:\Music", "\\nas\music"). There is no
//  "/" to refuse: a whole drive or share may be a library or rules folder, as
//  a volume may on the Mac. bun is bun.exe, found in %USERPROFILE%\.bun\bin,
//  the PATH list is cut at ";", names of variables match in any case, and PATH
//  keeps the spelling the environment has ("Path"). It gets the bun directory
//  first and no others: Windows has no folders that a program started from the
//  desktop would miss.
//
//  Thread-safety: buildInvocation is reentrant. It asks the disk (CliFiles,
//  for the bun candidates and a .ts CLI path), so never call it on the
//  decorate path. The environment comes from the caller: reading the
//  process's own on a worker races with a setenv.
//

#pragma once

#include "common/Base.h"

#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "intake/IntakeCliRequest.h"  // CliRequest
#include "intake/IntakeCliSource.h"
#include "intake/IntakeSettingsParse.h"  // defaultBunSearchDirs, bunCandidates

JL_COMPONENT_BEGIN(intake)

struct CliConfig {
    // The CLI to run: the cli_path preference or the bundled CLI, whichever
    // chooseCli (IntakeCliChoice) chose. Empty: none (E_NO_CLI), for
    // noCliReason.
    std::string cliPath;
    CliSource cliSource = CliSource::Override; // where cliPath comes from
    std::string noCliReason;                   // no cliPath: why; empty means kNotSetUpText
    std::string bunPath;   // explicit bun; empty means probe the search directories
    std::vector<std::string> bunSearchDirs; // empty means defaultBunSearchDirs()
    std::string rulesDir;  // empty means INTAKE_RULES_DIR is left as inherited
    // The environment to start from, "NAME=value" each: take it with
    // processEnvironmentSnapshot() on the main thread and keep it here.
    // nullopt is a configuration that cannot run (NoCli).
    std::optional<std::vector<std::string>> baseEnvironment;
    // The `cli` version from the last `version` call; empty until known.
    // Resume is refused unless it is 0.2.1 or later (see the invariant),
    // or the same call listed `commands`.
    std::string cliVersion;
    // That `version` call listed `commands` (contract v1.2, CLI 0.3.0 and
    // later), which scope `execute <ids> --resume` to the ids whatever the
    // `cli` string says (a pre-release such as "0.3.0-rc.1" fails the strict
    // semver). Set both from one CliVersionInfo, so Resume is accepted here
    // whenever cliSupportsCommand offers it.
    bool cliListsCommands = false;
};

// How a call runs (PLAN.md 3.2, 3.4; doc 03 v1.3 "Timeouts"). A mutating
// command is classified by command, whatever its flags: a dry run is never
// killed at the 10 s budget. The exception is `tag-apply --dry-run`, which
// doc 03 v1.3 counts as read-only.
enum class CommandClass {
    ReadOnly,      // version, status, collections, income, tags, tag-apply
                   // --dry-run: pipes, killed at the budget (the caller
                   // sets 5 min for the tag commands, IntakeTagAddress)
    Mutating,      // propose, assign, approve, reject, gc, scan, dry runs
                   // included: output files, reported at the budget, killed
                   // only at the 15-minute hard cap
    ExecuteDryRun, // execute or resume with --dry-run: output files, no
                   // E_CLI_TIMEOUT (doc 03 excepts execute), a lane release
                   // at the budget, never killed (execute is never killed)
    Detached,      // execute and resume: output files, no budget report,
                   // never killed
    TagWrite,      // a real tag-apply (every form): output files, reported
                   // at the budget (E_CLI_TIMEOUT), never killed, no cap
                   // (doc 03 v1.3: "Never killed by a consumer")
    Bootstrap,     // bootstrap (doc 03 v1.4): pipes (its output is small),
                   // killed at its 15-minute budget and at quit
                   // (cancelReadLane, closeReadLane), as the contract asks
};

CommandClass commandClass(const CliRequest &request);

enum class BuildStatus {
    Ok,
    NoCli,   // the configuration cannot run the CLI
    Refused, // the request breaks an invariant; never spawn
};

struct CliInvocation {
    BuildStatus status = BuildStatus::Refused;
    std::string message;                   // NoCli / Refused: why
    std::string executable;                // Ok: absolute path, argv[0]
    std::vector<std::string> arguments;    // Ok: the full argv
    std::vector<std::string> environment;  // Ok: the full environment
    CommandClass commandClass = CommandClass::ReadOnly;
};

// What buildInvocation asks the disk: whether an absolute path is a regular
// file that this process may run, or read.
struct CliFiles {
    std::function<bool(const std::string &path)> isExecutable;
    std::function<bool(const std::string &path)> isReadable;
};

// The first bun in `searchDirs` that is an executable file, or "".
std::string findBun(const std::vector<std::string> &searchDirs, const CliFiles &files,
                    path::Style style = path::kNative);

// Request checks first (Refused, including Resume on a CLI older than
// 0.2.1), then the configuration (NoCli).
CliInvocation buildInvocation(const CliConfig &config, const CliRequest &request, const CliFiles &files,
                              path::Style style = path::kNative);

// True for ^itk_[0-9a-f]{8}$.
bool isSidecarId(std::string_view text);

// The tag command value rules (see the top of this file).
bool isMbReleaseId(std::string_view text);      // 8-4-4-4-12 hex digits, either case
bool isDiscogsReleaseId(std::string_view text); // ^[1-9][0-9]{0,15}$
bool isUndoId(std::string_view text);           // ^u_[0-9a-f]{12}$

// `dir` is `folder` or lies under it, whole components, byte for byte
// (both lexically clean absolute paths; "/" holds every path). On Windows the
// letter of a drive matches in any case, and a key (IntakePath) will do too.
bool pathAtOrUnder(std::string_view dir, std::string_view folder, path::Style style = path::kNative);

// `path` as lexicalAbsolutePath would write it: absolute, no "//", "." or
// ".." segment, no trailing "/" (except "/" itself). On Windows only with "\";
// a drive's root ends in one ("D:\"), a share's may.
bool isLexicallyCleanAbsolute(std::string_view path, path::Style style = path::kNative);

// A setup spec file name, setupspec-<pid>-<serial>.json: both decimal, no
// leading zero, pid and serial above 0 (IntakeSetupSpec setupSpecFileName).
bool isSetupSpecFileName(std::string_view name);

JL_COMPONENT_END
