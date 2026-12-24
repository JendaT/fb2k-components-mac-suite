//
//  IntakeSetupSpec.mm
//  foo_jl_intake
//
//  See IntakeSetupSpec.h.
//

#include "IntakeSetupSpec.h"

#include "intake/IntakePath.h"

#import <Foundation/Foundation.h>

#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <climits>
#include <cstring>
#include <algorithm>
#include <set>

namespace intake JL_HIDDEN {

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
                    char buf[8];
                    snprintf(buf, sizeof buf, "\\u%04x", c);
                    out += buf;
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

std::string nfc(const std::string &text) {
    @autoreleasepool {
        NSString *s = [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding];
        if (s == nil) return text;  // not UTF-8: compared as bytes
        const char *bytes = s.precomposedStringWithCanonicalMapping.UTF8String;
        return bytes ? std::string(bytes) : text;
    }
}

// The NFC match key of a clean absolute path; "" when it is not one.
std::string matchKey(const std::string &path) {
    if (!isLexicallyCleanAbsolute(path)) return std::string();
    std::string key;
    return normalizePath(path, key) == PathStatus::Ok ? key : std::string();
}

bool cleanAbsolute(const std::string &path) {
    return !path.empty() && path.find('\0') == std::string::npos && isLexicallyCleanAbsolute(path);
}

std::string parentOf(const std::string &path) {
    const size_t slash = path.rfind('/');
    if (slash == std::string::npos) return std::string();
    return slash == 0 ? std::string("/") : path.substr(0, slash);
}

bool equalsIgnoringAsciiCase(const std::string &a, const char *b) {
    const size_t n = strlen(b);
    if (a.size() != n) return false;
    for (size_t i = 0; i < n; i++) {
        char x = a[i], y = b[i];
        if (x >= 'A' && x <= 'Z') x = static_cast<char>(x - 'A' + 'a');
        if (y >= 'A' && y <= 'Z') y = static_cast<char>(y - 'A' + 'a');
        if (x != y) return false;
    }
    return true;
}

void add(std::vector<SetupProblem> &out, SetupField field, int row, std::string text) {
    SetupProblem p;
    p.field = field;
    p.row = row;
    p.text = std::move(text);
    out.push_back(std::move(p));
}

} // anonymous namespace

