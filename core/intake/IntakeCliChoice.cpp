//
//  IntakeCliChoice.cpp
//  foo_jl_intake
//

#include "intake/IntakeCliChoice.h"

JL_COMPONENT_BEGIN(intake)

std::string bundledCliVersion(std::string_view text) {
    static_assert(kBundledVersionBytes == 41, "one more than the longest version, so a longer one shows");
    text = text.substr(0, kBundledVersionBytes);
    const std::string_view line = text.substr(0, text.find('\n'));
    for (const char c : line) {
        if (c <= ' ' || c > '~') return std::string();
    }
    return line.size() < kBundledVersionBytes ? std::string(line) : std::string();
}

CliChoice chooseCli(const std::string &cliPath, bool useBundled, const std::string &bundledPath,
                    const std::function<PathCheck(const std::string &path)> &checkBundled) {
    CliChoice out;
    if (!cliPath.empty()) {
        out.path = cliPath;
        out.source = CliSource::Override;
        return out;
    }
    if (!useBundled) {
        out.reason = kNotSetUpText;
        return out;
    }
    const PathCheck check = checkBundled(bundledPath);
    if (check != PathCheck::Ok) {
        out.reason = std::string("The bundled CLI cannot run (") +
                     pathCheckText(check == PathCheck::Empty ? PathCheck::Missing : check) +
                     "): reinstall Intake, or set your own CLI under \"" + kOwnCliTitle + "\"";
        return out;
    }
    out.path = bundledPath;
    out.source = CliSource::Bundled;
    return out;
}

std::string bundledFailureText(const ProcessResult &result,
                               const std::function<BundledFailure(const ProcessResult &)> &why) {
    if (result.cancelled || result.killedForTimeout || !why) return std::string();
    switch (why(result)) {
        case BundledFailure::None: break;
        case BundledFailure::WrongProcessor:
            return std::string("The bundled CLI needs an Apple silicon Mac; set your own CLI under \"") + kOwnCliTitle +
                   "\"";
        case BundledFailure::Quarantined:
            return "macOS blocked the bundled CLI (quarantine); allow it in System Settings › Privacy & Security, then "
                   "click Reload now";
    }
    return std::string();
}

JL_COMPONENT_END
