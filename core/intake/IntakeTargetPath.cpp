//
//  IntakeTargetPath.cpp
//  foo_jl_intake
//

#include "intake/IntakeTargetPath.h"

#include <vector>

#include "common/Text.h"
#include "intake/IntakePath.h"

JL_COMPONENT_BEGIN(intake)

namespace {

bool hasNonAscii(std::string_view s) {
    for (unsigned char c : s) {
        if (c >= 0x80) return true;
    }
    return false;
}

bool isTrimmed(char c) {
    // JS \s for the ASCII range, plus '.', as sanitizeComponent trims them.
    return c == ' ' || c == '\t' || c == '\n' || c == '\v' || c == '\f' || c == '\r' || c == '.';
}

} // anonymous namespace

std::string nfcText(std::string_view text) {
    if (!hasNonAscii(text)) return std::string(text);
    // A byte order mark at the start goes, as it always has.
    if (text.starts_with("\uFEFF") && text::isValidUtf8(text)) text.remove_prefix(3);
    return composedOrSame(text);
}

std::string sanitizedPathComponent(std::string_view name) {
    std::string out;
    out.reserve(name.size());
    for (char c : name) {
        const unsigned char u = static_cast<unsigned char>(c);
        if (c == '/' || c == '\\' || c == ':') {
            out += '-';
        } else if (u < 0x20) {
            continue;
        } else {
            out += c;
        }
    }
    size_t begin = 0;
    while (begin < out.size() && isTrimmed(out[begin])) begin++;
    size_t end = out.size();
    while (end > begin && isTrimmed(out[end - 1])) end--;
    return out.substr(begin, end - begin);
}

std::string displayTargetPath(std::string_view targetPath, std::string_view collection) {
    const std::string path = nfcText(targetPath);
    std::vector<std::string_view> parts;
    size_t pos = 0;
    while (pos <= path.size()) {
        size_t slash = path.find('/', pos);
        if (slash == std::string::npos) slash = path.size();
        if (slash > pos) parts.emplace_back(path.data() + pos, slash - pos);
        pos = slash + 1;
    }
    if (parts.empty()) return std::string();

    size_t start = parts.size() > 4 ? parts.size() - 4 : 0;
    const std::string want = nfcText(collection);
    if (!want.empty()) {
        const std::string sanitized = sanitizedPathComponent(want);
        for (size_t i = 0; i < parts.size(); i++) {
            if (parts[i] == want || (!sanitized.empty() && parts[i] == sanitized)) {
                start = i > 0 ? i - 1 : 0;
                break;
            }
        }
    }

    std::string out;
    for (size_t i = start; i < parts.size(); i++) {
        if (!out.empty()) out += '/';
        out.append(parts[i].data(), parts[i].size());
    }
    return out;
}

JL_COMPONENT_END