SetupSpec cleanedSetupSpec(const SetupSpec &spec) {
    SetupSpec out = spec;
    for (SetupIncome &income : out.income) income.path = cleanTypedPath(income.path);
    out.library = cleanTypedPath(out.library);
    out.hiresLibrary = cleanTypedPath(out.hiresLibrary);
    out.journalPath = cleanTypedPath(out.journalPath);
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

std::string defaultIncomeName(const std::string &path) {
    const std::string clean = cleanTypedPath(path);
    const size_t slash = clean.rfind('/');
    return slash == std::string::npos ? clean : clean.substr(slash + 1);
}

std::string defaultJournalPath(const std::string &library) {
    const std::string lib = cleanTypedPath(library);
    if (!cleanAbsolute(lib) || lib == "/") return std::string();
    const std::string parent = parentOf(lib);
    const bool shareRoot = parent == "/" || equalsIgnoringAsciiCase(parent, "/Volumes") ||
                           equalsIgnoringAsciiCase(parent, "/System/Volumes/Data/Volumes");
    return (shareRoot ? lib : parent) + "/music.meta/intake-journal.ndjson";
}

std::string defaultRulesDir(const std::string &home) {
    std::string h = cleanTypedPath(home);
    if (h.empty()) return std::string();
    if (h == "/") return "/.config/intake/rules";
    return h + "/.config/intake/rules";
}

std::string cleanTypedPath(const std::string &text) {
    if (text.size() > 1 && text.back() == '/') return text.substr(0, text.size() - 1);
    return text;
}

std::vector<std::string> setupTrees(const SetupSpec &spec) {
    std::vector<std::string> trees;
    const std::string library = cleanTypedPath(spec.library);
    const std::string hires = cleanTypedPath(spec.hiresLibrary);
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

std::vector<SetupProblem> lexicalSetupProblems(const SetupSpec &spec, const std::string &rulesDir) {
    std::vector<SetupProblem> out;
    const SetupSpec clean = cleanedSetupSpec(spec);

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
        } else if (!names.insert(nfc(name)).second) {
            problem = "Two folders are named \"" + name + "\".";
        } else if (!cleanAbsolute(income.path)) {
            problem = kSetupPathText;
        }
        if (!problem.empty()) add(out, SetupField::Income, row, problem);
    }

    // Library, hi-res library, journal.
    if (!cleanAbsolute(clean.library)) add(out, SetupField::Library, -1, kSetupPathText);
    if (!clean.hiresLibrary.empty() && !cleanAbsolute(clean.hiresLibrary)) {
        add(out, SetupField::HiresLibrary, -1, kSetupPathText);
    }
    if (!cleanAbsolute(clean.journalPath)) add(out, SetupField::Journal, -1, kSetupPathText);

    // The rules folder.
    const std::string rules = cleanTypedPath(rulesDir);
    if (!cleanAbsolute(rules) || rules == "/") {
        add(out, SetupField::Rules, -1, kSetupPathText);
    } else {
        const std::string rulesKey = matchKey(rules);
        std::vector<std::string> folders;
        for (const SetupIncome &income : clean.income) folders.push_back(income.path);
        folders.push_back(clean.library);
        if (!clean.hiresLibrary.empty()) folders.push_back(clean.hiresLibrary);
        for (const std::string &folder : folders) {
            const std::string key = matchKey(folder);
            if (!key.empty() && !rulesKey.empty() && pathAtOrUnder(rulesKey, key)) {
                add(out, SetupField::Rules, -1, kSetupRulesInsideText);
                break;
            }
        }
    }
    return out;
}

