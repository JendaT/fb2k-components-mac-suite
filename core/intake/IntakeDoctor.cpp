//
//  IntakeDoctor.cpp
//  foo_jl_intake
//
//  See IntakeDoctor.h.
//

#include "intake/IntakeDoctor.h"

#include "intake/IntakeJson.h"

#include <algorithm>
#include <array>

JL_COMPONENT_BEGIN(intake)

namespace {

// A member that must be a string.
bool getString(const Json &object, const char *key, const std::string &at, std::string &out, std::string &why) {
    const std::string *value = stringOf(object.find(key));
    if (!value) {
        why = "doctor data: " + at + key + " is not a string";
        return false;
    }
    out = untilNul(*value);
    return true;
}

// A member that must be a string or null (absent counts as null).
bool getStringOrNull(const Json &object, const std::string &key, const std::string &at,
                     std::optional<std::string> &out, std::string &why) {
    out.reset();
    const Json *value = object.find(key);
    if (!value || value->isNull()) return true;
    if (!value->asString()) {
        why = "doctor data: " + at + key + " is not a string or null";
        return false;
    }
    out = untilNul(*value->asString());
    return true;
}

const Json *getObject(const Json &object, const char *key, std::string &why) {
    const Json *value = object.find(key);
    if (!value || !value->asObject()) {
        why = std::string("doctor data: ") + key + " is not an object";
        return nullptr;
    }
    return value;
}

// Needs no destructor: the report is read on a worker, which exit() doesn't wait for.
constexpr std::array<std::string_view, 4> kKnownTools = {"flac", "metaflac", "7z", "unar"};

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

bool parseDoctorData(const Json &data, DoctorData &out, std::string &why) {
    out = DoctorData();
    why.clear();
    if (!data.asObject()) {
        why = "doctor data is not an object";
        return false;
    }

    const Json *python = getObject(data, "python", why);
    if (!python) return false;
    if (!getString(*python, "path", "python.", out.python.path, why) ||
        !getString(*python, "source", "python.", out.python.source, why) ||
        !getStringOrNull(*python, "version", "python.", out.python.version, why) ||
        !getStringOrNull(*python, "error", "python.", out.python.error, why)) {
        return false;
    }
    if (!getStringOrNull(data, "beets", "", out.beets, why) || !getStringOrNull(data, "mutagen", "", out.mutagen, why)) {
        return false;
    }

    const Json *scripts = getObject(data, "scripts", why);
    if (!scripts) return false;
    if (!getStringOrNull(*scripts, "shim", "scripts.", out.shimScript, why) ||
        !getStringOrNull(*scripts, "tag_io", "scripts.", out.tagIoScript, why)) {
        return false;
    }

    const Json *shimOverride = data.find("shim_override");
    if (!shimOverride || !shimOverride->asBool()) {
        why = "doctor data: shim_override is not a boolean";
        return false;
    }
    out.shimOverride = *shimOverride->asBool();

    const Json *tools = getObject(data, "tools", why);
    if (!tools) return false;
    std::vector<std::string> names;
    for (const std::string_view name : kKnownTools) {
        if (tools->find(name)) names.emplace_back(name);
    }
    std::vector<std::string> others;
    for (const Json::Member &tool : *tools->asObject()) {
        std::string name = untilNul(tool.key);
        if (std::find(kKnownTools.begin(), kKnownTools.end(), name) == kKnownTools.end()) {
            others.push_back(std::move(name));
        }
    }
    std::sort(others.begin(), others.end());
    names.insert(names.end(), others.begin(), others.end());
    for (const std::string &name : names) {
        std::optional<std::string> path;
        if (!getStringOrNull(*tools, name, "tools.", path, why)) return false;
        out.tools.emplace_back(name, path);
    }

    return getString(data, "discogs_token", "", out.discogsToken, why) &&
           getString(data, "discogs_token_file", "", out.discogsTokenFile, why);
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

JL_COMPONENT_END
