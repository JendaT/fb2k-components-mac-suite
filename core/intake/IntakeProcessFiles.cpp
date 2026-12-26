//
//  IntakeProcessFiles.cpp
//  foo_jl_intake
//

#include "intake/IntakeProcessFiles.h"

JL_COMPONENT_BEGIN(intake)

namespace {

constexpr std::string_view kPrefix = "intake-";

// Reads a run of 1 to 18 decimal digits at the start of `s` and drops it.
bool readDigits(std::string_view &s, std::int64_t &value) {
    size_t n = 0;
    value = 0;
    for (; n < s.size() && s[n] >= '0' && s[n] <= '9'; n++) {
        if (n >= 18) return false;
        value = value * 10 + (s[n] - '0');
    }
    s.remove_prefix(n);
    return n > 0;
}

bool dropDash(std::string_view &s) {
    if (!s.starts_with('-')) return false;
    s.remove_prefix(1);
    return true;
}

// One name in a folder: no separator, not "." or "..", no NUL, not empty; on
// Windows no ':' either, which names a drive or a stream.
bool isPlainFileName(const std::string &name, path::Style style) {
    const std::string_view refused =
        style == path::Style::Windows ? std::string_view("/\\:\0", 4) : std::string_view("/\0", 2);
    return !name.empty() && name != "." && name != ".." && name.find_first_of(refused) == std::string::npos;
}

} // anonymous namespace

bool outputFileNames(const ProcessSpec &spec, std::int64_t pid, std::uint64_t seq, std::int64_t ms, OutputFileNames &out,
                     path::Style style) {
    const bool outNamed = !spec.stdoutFileName.empty();
    const bool errNamed = !spec.stderrToDevNull && !spec.stderrFileName.empty();
    if ((outNamed && !isPlainFileName(spec.stdoutFileName, style)) ||
        (errNamed && !isPlainFileName(spec.stderrFileName, style)) ||
        (outNamed && errNamed && spec.stdoutFileName == spec.stderrFileName)) {
        return false;
    }
    const std::string base =
        std::string(kPrefix) + std::to_string(pid) + "-" + std::to_string(seq) + "-" + std::to_string(ms);
    out.out = outNamed ? spec.stdoutFileName : base + ".out";
    out.err = spec.stderrToDevNull ? std::string() : errNamed ? spec.stderrFileName : base + ".err";
    return true;
}

std::int64_t outputFileOwner(std::string_view name) {
    if (!name.starts_with(kPrefix)) return 0;
    name.remove_prefix(kPrefix.size());
    std::int64_t pid = 0, seq = 0, ms = 0;
    if (!readDigits(name, pid) || !dropDash(name) || !readDigits(name, seq) || !dropDash(name) || !readDigits(name, ms)) {
        return 0;
    }
    if (name != ".out" && name != ".err") return 0;
    return pid > 0 && pid <= INT32_MAX ? pid : 0;
}

JL_COMPONENT_END
