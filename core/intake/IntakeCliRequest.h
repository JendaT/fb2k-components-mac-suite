//
//  IntakeCliRequest.h
//  foo_jl_intake
//
//  One call of the intake CLI as the component asks for it: the command and
//  its options. IntakeCommandArgs checks a request and turns it into argv and
//  environment; its header holds the rules for each command. The mutation
//  lane (IntakeMutationLane) tells from a request what holds it.
//
//  Thread-safety: pure functions, no shared state.
//

#pragma once

#include <string>
#include <utility>
#include <vector>

#include "common/Base.h"

JL_COMPONENT_BEGIN(intake)

enum class CliCommand {
    Version,
    Status,
    Collections,
    Income,  // contract v1.2 (CLI 0.3.0); feature-detect with cliSupportsCommand
    Propose,
    Assign,
    Approve,
    Reject,
    Execute,
    Resume, // intake execute <ids...> --resume
    Gc,
    Scan,   // intake scan <income> (B12); feature-detect with cliSupportsCommand
    Tags,     // intake tags (doc 03 v1.3); read-only
    TagApply, // intake tag-apply (doc 03 v1.3); read-only with --dry-run
    Init,      // intake init (doc 03 v1.4); writes a new rules folder
    Bootstrap, // intake bootstrap (doc 03 v1.4); writes the collection maps
    Doctor,    // intake doctor (doc 03 v1.4); read-only
};

// The form of one `tag-apply` call (doc 03 v1.3: exactly one).
enum class TagApplyForm {
    Choices,   // --choices <file>
    AllBetter, // --all-better (dry runs only, see IntakeCommandArgs.h)
    Clear,     // --clear
    Undo,      // --undo <undo_id>
    Recover,   // --recover
};

// The CLI command word ("execute" for Resume too).
const char *cliCommandWord(CliCommand command);
// A distinct name for logs ("resume" for Resume).
const char *cliCommandName(CliCommand command);
// Propose, Assign, Approve, Reject, Execute, Resume, Gc, Scan, TagApply,
// Init and Bootstrap (doc 03 v1.3 counts tag-apply as mutating, its dry run
// excepted: see commandClass). Version, Status, Collections, Income, Tags
// and Doctor are read-only.
bool isMutatingCommand(CliCommand command);

struct CliRequest {
    CliCommand command = CliCommand::Version;
    std::vector<std::string> ids;   // sidecar ids; required for mutating commands but Scan
    bool dryRun = false;            // mutating commands only (not Scan)
    std::string collection;         // Assign: required; sent as --collection <name> --by user
    std::string reason;             // Reject: optional --reason <text>
    std::vector<std::pair<std::string, std::string>> filters; // Status: --filter key=value
    std::string income;             // Scan: required, the income name from `income --json`
    std::string incomePath;         // Scan: that income's absolute path; required (and sent
                                    // instead of the name) when the name starts with "-"

    // Tags and TagApply (see IntakeCommandArgs.h). The release is ids[0]
    // (exactly one id) or releaseDir, never both.
    std::string releaseDir;         // --release-dir: the CLI's namespace, NFC, lexically clean
    std::vector<std::string> incomeFolders; // with releaseDir: refused at or under any of these
    bool offline = false;           // --offline
    std::string mbRelease;          // --mb <uuid>: Tags; TagApply AllBetter
    std::string discogsRelease;     // --discogs <id>: Tags; TagApply AllBetter
    TagApplyForm tagForm = TagApplyForm::Choices;  // TagApply only
    std::string choicesFile;        // Choices: --choices <absolute path>
    bool rememberArtist = false;    // Choices: --remember-artist
    std::string filesFrom;          // AllBetter: --files-from income|library (required)
    std::string undoId;             // Undo: --undo <u_ + 12 hex>

    // Init and Bootstrap (see IntakeCommandArgs.h).
    std::string targetRulesDir;     // Init: --rules-dir; Bootstrap: --out
    std::string specFile;           // Init: --spec, a setup spec file in specDirectory
    std::string specDirectory;      // Init: where spec files go (the output directory)
    std::vector<std::string> trees; // Bootstrap: --tree, one or two
    std::vector<std::string> libraryRoots; // Bootstrap: every tree must be one of these
};

// Any of targetRulesDir, specFile, specDirectory, trees or libraryRoots is
// set: every command but Init and Bootstrap refuses the request.
bool hasSetupOptions(const CliRequest &request);

JL_COMPONENT_END
