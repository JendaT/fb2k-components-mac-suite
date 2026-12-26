//
//  IntakeSetupSpec.cpp
//  foo_jl_intake
//
//  See IntakeSetupSpec.h.
//

#include "intake/IntakeSetupSpec.h"

#include "common/Text.h"
#include "intake/IntakePath.h"
#include "intake/IntakeTargetPath.h"  // nfcText

#include <set>
#include <string_view>

JL_COMPONENT_BEGIN(intake)

namespace {

// JSON string body: `"`, `\` and control characters escaped, every other
// byte as it is (UTF-8 passes through, "/" is not escaped).
void appendJsonString(std::string &out, const std::string &value) {
    out += '"';
    for (unsigned char c : value) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            default:
                if (c < 0x20) {
                    out += c < 0x10 ? "\\u000" : "\\u001";
                    out += "0123456789abcdef"[c & 0xF];
                } else {
                    out += static_cast<char>(c);
                }
        }
    }
    out += '"';
}

// Unicode code points in UTF-8 text: every byte that is not a continuation.
size_t codePoints(const std::string &text) {
    size_t n = 0;
    for (unsigned char c : text) {
        if ((c & 0xC0) != 0x80) n++;
    }
    return n;
}

// "/" or a control character: C0, DEL, or C1 (U+0080-U+009F, UTF-8 C2 80-9F).
bool hasSlashOrControl(const std::string &name) {
    for (size_t i = 0; i < name.size(); i++) {
        const unsigned char c = static_cast<unsigned char>(name[i]);
        if (c == '/' || c < 0x20 || c == 0x7F) return true;
        if (c == 0xC2 && i + 1 < name.size()) {
            const unsigned char next = static_cast<unsigned char>(name[i + 1]);
            if (next >= 0x80 && next <= 0x9F) return true;
        }
    }
    return false;
}

// The NFC match key of a clean absolute path; "" when it is not one.
std::string matchKey(const std::string &path, path::Style style) {
    if (!isLexicallyCleanAbsolute(path, style)) return std::string();
    std::string key;
    return normalizePath(path, key, style) == PathStatus::Ok ? key : std::string();
}

bool cleanAbsolute(const std::string &path, path::Style style) {
    return !path.empty() && path.find('\0') == std::string::npos && isLexicallyCleanAbsolute(path, style);
}

const char *pathText(path::Style style) {
    return style == path::Style::Windows ? kSetupPathTextWindows : kSetupPathText;
}

// A whole drive or share (clean absolute).
bool isWholeVolume(const std::string &path, path::Style style) {
    return style == path::Style::Windows && path::parent(path, style) == path::normalize(path, style);
}

void add(std::vector<SetupProblem> &out, SetupField field, int row, std::string text) {
    SetupProblem p;
    p.field = field;
    p.row = row;
    p.text = std::move(text);
    out.push_back(std::move(p));
}

} // anonymous namespace

SetupSpec cleanedSetupSpec(const SetupSpec &spec, path::Style style) {
    SetupSpec out = spec;
    for (SetupIncome &income : out.income) income.path = cleanTypedPath(income.path, style);
    out.library = cleanTypedPath(out.library, style);
    out.hiresLibrary = cleanTypedPath(out.hiresLibrary, style);
    out.journalPath = cleanTypedPath(out.journalPath, style);
    return out;
}

std::string setupSpecJson(const SetupSpec &spec) {
    std::string out = "{\"income\":[";
    for (size_t i = 0; i < spec.income.size(); i++) {
        const SetupIncome &income = spec.income[i];
        if (i > 0) out += ',';
        out += "{\"name\":";
        appendJsonString(out, income.name);
        out += ",\"path\":";
        appendJsonString(out, income.path);
        out += ",\"source_type\":";
        appendJsonString(out, income.sourceType);
        out += '}';
    }
    out += "],\"library\":";
    appendJsonString(out, spec.library);
    out += ",\"hires_library\":";
    if (spec.hiresLibrary.empty()) {
        out += "null";
    } else {
        appendJsonString(out, spec.hiresLibrary);
    }
    out += ",\"journal_path\":";
    appendJsonString(out, spec.journalPath);
    out += '}';
    return out;
}

std::string defaultIncomeName(const std::string &path, path::Style style) {
    const std::string clean = cleanTypedPath(path, style);
    if (style == path::Style::Windows) {
        const size_t cut = clean.find_last_of("\\/:");
        return cut == std::string::npos ? clean : clean.substr(cut + 1);
    }
    const size_t slash = clean.rfind('/');
    return slash == std::string::npos ? clean : clean.substr(slash + 1);
}

