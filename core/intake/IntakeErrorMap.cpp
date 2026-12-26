//
//  IntakeErrorMap.cpp
//  foo_jl_intake
//

#include "intake/IntakeErrorMap.h"

JL_COMPONENT_BEGIN(intake)

namespace {

struct KnownCode {
    const char *code;
    const char *text;
};

// Host codes (doc 03) plus the codes CLI 0.2.1 emits
// (feature/intake-cli tools/intake/src), and E_LOCKED from the CLI's
// album lock (not in doc 03 yet): another intake process held that root's
// lock past a 5 s wait; path the root dir, msg the holder's command, pid
// and host, ending "try again later" (so its phrase does not repeat it).
// Per root, like E_BAD_STATUS. Unknown codes stay renderable.
const KnownCode kKnownCodes[] = {
    {"E_NO_CLI", "Intake CLI not available"},
    {"E_CLI_TIMEOUT", "Intake CLI timed out"},
    {"E_NO_RULES", "Intake rules not configured"},
    {"E_NO_JOURNAL", "Intake journal unavailable"},
    {"E_INTERNAL", "Intake CLI internal error"},
    {"E_BAD_ARGS", "Invalid intake command"},
    {"E_BAD_STATUS", "Not allowed in the current state"},
    {"E_NOT_FOUND", "Release not found"},
    {"E_PARSE", "Unreadable sidecar"},
    {"E_NO_TARGET", "No target collection"},
    {"E_NO_EVIDENCE", "Not enough evidence to identify"},
    {"E_VERIFY", "Verification failed"},
    {"E_TARGET_EXISTS", "Target folder already exists"},
    {"E_EXISTS", "Already exists"},
    // Contract v1.4 (amendment 005): a write failure of init or bootstrap.
    {"E_IO", "File error"},
    {"E_ARCHIVE", "Archive could not be unpacked"},
    {"E_ARCHIVE_TOOL", "Archive tool missing"},
    {"E_LOCKED", "Album busy"},
    // Amendment 004 (doc 03 v1.3): the tag commands, and E_BAD_RULES (a
    // rules file that exists but cannot be used).
    {"E_TAG_WRITER", "Tag helper failed"},
    {"E_TAG_CONFLICT", "Tags changed meanwhile"},
    {"E_UNDO_CONFLICT", "Tags changed since that write"},
    {"E_NO_CHANGES", "Nothing to change"},
    {"E_NOT_FOUND_OFFLINE", "Not found offline"},
    {"E_BAD_RULES", "Rules file unusable"},
};

// doc 03 v1.3 "Inert state": E_BAD_RULES counts like E_NO_RULES (a broken
// income.yaml fails status), but only from version or status: a broken
// artist-spelling.yaml fails `tags` alone and never makes the view inert.
bool isProviderWideCode(std::string_view code) {
    return code == kErrorNoCli || code == kErrorCliTimeout || code == "E_NO_RULES" || code == "E_BAD_RULES";
}

} // anonymous namespace

ErrorScope errorScope(CliCommand command, std::string_view code) {
    bool inventoryCall = command == CliCommand::Version || command == CliCommand::Status;
    return inventoryCall && isProviderWideCode(code) ? ErrorScope::ProviderInert
                                                     : ErrorScope::PerCommand;
}

ErrorScope resultScope(CliCommand command, const EnvelopeResult &result) {
    for (const CliError &e : result.errors) {
        if (errorScope(command, e.code) == ErrorScope::ProviderInert) return ErrorScope::ProviderInert;
    }
    return ErrorScope::PerCommand;
}

const char *knownErrorText(std::string_view code) {
    for (const KnownCode &k : kKnownCodes) {
        if (code == k.code) return k.text;
    }
    return nullptr;
}

std::string renderError(const CliError &error) {
    std::string out;
    if (const char *known = knownErrorText(error.code)) {
        out = known;
        if (!error.msg.empty()) out += ": " + error.msg;
    } else {
        out = error.msg.empty() ? error.code : error.msg;
    }
    if (out.empty()) out = "Unknown intake error";
    if (error.hasPath && !error.path.empty()) out += " (" + error.path + ")";
    return out;
}

JL_COMPONENT_END
