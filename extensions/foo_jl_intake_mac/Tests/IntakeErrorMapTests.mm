//
//  IntakeErrorMapTests.mm
//  foo_jl_intake_mac
//
//  Unit tests for IntakeErrorMap: provider-wide vs per-command scope
//  (PLAN.md 3.4) and the user-facing text for known and unknown codes,
//  E_LOCKED (the CLI's album lock) included.
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/Core/IntakeEnvelope.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeErrorMap.h"
#include "TestHarness.h"

using intake::CliCommand;
using intake::CliError;
using intake::ErrorScope;

namespace {

CliError err(const char *code, const char *msg = "", const char *path = nullptr) {
    CliError e;
    e.code = code;
    e.msg = msg;
    if (path) {
        e.path = path;
        e.hasPath = true;
    }
    return e;
}

} // anonymous namespace

int main(void) {
    @autoreleasepool {
        // --- scope table ---
        g_context = "scope";
        const char *inert[] = {"E_NO_CLI", "E_NO_RULES", "E_CLI_TIMEOUT"};
        int inertOk = 0;
        for (const char *code : inert) {
            if (intake::errorScope(CliCommand::Version, code) == ErrorScope::ProviderInert &&
                intake::errorScope(CliCommand::Status, code) == ErrorScope::ProviderInert) {
                inertOk++;
            }
        }
        CHECK_EQ(inertOk, 3, "E_NO_CLI, E_NO_RULES, E_CLI_TIMEOUT on version/status: provider inert");

        // Income included: doc 03 v1.2 makes only version and status inert.
        // B12's background scan too: its failure never makes the provider
        // inert.
        const CliCommand others[] = {CliCommand::Collections, CliCommand::Income, CliCommand::Propose,
                                     CliCommand::Assign,      CliCommand::Approve, CliCommand::Reject,
                                     CliCommand::Execute,     CliCommand::Resume,  CliCommand::Gc,
                                     CliCommand::Scan};
        int perCommand = 0, total = 0;
        for (CliCommand cmd : others) {
            for (const char *code : inert) {
                total++;
                if (intake::errorScope(cmd, code) == ErrorScope::PerCommand) perCommand++;
            }
        }
        CHECK_EQ(perCommand, total, "the same codes on any other command: per command");

        CHECK(intake::errorScope(CliCommand::Status, "E_INTERNAL") == ErrorScope::PerCommand,
              "E_INTERNAL on status: per command (not E_NO_CLI)");
        CHECK(intake::errorScope(CliCommand::Status, "E_PARSE") == ErrorScope::PerCommand,
              "E_PARSE on status: per command");
        CHECK(intake::errorScope(CliCommand::Version, "E_SOMETHING_NEW") == ErrorScope::PerCommand,
              "an unknown code on version: per command");
        CHECK(intake::errorScope(CliCommand::Status, "e_no_rules") == ErrorScope::PerCommand,
              "codes are case-sensitive");
        // E_LOCKED (the CLI's album lock) is per root, like E_BAD_STATUS:
        // never provider-wide, on any command.
        const CliCommand lockCommands[] = {CliCommand::Version, CliCommand::Status, CliCommand::Propose,
                                           CliCommand::Assign,  CliCommand::Approve, CliCommand::Reject,
                                           CliCommand::Execute, CliCommand::Resume,  CliCommand::Gc,
                                           CliCommand::Scan};
        int lockPerCommand = 0;
        for (CliCommand cmd : lockCommands) {
            if (intake::errorScope(cmd, "E_LOCKED") == ErrorScope::PerCommand) lockPerCommand++;
        }
        CHECK_EQ(lockPerCommand, (int)(sizeof lockCommands / sizeof lockCommands[0]),
                 "E_LOCKED on any command: per command, never inert");

        // doc 03 v1.3 (004.22): E_BAD_RULES makes the view inert only from
        // version or status (a broken income.yaml); from tags (a broken
        // artist spelling list) it is that window's error.
        CHECK(intake::errorScope(CliCommand::Version, "E_BAD_RULES") == ErrorScope::ProviderInert &&
                  intake::errorScope(CliCommand::Status, "E_BAD_RULES") == ErrorScope::ProviderInert,
              "E_BAD_RULES on version/status: provider inert");
        CHECK(intake::errorScope(CliCommand::Tags, "E_BAD_RULES") == ErrorScope::PerCommand &&
                  intake::errorScope(CliCommand::TagApply, "E_BAD_RULES") == ErrorScope::PerCommand &&
                  intake::errorScope(CliCommand::Propose, "E_BAD_RULES") == ErrorScope::PerCommand,
              "E_BAD_RULES on tags, tag-apply, propose: per command");
        const char *tagCodes[] = {"E_NO_CLI", "E_CLI_TIMEOUT", "E_NO_RULES", "E_TAG_WRITER", "E_TAG_CONFLICT",
                                  "E_UNDO_CONFLICT", "E_NO_CHANGES", "E_NOT_FOUND_OFFLINE", "E_LOCKED"};
        int tagPerCommand = 0;
        for (const char *code : tagCodes) {
            if (intake::errorScope(CliCommand::Tags, code) == ErrorScope::PerCommand &&
                intake::errorScope(CliCommand::TagApply, code) == ErrorScope::PerCommand) {
                tagPerCommand++;
            }
        }
        CHECK_EQ(tagPerCommand, (int)(sizeof tagCodes / sizeof tagCodes[0]),
                 "every error of a tag command is per command (a tag window never makes the view inert)");

        // --- result scope ---
        g_context = "result-scope";
        intake::EnvelopeResult partial;
        partial.outcome = intake::CliOutcome::Partial;
        partial.errors = {err("E_PARSE"), err("E_NO_RULES")};
        CHECK(intake::resultScope(CliCommand::Status, partial) == ErrorScope::ProviderInert,
              "any provider-wide error makes the result provider-wide");
        CHECK(intake::resultScope(CliCommand::Approve, partial) == ErrorScope::PerCommand,
              "not on a mutating command");
        CHECK(intake::resultScope(CliCommand::Status, intake::hostNoCli("x")) == ErrorScope::ProviderInert,
              "host E_NO_CLI on status: provider inert");
        CHECK(intake::resultScope(CliCommand::Version, intake::hostTimeout("x")) == ErrorScope::ProviderInert,
              "host E_CLI_TIMEOUT on version: provider inert");
        intake::EnvelopeResult ok;
        ok.outcome = intake::CliOutcome::Ok;
        CHECK(intake::resultScope(CliCommand::Status, ok) == ErrorScope::PerCommand, "Ok: nothing provider-wide");
        intake::EnvelopeResult locked;
        locked.outcome = intake::CliOutcome::Failed;
        locked.errors = {err("E_LOCKED", "root is busy", "/r/a")};
        CHECK(intake::resultScope(CliCommand::Propose, locked) == ErrorScope::PerCommand &&
                  intake::resultScope(CliCommand::Execute, locked) == ErrorScope::PerCommand &&
                  intake::resultScope(CliCommand::Status, locked) == ErrorScope::PerCommand,
              "an E_LOCKED result: per command");

        // --- text ---
        g_context = "text";
        const char *known[] = {"E_NO_CLI", "E_CLI_TIMEOUT", "E_NO_RULES", "E_NO_JOURNAL", "E_INTERNAL",
                               "E_BAD_ARGS", "E_BAD_STATUS", "E_NOT_FOUND", "E_PARSE", "E_NO_TARGET",
                               "E_NO_EVIDENCE", "E_VERIFY", "E_TARGET_EXISTS", "E_EXISTS", "E_ARCHIVE",
                               "E_ARCHIVE_TOOL", "E_LOCKED"};
        int withText = 0;
        for (const char *code : known) {
            const char *text = intake::knownErrorText(code);
            if (text && *text) withText++;
        }
        CHECK_EQ(withText, (int)(sizeof known / sizeof known[0]),
                 "every code CLI 0.2.1 emits, plus the host codes and E_LOCKED, has a short text");
        CHECK(intake::knownErrorText("E_MOCK_UNKNOWN_CODE") == nullptr, "an unknown code has no fixed text");

        CHECK(intake::renderError(err("E_NO_RULES")) == "Intake rules not configured",
              "known code without msg: the phrase");
        CHECK(intake::renderError(err("E_BAD_STATUS", "cannot approve from status placed", "/r/a")) ==
                  "Not allowed in the current state: cannot approve from status placed (/r/a)",
              "known code: phrase, msg, path");
        // The CLI's E_LOCKED msg (tools/intake lock.ts lockedError): the
        // holder's command, pid and host; path the root dir.
        const char *lockMsg = "root is busy: locked by \"execute\" (pid 4242 on fixture-host); try again later";
        CHECK(intake::knownErrorText("E_LOCKED") == std::string("Album busy"), "E_LOCKED: its phrase");
        CHECK(intake::renderError(err("E_LOCKED", lockMsg)) == std::string("Album busy: ") + lockMsg,
              "E_LOCKED: phrase, then the holder");
        CHECK(intake::renderError(err("E_LOCKED", lockMsg, "/income/dump/Fixture Album")) ==
                  std::string("Album busy: ") + lockMsg + " (/income/dump/Fixture Album)",
              "E_LOCKED with its root dir: the path appended");
        CHECK(intake::renderError(err("E_LOCKED")) == "Album busy", "E_LOCKED without msg: the phrase");
        // Amendment 004's codes.
        CHECK(intake::knownErrorText("E_TAG_WRITER") == std::string("Tag helper failed") &&
                  intake::knownErrorText("E_TAG_CONFLICT") == std::string("Tags changed meanwhile") &&
                  intake::knownErrorText("E_UNDO_CONFLICT") == std::string("Tags changed since that write") &&
                  intake::knownErrorText("E_NO_CHANGES") == std::string("Nothing to change") &&
                  intake::knownErrorText("E_NOT_FOUND_OFFLINE") == std::string("Not found offline") &&
                  intake::knownErrorText("E_BAD_RULES") == std::string("Rules file unusable"),
              "the tag codes and E_BAD_RULES have their phrases");
        CHECK(intake::renderError(err("E_BAD_RULES", "artist-spelling.yaml: not a map", "/rules/artist-spelling.yaml")) ==
                  "Rules file unusable: artist-spelling.yaml: not a map (/rules/artist-spelling.yaml)",
              "E_BAD_RULES: phrase, msg, path"); 
        CHECK(intake::renderError(err("E_MOCK_UNKNOWN_CODE", "mock: an error code no consumer knows", "/r")) ==
                  "mock: an error code no consumer knows (/r)",
              "unknown code: rendered from msg and path");
        CHECK(intake::renderError(err("E_FUTURE")) == "E_FUTURE", "unknown code without msg: the code");
        CliError emptyPath = err("E_FUTURE", "m", "");
        CHECK(intake::renderError(emptyPath) == "m", "an empty path is not appended");
        CHECK(intake::renderError(intake::hostNoCli("exit code 127").errors[0]) ==
                  "Intake CLI not available: exit code 127",
              "host E_NO_CLI renders with its detail");
    }
    TEST_MAIN_END();
}
