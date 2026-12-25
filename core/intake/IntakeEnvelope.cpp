//
//  IntakeEnvelope.cpp
//  foo_jl_intake
//

#include "intake/IntakeEnvelope.h"

#include "intake/IntakeJson.h"

JL_COMPONENT_BEGIN(intake)

const char *const kErrorNoCli = "E_NO_CLI";
const char *const kErrorCliTimeout = "E_CLI_TIMEOUT";

namespace {

bool isJsonSpace(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

std::string_view trimmed(std::string_view s) {
    size_t begin = 0, end = s.size();
    while (begin < end && isJsonSpace(s[begin])) begin++;
    while (end > begin && isJsonSpace(s[end - 1])) end--;
    return s.substr(begin, end - begin);
}

// Rule 6: CLI 0.6.0's E_NO_RULES members, only when both have their types.
std::optional<NoRulesMembers> noRulesMembers(const Json &entry) {
    const Json *exists = entry.find("path_exists");
    const Json *found = entry.find("found");
    if (!exists || !exists->asBool() || !found || !found->asArray()) return std::nullopt;
    NoRulesMembers members;
    members.pathExists = *exists->asBool();
    for (const Json &name : *found->asArray()) {
        if (!name.asString()) return std::nullopt;
        members.found.push_back(textOrEmpty(&name));
    }
    return members;
}

EnvelopeResult host(CliOutcome outcome, const char *code, std::string detail) {
    EnvelopeResult r;
    r.outcome = outcome;
    CliError e;
    e.code = code;
    e.msg = detail;
    r.errors.push_back(std::move(e));
    r.detail = std::move(detail);
    return r;
}

} // anonymous namespace

const char *cliOutcomeName(CliOutcome outcome) {
    switch (outcome) {
        case CliOutcome::Ok: return "ok";
        case CliOutcome::Partial: return "partial";
        case CliOutcome::Failed: return "failed";
        case CliOutcome::NoCli: return "no-cli";
        case CliOutcome::Timeout: return "timeout";
        case CliOutcome::Cancelled: return "cancelled";
    }
    return "?";
}

EnvelopeResult hostNoCli(std::string detail) {
    return host(CliOutcome::NoCli, kErrorNoCli, std::move(detail));
}

EnvelopeResult hostTimeout(std::string detail) {
    return host(CliOutcome::Timeout, kErrorCliTimeout, std::move(detail));
}

EnvelopeResult parseEnvelope(std::string_view stdoutText, int exitCode) {
    // Rule 5 first: other exit codes say nothing usable, whatever stdout holds.
    if (exitCode != 0 && exitCode != 1 && exitCode != 2) {
        return hostNoCli("exit code " + std::to_string(exitCode));
    }

    std::string_view text = trimmed(stdoutText);
    if (text.empty()) return hostNoCli("empty stdout (exit " + std::to_string(exitCode) + ")");

    const Json envelope = parseJsonValue(text);
    if (envelope.isNull()) return hostNoCli("stdout is not one JSON value");
    if (!envelope.asObject()) return hostNoCli("stdout is not a JSON object");

    const Json *ok = envelope.find("ok");
    if (!ok || !ok->asBool()) return hostNoCli("envelope has no boolean ok");
    const Json *errors = envelope.find("errors");
    if (!errors || !errors->asArray()) return hostNoCli("envelope has no errors array");
    const Json *data = envelope.find("data");
    if (!data) return hostNoCli("envelope has no data member");

    std::vector<CliError> parsed;
    for (const Json &entry : *errors->asArray()) {
        if (!entry.asObject()) return hostNoCli("malformed error entry");
        const std::string *code = stringOf(entry.find("code"));
        if (!code || code->empty()) return hostNoCli("error entry without a code");
        CliError e;
        e.code = untilNul(*code);
        e.msg = textOrEmpty(entry.find("msg"));
        if (const std::string *path = stringOf(entry.find("path"))) {
            e.path = untilNul(*path);
            e.hasPath = true;
        }
        if (e.code == "E_NO_RULES") e.noRules = noRulesMembers(entry);
        parsed.push_back(std::move(e));
    }

    const bool okValue = *ok->asBool();
    EnvelopeResult r;
    switch (exitCode) {
        case 0:
            if (!okValue) return hostNoCli("exit 0 with ok false");
            if (!parsed.empty()) return hostNoCli("exit 0 with errors");
            r.outcome = CliOutcome::Ok;
            r.data = *data;
            return r;
        case 1:
            if (okValue) return hostNoCli("exit 1 with ok true");
            if (parsed.empty()) return hostNoCli("exit 1 without errors");
            r.outcome = CliOutcome::Partial;
            r.data = *data;
            r.errors = std::move(parsed);
            return r;
        default: // 2
            if (okValue) return hostNoCli("exit 2 with ok true");
            if (parsed.empty()) return hostNoCli("exit 2 without errors");
            if (!data->isNull() && !(data->asArray() && data->asArray()->empty())) {
                return hostNoCli("exit 2 with data");
            }
            r.outcome = CliOutcome::Failed;
            r.errors = std::move(parsed);
            return r;
    }
}

EnvelopeResult interpretProcessResult(const ProcessResult &result) {
    if (result.cancelled) {
        EnvelopeResult r;
        r.outcome = CliOutcome::Cancelled;
        r.detail = "cancelled";
        return r;
    }
    if (result.killedForTimeout) {
        if (result.hardCapHit) {
            return hostTimeout("still running at the hard cap; terminated");
        }
        return hostTimeout("no exit within the time budget; terminated");
    }
    switch (result.end) {
        case ProcessEnd::SpawnFailed:
            return hostNoCli("cannot start the intake CLI (" + result.spawnStage + "): " +
                             result.spawnErrorText);
        case ProcessEnd::Abandoned:
            // Only a signalled process is abandoned, so killedForTimeout or
            // cancelled is set; kept for completeness.
            return hostTimeout("the intake CLI did not die after SIGKILL");
        case ProcessEnd::WaitFailed:
            return hostNoCli("the exit status of the intake CLI was lost");
        case ProcessEnd::Signaled:
            return hostNoCli(std::string("the intake CLI was terminated by signal ") +
                             std::to_string(result.termSignal));
        case ProcessEnd::Exited:
            break;
    }
    if (!result.outputError.empty()) return hostNoCli(result.outputError);
    if (result.stdoutTruncated) return hostNoCli("stdout exceeded its size cap");
    return parseEnvelope(result.stdoutData, result.exitCode);
}

std::vector<std::string> idsInData(const Json &data) {
    std::vector<std::string> ids;
    const Json::Array *rows = data.asArray();
    if (!rows) return ids;
    for (const Json &row : *rows) {
        if (const std::string *id = stringOf(row.find("id"))) ids.push_back(untilNul(*id));
    }
    return ids;
}

JL_COMPONENT_END