std::string defaultJournalPath(const std::string &library, path::Style style) {
    const std::string lib = cleanTypedPath(library, style);
    if (!cleanAbsolute(lib, style) || isRootFolder(lib, style)) return std::string();
    const std::string parent = path::parent(lib, style);
    if (style == path::Style::Windows) {
        return path::join(isWholeVolume(lib, style) ? lib : parent, "music.meta\\intake-journal.ndjson", style);
    }
    const bool shareRoot = parent == "/" || text::equalsAsciiCase(parent, "/Volumes") ||
                           text::equalsAsciiCase(parent, "/System/Volumes/Data/Volumes");
    return (shareRoot ? lib : parent) + "/music.meta/intake-journal.ndjson";
}

std::string defaultRulesDir(const std::string &home, path::Style style) {
    std::string h = cleanTypedPath(home, style);
    if (h.empty()) return std::string();
    if (style == path::Style::Windows) return path::join(h, ".config\\intake\\rules", style);
    if (h == "/") return "/.config/intake/rules";
    return h + "/.config/intake/rules";
}

std::string cleanTypedPath(const std::string &text, path::Style style) {
    if (style == path::Style::Windows) {
        if (!path::isAbsolute(text, style)) return text;
        std::string out = pathOfKey(text, style);
        const bool wholeDrive = out.size() == path::root(out, style).size() && out[1] == ':';
        if (out.back() == '\\' && !wholeDrive) out.pop_back();
        return out;
    }
    if (text.size() > 1 && text.back() == '/') return text.substr(0, text.size() - 1);
    return text;
}

std::vector<std::string> setupTrees(const SetupSpec &spec, path::Style style) {
    std::vector<std::string> trees;
    const std::string library = cleanTypedPath(spec.library, style);
    const std::string hires = cleanTypedPath(spec.hiresLibrary, style);
    trees.push_back(library);
    if (!hires.empty() && hires != library) trees.push_back(hires);
    return trees;
}

std::string setupProblemLine(const SetupProblem &problem) {
    if (problem.field == SetupField::Income && problem.row >= 0) {
        return "Row " + std::to_string(problem.row + 1) + ": " + problem.text;
    }
    return problem.text;
}

std::vector<SetupProblem> lexicalSetupProblems(const SetupSpec &spec, const std::string &rulesDir,
                                               path::Style style) {
    std::vector<SetupProblem> out;
    const SetupSpec clean = cleanedSetupSpec(spec, style);

    // Income.
    if (clean.income.empty()) add(out, SetupField::Income, -1, kSetupNoIncomeText);
    std::set<std::string> names;
    for (size_t i = 0; i < clean.income.size(); i++) {
        const SetupIncome &income = clean.income[i];
        const int row = static_cast<int>(i);
        const std::string &name = income.name;
        std::string problem;
        if (name.empty()) {
            problem = kSetupNameEmptyText;
        } else if (codePoints(name) > 64) {
            problem = kSetupNameLongText;
        } else if (hasSlashOrControl(name)) {
            problem = kSetupNameCharsText;
        } else if (name[0] == '-') {
            problem = kSetupNameDashText;
        } else if (!names.insert(nfcText(name)).second) {
            problem = "Two folders are named \"" + name + "\".";
        } else if (!cleanAbsolute(income.path, style)) {
            problem = pathText(style);
        }
        if (!problem.empty()) add(out, SetupField::Income, row, problem);
    }

    // Library, hi-res library, journal.
    if (!cleanAbsolute(clean.library, style)) add(out, SetupField::Library, -1, pathText(style));
    if (!clean.hiresLibrary.empty() && !cleanAbsolute(clean.hiresLibrary, style)) {
        add(out, SetupField::HiresLibrary, -1, pathText(style));
    }
    if (!cleanAbsolute(clean.journalPath, style)) add(out, SetupField::Journal, -1, pathText(style));

    // The rules folder.
    const std::string rules = cleanTypedPath(rulesDir, style);
    if (!cleanAbsolute(rules, style) || isRootFolder(rules, style)) {
        add(out, SetupField::Rules, -1, pathText(style));
    } else {
        const std::string rulesKey = matchKey(rules, style);
        std::vector<std::string> folders;
        for (const SetupIncome &income : clean.income) folders.push_back(income.path);
        folders.push_back(clean.library);
        if (!clean.hiresLibrary.empty()) folders.push_back(clean.hiresLibrary);
        for (const std::string &folder : folders) {
            const std::string key = matchKey(folder, style);
            if (!key.empty() && !rulesKey.empty() && pathAtOrUnder(rulesKey, key, style)) {
                add(out, SetupField::Rules, -1, kSetupRulesInsideText);
                break;
            }
        }
    }
    return out;
}

