//
//  IntakeWatchFilter.cpp
//  foo_jl_intake
//

#include "intake/IntakeWatchFilter.h"

#include <utility>

JL_COMPONENT_BEGIN(intake)

namespace {

constexpr std::string_view kWholeDirectorySidecar = ".intake.json";
constexpr std::string_view kSidecarPrefix = ".intake.";
constexpr std::string_view kSidecarSuffix = ".json";

char asciiLower(char c) {
    return (c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : c;
}

bool equalsIgnoringAsciiCase(std::string_view a, std::string_view b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        if (asciiLower(a[i]) != asciiLower(b[i])) return false;
    }
    return true;
}

// [a-z0-9_] with the regex's i flag.
bool isIdChar(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
}

size_t lastSeparator(std::string_view path, path::Style style) {
    return style == path::Style::Windows ? path.find_last_of("/\\") : path.rfind('/');
}

} // anonymous namespace

bool isSidecarFileName(std::string_view name) {
    if (name == kWholeDirectorySidecar) return true;
    // /^\.intake\.[a-z0-9_]+\.json$/i
    const size_t fixed = kSidecarPrefix.size() + kSidecarSuffix.size();
    if (name.size() <= fixed) return false;
    if (!equalsIgnoringAsciiCase(name.substr(0, kSidecarPrefix.size()), kSidecarPrefix)) return false;
    if (!equalsIgnoringAsciiCase(name.substr(name.size() - kSidecarSuffix.size()), kSidecarSuffix)) return false;
    const std::string_view id = name.substr(kSidecarPrefix.size(), name.size() - fixed);
    for (char c : id) {
        if (!isIdChar(c)) return false;
    }
    return !id.empty();
}

std::string_view pathFileName(std::string_view path, path::Style style) {
    const size_t slash = lastSeparator(path, style);
    return slash == std::string_view::npos ? path : path.substr(slash + 1);
}

bool sidecarEventDirectory(std::string_view path, std::string &directory, path::Style style) {
    directory.clear();
    const size_t slash = lastSeparator(path, style);
    if (slash == std::string_view::npos) return false;
    if (!isSidecarFileName(path.substr(slash + 1))) return false;
    const bool driveRoot = style == path::Style::Windows && slash == 2 && path[1] == ':';
    directory.assign(path.substr(0, slash == 0 || driveRoot ? slash + 1 : slash));
    return true;
}

bool WatchBatchBuilder::addPath(std::string_view path) {
    std::string directory;
    if (!sidecarEventDirectory(path, directory, style_)) return false;
    batch_.sidecarEvents++;
    if (seen_.insert(directory).second) batch_.directories.push_back(std::move(directory));
    return true;
}

bool WatchBatchBuilder::addDirectory(std::string_view path) {
    if (!path::isAbsolute(path, style_)) return false;
    // "/a/b/" and "/a/b" are one folder.
    std::string directory;
    if (style_ == path::Style::Windows) {
        directory = path::normalize(path, style_);
    } else {
        while (path.size() > 1 && path.back() == '/') path.remove_suffix(1);
        directory = path;
    }
    batch_.directoryEvents++;
    if (seen_.insert(directory).second) batch_.directories.push_back(std::move(directory));
    return true;
}

WatchBatch WatchBatchBuilder::take() {
    WatchBatch out = std::move(batch_);
    batch_ = WatchBatch();
    seen_.clear();
    return out;
}

JL_COMPONENT_END
