//
//  IntakeCliRequest.cpp
//  foo_jl_intake
//

#include "intake/IntakeCliRequest.h"

JL_COMPONENT_BEGIN(intake)

const char *cliCommandWord(CliCommand command) {
    switch (command) {
        case CliCommand::Version: return "version";
        case CliCommand::Status: return "status";
        case CliCommand::Collections: return "collections";
        case CliCommand::Income: return "income";
        case CliCommand::Propose: return "propose";
        case CliCommand::Assign: return "assign";
        case CliCommand::Approve: return "approve";
        case CliCommand::Reject: return "reject";
        case CliCommand::Execute: return "execute";
        case CliCommand::Resume: return "execute";
        case CliCommand::Gc: return "gc";
        case CliCommand::Scan: return "scan";
        case CliCommand::Tags: return "tags";
        case CliCommand::TagApply: return "tag-apply";
        case CliCommand::Init: return "init";
        case CliCommand::Bootstrap: return "bootstrap";
        case CliCommand::Doctor: return "doctor";
    }
    return "version";
}

const char *cliCommandName(CliCommand command) {
    return command == CliCommand::Resume ? "resume" : cliCommandWord(command);
}

bool isMutatingCommand(CliCommand command) {
    switch (command) {
        case CliCommand::Version:
        case CliCommand::Status:
        case CliCommand::Collections:
        case CliCommand::Income:
        case CliCommand::Tags:
        case CliCommand::Doctor:
            return false;
        case CliCommand::Init:
        case CliCommand::Bootstrap:
        case CliCommand::TagApply:
        case CliCommand::Propose:
        case CliCommand::Assign:
        case CliCommand::Approve:
        case CliCommand::Reject:
        case CliCommand::Execute:
        case CliCommand::Resume:
        case CliCommand::Gc:
        case CliCommand::Scan:
            return true;
    }
    return true;
}

bool hasSetupOptions(const CliRequest &r) {
    return !r.targetRulesDir.empty() || !r.specFile.empty() || !r.specDirectory.empty() || !r.trees.empty() ||
           !r.libraryRoots.empty();
}

JL_COMPONENT_END
