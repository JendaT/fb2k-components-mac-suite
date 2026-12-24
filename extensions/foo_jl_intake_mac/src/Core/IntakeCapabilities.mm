//
//  IntakeCapabilities.mm
//  foo_jl_intake
//

#include "IntakeCapabilities.h"

#include "intake/IntakeSemver.h"

#include <algorithm>

namespace intake JL_HIDDEN {

namespace {

std::string utf8(NSString *text) {
    const char *bytes = text.UTF8String;
    return bytes ? std::string(bytes) : std::string();
}

} // anonymous namespace

CliVersionInfo parseCliVersionInfo(id data) {
    CliVersionInfo info;
    @autoreleasepool {
        if (![data isKindOfClass:[NSDictionary class]]) return info;
        NSDictionary *dict = data;
        id cli = dict[@"cli"];
        if ([cli isKindOfClass:[NSString class]]) info.cli = utf8(cli);
        id commands = dict[@"commands"];
        if ([commands isKindOfClass:[NSArray class]]) {
            info.hasCommands = true;
            for (id entry in (NSArray *)commands) {
                if ([entry isKindOfClass:[NSString class]]) info.commands.push_back(utf8(entry));
            }
        }
        id features = dict[@"features"];
        if ([features isKindOfClass:[NSArray class]]) {
            info.hasFeatures = true;
            for (id entry in (NSArray *)features) {
                if ([entry isKindOfClass:[NSString class]]) info.features.push_back(utf8(entry));
            }
        }
    }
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

} // namespace intake