std::vector<SetupProblem> lexicalTreeProblems(const std::vector<std::string> &trees,
                                              const std::vector<std::string> &incomeFolders,
                                              const std::string &rulesDir) {
    std::vector<SetupProblem> out;
    const std::string rulesKey = matchKey(cleanTypedPath(rulesDir));
    for (size_t i = 0; i < trees.size() && i < 2; i++) {
        const SetupField field = i == 0 ? SetupField::Library : SetupField::HiresLibrary;
        const std::string tree = cleanTypedPath(trees[i]);
        if (i == 1 && tree.empty()) continue;  // same as library
        if (!cleanAbsolute(tree) || tree == "/") {
            add(out, field, -1, kSetupPathText);
            continue;
        }
        const std::string treeKey = matchKey(tree);
        bool holdsIncome = false;
        for (const std::string &income : incomeFolders) {
            const std::string incomeKey = matchKey(income);
            if (!incomeKey.empty() && pathAtOrUnder(incomeKey, treeKey)) {
                holdsIncome = true;
                break;
            }
        }
        if (holdsIncome) {
            add(out, field, -1, kSetupTreeIncomeText);
        } else if (!rulesKey.empty() && pathAtOrUnder(rulesKey, treeKey)) {
            add(out, field, -1,
                "The rules folder " + cleanTypedPath(rulesDir) + " is inside this library folder. Move the rules first.");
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

std::string unmountedVolumeOf(const std::string &path, const std::vector<MountEntry> &mounts) {
    // The component after the volumes folder, in either spelling.
    std::string name;
    for (const char *root : {"/Volumes", "/System/Volumes/Data/Volumes"}) {
        const size_t n = strlen(root);
        if (path.size() <= n + 1 || path[n] != '/' || !equalsIgnoringAsciiCase(path.substr(0, n), root)) continue;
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

DiskFact diskFactFor(const std::string &path, const std::vector<MountEntry> &mounts) {
    DiskFact fact;
    fact.unmountedVolume = unmountedVolumeOf(path, mounts);
    if (!fact.unmountedVolume.empty()) return fact;
    struct stat st;
    if (stat(path.c_str(), &st) == 0) {
        fact.kind = S_ISDIR(st.st_mode) ? DiskKind::Folder : DiskKind::Other;
    } else {
        fact.kind = errno == ENOENT || errno == ENOTDIR ? DiskKind::Missing : DiskKind::Other;
    }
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

TopLevelListing listTopLevelFolders(const std::string &root) {
    TopLevelListing listing;
    DIR *d = opendir(root.c_str());
    if (!d) {
        listing.error = strerror(errno);
        return listing;
    }
    listing.ok = true;
    while (struct dirent *entry = readdir(d)) {
        const std::string name = entry->d_name;
        if (name.empty() || name[0] == '.' || name == "@eaDir" || name == "#recycle" || name == "#snapshot") continue;
        bool folder = entry->d_type == DT_DIR;
        if (entry->d_type == DT_UNKNOWN) {
            struct stat st;
            folder = lstat((root + "/" + name).c_str(), &st) == 0 && S_ISDIR(st.st_mode);
        }
        if (folder) listing.names.push_back(name);
    }
    closedir(d);
    std::sort(listing.names.begin(), listing.names.end());
    return listing;
}

std::string setupSpecFileName(pid_t pid, uint64_t serial) {
    return "setupspec-" + std::to_string(static_cast<long long>(pid)) + "-" + std::to_string(serial) + ".json";
}

pid_t setupSpecFilePid(const std::string &name) {
    if (!isSetupSpecFileName(name)) return 0;
    const size_t start = strlen("setupspec-");
    const size_t dash = name.find('-', start);
    const std::string digits = name.substr(start, dash - start);
    if (digits.size() > 10) return 0;
    const long long pid = std::stoll(digits);
    return pid > 0 && pid <= INT32_MAX ? static_cast<pid_t>(pid) : 0;
}

bool writeSetupSpecFile(const std::string &dir, const std::string &name, const std::string &json,
                        std::string &error) {
    if (dir.empty() || dir[0] != '/') {
        error = "no output folder for the setup file";
        return false;
    }
    if (!isSetupSpecFileName(name)) {
        error = "not a setup file name: " + name;
        return false;
    }
    if (mkdir(dir.c_str(), 0700) != 0 && errno != EEXIST) {
        error = "cannot create " + dir + ": " + strerror(errno);
        return false;
    }
    const std::string path = dir + "/" + name;
    const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) {
        error = "cannot create " + path + ": " + strerror(errno);
        return false;
    }
    size_t written = 0;
    while (written < json.size()) {
        const ssize_t n = write(fd, json.data() + written, json.size() - written);
        if (n < 0) {
            if (errno == EINTR) continue;
            error = "cannot write " + path + ": " + strerror(errno);
            close(fd);
            unlink(path.c_str());
            return false;
        }
        written += static_cast<size_t>(n);
    }
    if (close(fd) != 0) {
        error = "cannot write " + path + ": " + strerror(errno);
        unlink(path.c_str());
        return false;
    }
    return true;
}

bool removeSetupSpecFile(const std::string &dir, const std::string &name) {
    if (dir.empty() || !isSetupSpecFileName(name)) return false;
    return unlink((dir + "/" + name).c_str()) == 0;
}

size_t sweepSetupSpecFiles(const std::string &dir) {
    if (dir.empty()) return 0;
    DIR *d = opendir(dir.c_str());
    if (!d) return 0;
    const pid_t self = getpid();
    size_t removed = 0;
    while (struct dirent *entry = readdir(d)) {
        const pid_t owner = setupSpecFilePid(entry->d_name);
        if (owner <= 0 || owner == self) continue;
        if (::kill(owner, 0) == 0 || errno != ESRCH) continue;  // alive (EPERM: someone else's)
        const std::string path = dir + "/" + entry->d_name;
        struct stat st;
        if (lstat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode) && unlink(path.c_str()) == 0) removed++;
    }
    closedir(d);
    return removed;
}

} // namespace intake
