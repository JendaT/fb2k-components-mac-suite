#pragma once
#include <memory>
#include <set>
#include <string>

#include "intake/IntakeCommandArgs.h"

// What buildInvocation finds on a disk that holds these files and nothing else.
inline jl::intake::CliFiles filesOf(std::set<std::string> executable = {}, std::set<std::string> readable = {}) {
    const auto run = std::make_shared<std::set<std::string>>(std::move(executable));
    const auto read = std::make_shared<std::set<std::string>>(std::move(readable));
    return {[run](const std::string& path) { return run->contains(path); },
            [read](const std::string& path) { return read->contains(path); }};
}
