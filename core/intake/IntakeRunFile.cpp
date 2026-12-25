//
//  IntakeRunFile.cpp
//  foo_jl_intake
//

#include "intake/IntakeRunFile.h"

#include <algorithm>

JL_COMPONENT_BEGIN(intake)

namespace {

constexpr size_t kMaxTokenLength = 64;

bool tokenChar(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-';
}

bool isStemWithPrefix(std::string_view stem, std::string_view prefix) {
    if (stem.size() <= prefix.size() || stem.compare(0, prefix.size(), prefix) != 0) return false;
    const std::string_view token = stem.substr(prefix.size());
    if (token.empty() || token.size() > kMaxTokenLength) return false;
    return std::all_of(token.begin(), token.end(), tokenChar);
}

} // anonymous namespace

bool isRunStem(std::string_view stem) {
    return isStemWithPrefix(stem, kRunFilePrefix) || isStemWithPrefix(stem, kTagWriteRunPrefix);
}

bool isTagWriteStem(std::string_view stem) {
    return isStemWithPrefix(stem, kTagWriteRunPrefix);
}

bool parseRunFileName(std::string_view name, std::string &stem, RunFileKind &kind) {
    static const struct {
        std::string_view ext;
        RunFileKind kind;
    } kExts[] = {{".run", RunFileKind::Run}, {".json", RunFileKind::Output}, {".tmp", RunFileKind::Temp}};
    for (const auto &e : kExts) {
        if (!name.ends_with(e.ext)) continue;
        const std::string_view s = name.substr(0, name.size() - e.ext.size());
        if (!isRunStem(s)) return false;
        stem = std::string(s);
        kind = e.kind;
        return true;
    }
    return false;
}

std::string runFileName(const std::string &stem) {
    return stem + ".run";
}

std::string runOutputName(const std::string &stem) {
    return stem + ".json";
}

std::string runTempName(const std::string &stem) {
    return stem + ".tmp";
}

JL_COMPONENT_END
