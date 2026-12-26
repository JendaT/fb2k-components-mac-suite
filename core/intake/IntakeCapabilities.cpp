//
//  IntakeCapabilities.cpp
//  foo_jl_intake
//

#include "intake/IntakeCapabilities.h"

#include "intake/IntakeJson.h"
#include "intake/IntakeSemver.h"

#include <algorithm>

JL_COMPONENT_BEGIN(intake)

namespace {

// The strings of an array member; false when the member is no array.
bool readList(const Json *value, std::vector<std::string> &out) {
    const Json::Array *list = value ? value->asArray() : nullptr;
    if (!list) return false;
    for (const Json &entry : *list) {
        if (const std::string *text = entry.asString()) out.push_back(untilNul(*text));
    }
    return true;
}

} // anonymous namespace

CliVersionInfo parseCliVersionInfo(const Json &data) {
    CliVersionInfo info;
    info.cli = textOrEmpty(data.find("cli"));
    info.hasCommands = readList(data.find("commands"), info.commands);
    info.hasFeatures = readList(data.find("features"), info.features);
    return info;
}

bool cliHasFeature(const CliVersionInfo &info, const std::string &name) {
    return std::find(info.features.begin(), info.features.end(), name) != info.features.end();
}

bool cliSupportsCommand(const CliVersionInfo &info, CliCommand command) {
    if (info.hasCommands) {
        const std::string word = cliCommandWord(command);
        const bool listed = std::find(info.commands.begin(), info.commands.end(), word) != info.commands.end();
        // An older CLI lists a `bootstrap` too: only a safe one runs.
        if (command == CliCommand::Bootstrap) return listed && cliHasFeature(info, kFeatureBootstrapSafe);
        return listed;
    }
    switch (command) {
        case CliCommand::Reject: return cliSupportsReject(info.cli);
        case CliCommand::Resume: return cliSupportsPerRootResume(info.cli);
        case CliCommand::Income: return false;
        // B12 runs scan only on a CLI that lists it (contract v1.2), and
        // the tag commands come with CLI 0.4.0 (contract v1.3), which
        // lists them.
        case CliCommand::Scan:
        case CliCommand::Tags:
        case CliCommand::TagApply: return false;
        // The setup commands come with contract v1.4, which lists them.
        case CliCommand::Init:
        case CliCommand::Bootstrap:
        case CliCommand::Doctor: return false;
        case CliCommand::Version:
        case CliCommand::Status:
        case CliCommand::Collections:
        case CliCommand::Propose:
        case CliCommand::Assign:
        case CliCommand::Approve:
        case CliCommand::Execute:
        case CliCommand::Gc:
            return true;
    }
    return false;
}

bool cliListsGcPaths(const CliVersionInfo &info) {
    return semverAtLeast(info.cli, 0, 5, 0);
}

bool cliReportsBlockers(const CliVersionInfo &info) {
    return semverAtLeast(info.cli, 0, 5, 0);
}

bool cliDefersScans(const CliVersionInfo &info) {
    return semverAtLeast(info.cli, 0, 5, 0);
}

bool cliRebuildsGrownRoots(const CliVersionInfo &info) {
    return semverAtLeast(info.cli, 0, 5, 0);
}

JL_COMPONENT_END