std::vector<SetupProblem> lexicalTreeProblems(const std::vector<std::string> &trees,
                                              const std::vector<std::string> &incomeFolders,
                                              const std::string &rulesDir, path::Style style) {
    std::vector<SetupProblem> out;
    const std::string rulesKey = matchKey(cleanTypedPath(rulesDir, style), style);
    for (size_t i = 0; i < trees.size() && i < 2; i++) {
        const SetupField field = i == 0 ? SetupField::Library : SetupField::HiresLibrary;
        const std::string tree = cleanTypedPath(trees[i], style);
        if (i == 1 && tree.empty()) continue;  // same as library
        if (!cleanAbsolute(tree, style) || isRootFolder(tree, style)) {
            add(out, field, -1, pathText(style));
            continue;
        }
        const std::string treeKey = matchKey(tree, style);
        bool holdsIncome = false;
        for (const std::string &income : incomeFolders) {
            const std::string incomeKey = matchKey(income, style);
            if (!incomeKey.empty() && pathAtOrUnder(incomeKey, treeKey, style)) {
                holdsIncome = true;
                break;
            }
        }
        if (holdsIncome) {
            add(out, field, -1, kSetupTreeIncomeText);
        } else if (!rulesKey.empty() && pathAtOrUnder(rulesKey, treeKey, style)) {
            add(out, field, -1,
                "The rules folder " + cleanTypedPath(rulesDir, style) + " is inside this library folder. Move the rules first.");
        }
    }
    return out;
}

std::vector<SetupProblem> problemsFor(const std::vector<SetupProblem> &problems, SetupField field) {
    std::vector<SetupProblem> out;
    for (const SetupProblem &p : problems) {
        if (p.field == field) out.push_back(p);
    }
    return out;
}

std::string unmountedVolumeOf(const std::string &path, const std::vector<MountEntry> &mounts, path::Style style) {
    if (style == path::Style::Windows) return std::string();
    // The component after the volumes folder, in either spelling.
    std::string name;
    for (const std::string_view root : {"/Volumes", "/System/Volumes/Data/Volumes"}) {
        const size_t n = root.size();
        if (path.size() <= n + 1 || path[n] != '/' || !text::equalsAsciiCase(path.substr(0, n), root)) continue;
        const size_t end = path.find('/', n + 1);
        name = path.substr(n + 1, end == std::string::npos ? std::string::npos : end - n - 1);
        break;
    }
    if (name.empty()) return std::string();
    const std::string volume = "/Volumes/" + name;
    for (const MountEntry &m : mounts) {
        if (m.mountPoint == volume) return std::string();
    }
    return name;
}

DiskFact diskFactFor(const std::string &path, const std::vector<MountEntry> &mounts,
                     const std::function<DiskKind(const std::string &)> &kindOf, path::Style style) {
    DiskFact fact;
    fact.unmountedVolume = unmountedVolumeOf(path, mounts, style);
    if (fact.unmountedVolume.empty()) fact.kind = kindOf(path);
    return fact;
}

std::string diskProblemText(SetupField field, const DiskFact &fact) {
    if (!fact.unmountedVolume.empty()) return "The volume " + fact.unmountedVolume + " is not mounted.";
    switch (field) {
        case SetupField::Income:
        case SetupField::Library:
        case SetupField::HiresLibrary:
            return fact.kind == DiskKind::Folder ? std::string() : std::string("Not found, or not a folder.");
        case SetupField::Journal:
            return fact.kind == DiskKind::Folder ? std::string("This is a folder; the journal is a file.") : std::string();
        case SetupField::Rules: break;
    }
    return std::string();
}

bool isTopLevelNameSkipped(const std::string &name) {
    return name.empty() || name[0] == '.' || name == "@eaDir" || name == "#recycle" || name == "#snapshot";
}

std::string setupSpecFileName(std::int64_t pid, std::uint64_t serial) {
    return "setupspec-" + std::to_string(pid) + "-" + std::to_string(serial) + ".json";
}

std::int64_t setupSpecFilePid(const std::string &name) {
    if (!isSetupSpecFileName(name)) return 0;
    const size_t start = std::string_view("setupspec-").size();
    const size_t dash = name.find('-', start);
    const std::string digits = name.substr(start, dash - start);
    if (digits.size() > 10) return 0;
    const long long pid = std::stoll(digits);
    return pid > 0 && pid <= INT32_MAX ? pid : 0;
}

bool isLeftoverSetupSpecFile(const std::string &name, std::int64_t ownPid,
                             const std::function<bool(std::int64_t)> &isAlive) {
    const std::int64_t owner = setupSpecFilePid(name);
    return owner > 0 && owner != ownPid && !isAlive(owner);
}

JL_COMPONENT_END
