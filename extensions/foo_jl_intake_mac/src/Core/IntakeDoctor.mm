//
//  IntakeDoctor.mm
//  foo_jl_intake
//
//  See IntakeDoctor.h.
//

#include "IntakeDoctor.h"

#include "IntakeJsonNS.h"

#include <algorithm>

namespace intake JL_HIDDEN {

namespace {

std::string str(NSString *s) {
    const char *bytes = s.UTF8String;
    return bytes ? std::string(bytes) : std::string();
}

bool isBool(id value) {
    return [value isKindOfClass:[NSNumber class]] && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

// A member that must be a string.
bool getString(NSDictionary *dict, NSString *key, const std::string &at, std::string &out, std::string &why) {
    id value = dict[key];
    if (![value isKindOfClass:[NSString class]]) {
        why = "doctor data: " + at + str(key) + " is not a string";
        return false;
    }
    out = str(value);
    return true;
}

// A member that must be a string or null (absent counts as null).
bool getStringOrNull(NSDictionary *dict, NSString *key, const std::string &at, std::optional<std::string> &out,
                     std::string &why) {
    id value = dict[key];
    if (value == nil || value == [NSNull null]) {
        out.reset();
        return true;
    }
    if (![value isKindOfClass:[NSString class]]) {
        why = "doctor data: " + at + str(key) + " is not a string or null";
        return false;
    }
    out = str(value);
    return true;
}

NSDictionary *getObject(NSDictionary *dict, NSString *key, std::string &why) {
    id value = dict[key];
    if (![value isKindOfClass:[NSDictionary class]]) {
        why = "doctor data: " + str(key) + " is not an object";
        return nil;
    }
    return value;
}

const std::vector<std::string> &knownTools() {
    static const std::vector<std::string> tools = {"flac", "metaflac", "7z", "unar"};
    return tools;
}

DoctorFinding finding(std::string key, DoctorState state, std::string title, std::string detail) {
    DoctorFinding f;
    f.key = std::move(key);
    f.state = state;
    f.title = std::move(title);
    f.detail = std::move(detail);
    return f;
}

DoctorFinding pythonFinding(const DoctorPython &p) {
    if (p.version) return finding("python", DoctorState::Found, "Python", "Python " + *p.version + ": " + p.path);
    const std::string error = p.error.value_or("");
    if (error == "not_found") {
        return finding("python", DoctorState::Missing, "Python",
                       "Python not found. Install beets with Homebrew: brew install beets");
    }
    if (error == "placeholder") {
        return finding("python", DoctorState::Missing, "Python",
                       "Only macOS's placeholder Python (" + p.path + "). Install beets: brew install beets");
    }
    if (error == "failed") return finding("python", DoctorState::Problem, "Python", "Python at " + p.path + " did not run.");
    if (error == "timeout") {
        return finding("python", DoctorState::Problem, "Python", "Python at " + p.path + " did not answer in time.");
    }
    // A later value, or no version with no error.
    return finding("python", DoctorState::Problem, "Python",
                   "Python: " + (error.empty() ? std::string("no version") : error) + " (" + p.path + ")");
}

DoctorFinding toolFinding(const std::string &name, const std::optional<std::string> &path) {
    const std::string key = "tools." + name;
    std::string title = name == "7z" ? std::string("7-Zip") : name;
    if (path) return finding(key, DoctorState::Found, title, title + ": " + *path);
    std::string detail;
    if (name == "flac") {
        detail = "flac not found: FLAC files without a checksum cannot be checked. brew install flac";
    } else if (name == "metaflac") {
        detail = "metaflac not found: placed files get no provenance tags. brew install flac";
    } else if (name == "7z") {
        detail = "7-Zip not found: .7z archives and zips with non-ASCII names are not unpacked. brew install sevenzip";
    } else if (name == "unar") {
        detail = "unar not found: solid RAR archives are not unpacked. brew install unar";
    } else {
        detail = name + " not found.";
    }
    return finding(key, DoctorState::Missing, title, detail);
}

DoctorFinding tokenFinding(const DoctorData &d) {
    const std::string title = "Discogs token";
    if (d.discogsToken == "ok") return finding("discogs_token", DoctorState::Found, title, "Discogs token: found.");
    if (d.discogsToken == "missing") {
        return finding("discogs_token", DoctorState::Missing, title,
                       "No Discogs token: Discogs lookups are skipped. Put your token in " + d.discogsTokenFile +
                           ", readable only by you (chmod 600).");
    }
    if (d.discogsToken == "file_mode") {
        return finding("discogs_token", DoctorState::Problem, title,
                       "The Discogs token file " + d.discogsTokenFile +
                           " can be read by other users, so it is not used. Run chmod 600 on it.");
    }
    return finding("discogs_token", DoctorState::Problem, title, "Discogs token: " + d.discogsToken);
}

} // anonymous namespace

bool parseDoctorData(const Json &json, DoctorData &out, std::string &why) {
    const id data = foundationValue(json);
    @autoreleasepool {
        out = DoctorData();
        why.clear();
        if (![data isKindOfClass:[NSDictionary class]]) {
            why = "doctor data is not an object";
            return false;
        }
        NSDictionary *d = data;

        NSDictionary *python = getObject(d, @"python", why);
        if (!python) return false;
        if (!getString(python, @"path", "python.", out.python.path, why) ||
            !getString(python, @"source", "python.", out.python.source, why) ||
            !getStringOrNull(python, @"version", "python.", out.python.version, why) ||
            !getStringOrNull(python, @"error", "python.", out.python.error, why)) {
            return false;
        }
        if (!getStringOrNull(d, @"beets", "", out.beets, why) || !getStringOrNull(d, @"mutagen", "", out.mutagen, why)) {
            return false;
        }

        NSDictionary *scripts = getObject(d, @"scripts", why);
        if (!scripts) return false;
        if (!getStringOrNull(scripts, @"shim", "scripts.", out.shimScript, why) ||
            !getStringOrNull(scripts, @"tag_io", "scripts.", out.tagIoScript, why)) {
            return false;
        }

        id shimOverride = d[@"shim_override"];
        if (!isBool(shimOverride)) {
            why = "doctor data: shim_override is not a boolean";
            return false;
        }
        out.shimOverride = [shimOverride boolValue];

        NSDictionary *tools = getObject(d, @"tools", why);
        if (!tools) return false;
        std::vector<std::string> others;
        for (id key in tools) {
            if (![key isKindOfClass:[NSString class]]) continue;
            const std::string name = str(key);
            if (std::find(knownTools().begin(), knownTools().end(), name) == knownTools().end()) others.push_back(name);
        }
        std::sort(others.begin(), others.end());
        std::vector<std::string> names;
        for (const std::string &name : knownTools()) {
            if (tools[@(name.c_str())] != nil) names.push_back(name);
        }
        names.insert(names.end(), others.begin(), others.end());
        for (const std::string &name : names) {
            std::optional<std::string> path;
            if (!getStringOrNull(tools, @(name.c_str()), "tools.", path, why)) return false;
            out.tools.emplace_back(name, path);
        }

        if (!getString(d, @"discogs_token", "", out.discogsToken, why) ||
            !getString(d, @"discogs_token_file", "", out.discogsTokenFile, why)) {
            return false;
        }
        return true;
    }
}

std::vector<DoctorFinding> doctorFindings(const DoctorData &data, bool overrideCli) {
    std::vector<DoctorFinding> out;
    out.push_back(pythonFinding(data.python));
    if (data.beets) {
        out.push_back(finding("beets", DoctorState::Found, "beets", "beets " + *data.beets));
    } else {
        out.push_back(finding("beets", DoctorState::Missing, "beets",
                              "beets not found: Intake cannot identify albums with beets. brew install beets"));
    }
    if (data.mutagen) {
        out.push_back(finding("mutagen", DoctorState::Found, "mutagen", "mutagen " + *data.mutagen));
    } else {
        out.push_back(finding("mutagen", DoctorState::Missing, "mutagen",
                              "mutagen not found: tag writes fail. It comes with beets: brew install beets"));
    }
    const std::string remedy = overrideCli ? "Check your CLI's checkout." : "Reinstall Intake.";
    if (!data.shimScript) {
        out.push_back(finding("scripts.shim", DoctorState::Problem, "beets_identify.py",
                              "Part of the CLI is missing: beets_identify.py. " + remedy));
    }
    if (!data.tagIoScript) {
        out.push_back(finding("scripts.tag_io", DoctorState::Problem, "tag_io.py",
                              "Part of the CLI is missing: tag_io.py. " + remedy));
    }
    if (data.shimOverride) {
        out.push_back(finding("shim_override", DoctorState::Info, "INTAKE_BEETS_SHIM",
                              "INTAKE_BEETS_SHIM is set; the CLI uses that script for beets."));
    }
    for (const auto &[name, path] : data.tools) out.push_back(toolFinding(name, path));
    out.push_back(tokenFinding(data));
    return out;
}

std::vector<DoctorFinding> doctorProblems(const std::vector<DoctorFinding> &findings) {
    std::vector<DoctorFinding> out;
    for (const DoctorFinding &f : findings) {
        if (f.state == DoctorState::Missing || f.state == DoctorState::Problem) out.push_back(f);
    }
    return out;
}

std::string doctorSummaryLine(const std::vector<DoctorFinding> &findings) {
    const std::vector<DoctorFinding> problems = doctorProblems(findings);
    if (problems.empty()) return "All found.";
    std::string line = std::to_string(problems.size()) + " missing: ";
    for (size_t i = 0; i < problems.size(); i++) {
        if (i > 0) line += ", ";
        line += problems[i].title;
    }
    return line + ".";
}

const char *doctorStateWord(DoctorState state) {
    switch (state) {
        case DoctorState::Found: return "Found";
        case DoctorState::Missing: return "Missing";
        case DoctorState::Problem: return "Problem";
        case DoctorState::Info: return "Info";
    }
    return "Found";
}

std::string doctorFailedCardText(const std::string &error) {
    return "Could not be checked: " + error + ".";
}

std::string doctorFailedSheetText(const std::string &error) {
    return "The requirements could not be checked: " + error + ".";
}

} // namespace intake
