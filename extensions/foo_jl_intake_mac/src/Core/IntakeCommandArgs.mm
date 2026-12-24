//
//  IntakeCommandArgs.mm
//  foo_jl_intake
//

#include "IntakeCommandArgs.h"

#include "IntakeSemver.h"

#include <algorithm>
#include <unordered_set>

extern char **environ;

namespace intake JL_HIDDEN {

namespace {

const char *const kStandardPath[] = {
    "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
};

bool hasNul(const std::string &s) {
    return s.find('\0') != std::string::npos;
}

// Removes every NAME=... entry, then appends NAME=value.
void setEnv(std::vector<std::string> &env, std::string_view name, const std::string &value) {
    std::vector<std::string> kept;
    kept.reserve(env.size() + 1);
    for (std::string &entry : env) {
        bool match = entry.size() > name.size() && entry.compare(0, name.size(), name) == 0 &&
                     entry[name.size()] == '=';
        if (!match) kept.push_back(std::move(entry));
    }
    kept.push_back(std::string(name) + "=" + value);
    env = std::move(kept);
}

std::string dirName(const std::string &path) {
    size_t slash = path.rfind('/');
    if (slash == std::string::npos) return ".";
    if (slash == 0) return "/";
    return path.substr(0, slash);
}

std::string buildPath(const std::string &bunDir, const std::optional<std::string> &inherited) {
    std::vector<std::string> parts;
    std::unordered_set<std::string> seen;
    auto add = [&](const std::string &dir) {
        if (dir.empty() || seen.count(dir)) return;
        seen.insert(dir);
        parts.push_back(dir);
    };
    if (!bunDir.empty()) add(bunDir);
    for (const char *dir : kStandardPath) add(dir);
    if (inherited) {
        size_t start = 0;
        while (start <= inherited->size()) {
            size_t colon = inherited->find(':', start);
            if (colon == std::string::npos) colon = inherited->size();
            add(inherited->substr(start, colon - start));
            start = colon + 1;
        }
    }
    std::string path;
    for (const std::string &dir : parts) {
        if (!path.empty()) path += ':';
        path += dir;
    }
    return path;
}

CliInvocation refused(std::string message) {
    CliInvocation inv;
    inv.status = BuildStatus::Refused;
    inv.message = std::move(message);
    return inv;
}

bool isTagCommand(CliCommand cmd) {
    return cmd == CliCommand::Tags || cmd == CliCommand::TagApply;
}

bool hasTagOptions(const CliRequest &r) {
    return !r.releaseDir.empty() || !r.incomeFolders.empty() || r.offline || !r.mbRelease.empty() ||
           !r.discogsRelease.empty() || r.tagForm != TagApplyForm::Choices || !r.choicesFile.empty() ||
           r.rememberArtist || !r.filesFrom.empty() || !r.undoId.empty();
}

// Tags and TagApply (see the header): one release, its rules, one form.
std::string checkTagRequest(const CliRequest &request) {
    const CliCommand cmd = request.command;
    const std::string name = cliCommandName(cmd);
    if (!request.income.empty() || !request.incomePath.empty()) return name + " takes no income";
    if (!request.collection.empty()) return name + " takes no collection";
    if (!request.reason.empty()) return name + " takes no reason";
    if (!request.filters.empty()) return name + " takes no filters";

    // Exactly one release.
    const bool byDir = !request.releaseDir.empty();
    if (byDir && !request.ids.empty()) return name + ": a release dir or an id, not both";
    if (!byDir && request.ids.empty()) return "refusing " + name + " with no release";
    if (request.ids.size() > 1) return name + ": one release at a time";
    if (!request.ids.empty() && !isSidecarId(request.ids[0])) {
        return name + ": not a sidecar id: " + request.ids[0];
    }
    if (byDir) {
        const std::string &dir = request.releaseDir;
        if (hasNul(dir)) return name + ": the release dir contains a NUL byte";
        if (!isLexicallyCleanAbsolute(dir)) return name + ": the release dir must be a clean absolute path: " + dir;
        if (dir == "/") return name + ": the root folder is not a release";
        for (const std::string &income : request.incomeFolders) {
            if (income.empty() || hasNul(income) || !isLexicallyCleanAbsolute(income)) {
                return name + ": not a clean absolute income folder: " + income;
            }
            if (pathAtOrUnder(dir, income)) return name + ": the release dir is in an income folder: " + dir;
        }
    } else if (!request.incomeFolders.empty()) {
        return name + ": income folders go with a release dir only";
    }

    if (!request.mbRelease.empty() && !isMbReleaseId(request.mbRelease)) {
        return name + ": --mb is not a MusicBrainz release id: " + request.mbRelease;
    }
    if (!request.discogsRelease.empty() && !isDiscogsReleaseId(request.discogsRelease)) {
        return name + ": --discogs is not a Discogs release id: " + request.discogsRelease;
    }

    if (cmd == CliCommand::Tags) {
        if (request.dryRun) return "tags has no --dry-run";
        if (request.tagForm != TagApplyForm::Choices || !request.choicesFile.empty() || request.rememberArtist ||
            !request.filesFrom.empty() || !request.undoId.empty()) {
            return "tags takes no tag-apply form";
        }
        return std::string();
    }

    // TagApply: the options of exactly one form.
    const TagApplyForm form = request.tagForm;
    const bool switches = !request.mbRelease.empty() || !request.discogsRelease.empty();
    if (form != TagApplyForm::Choices && (!request.choicesFile.empty() || request.rememberArtist)) {
        return "tag-apply: --choices and --remember-artist go with the choices form only";
    }
    if (form != TagApplyForm::AllBetter && (switches || !request.filesFrom.empty())) {
        return "tag-apply: --mb, --discogs and --files-from go with --all-better only";
    }
    if (form != TagApplyForm::Undo && !request.undoId.empty()) return "tag-apply: --undo id without the undo form";
    switch (form) {
        case TagApplyForm::Choices:
            if (request.choicesFile.empty()) return "tag-apply: the choices form needs a choices file";
            if (hasNul(request.choicesFile) || request.choicesFile[0] != '/') {
                return "tag-apply: the choices file must be an absolute path: " + request.choicesFile;
            }
            break;
        case TagApplyForm::AllBetter:
            // Pick all better only fills picks: a real --all-better would
            // write what the window never showed.
            if (!request.dryRun) return "refusing tag-apply --all-better without --dry-run";
            if (request.filesFrom != "income" && request.filesFrom != "library") {
                return "tag-apply: --files-from must be income or library";
            }
            break;
        case TagApplyForm::Undo:
            if (!isUndoId(request.undoId)) return "tag-apply: not an undo id: " + request.undoId;
            [[fallthrough]];
        case TagApplyForm::Clear:
        case TagApplyForm::Recover:
            if (request.dryRun) return "tag-apply: no dry run of --clear, --undo or --recover is built";
            break;
    }
    return std::string();
}

bool isSetupWriteCommand(CliCommand cmd) {
    return cmd == CliCommand::Init || cmd == CliCommand::Bootstrap;
}

// A folder init or bootstrap writes into, or a bootstrap tree: clean,
// absolute, not "/", no NUL byte. Empty when it is, else why not.
std::string setupFolderProblem(const std::string &dir, const char *what) {
    if (hasNul(dir)) return std::string(what) + " contains a NUL byte";
    if (!isLexicallyCleanAbsolute(dir) || dir == "/") {
        return std::string(what) + " must be a clean absolute path other than /: " + dir;
    }
    return std::string();
}

// Init and Bootstrap (see the header): no ids, their own options only.
std::string checkSetupRequest(const CliRequest &request) {
    const CliCommand cmd = request.command;
    const std::string name = cliCommandName(cmd);
    const std::string refuse = "refusing " + name + ": ";
    if (hasTagOptions(request)) return name + " takes no tag options";
    if (!request.income.empty() || !request.incomePath.empty()) return name + " takes no income";
    if (!request.collection.empty()) return name + " takes no collection";
    if (!request.reason.empty()) return name + " takes no reason";
    if (!request.filters.empty()) return name + " takes no filters";
    if (!request.ids.empty()) return refuse + "it takes no ids";

    std::string problem = setupFolderProblem(request.targetRulesDir, cmd == CliCommand::Init ? "--rules-dir" : "--out");
    if (!problem.empty()) return refuse + problem;

    if (cmd == CliCommand::Init) {
        if (!request.trees.empty() || !request.libraryRoots.empty()) return refuse + "it takes no trees";
        if (request.specDirectory.empty()) return refuse + "no spec directory";
        const std::string &spec = request.specFile;
        if (hasNul(spec) || !isLexicallyCleanAbsolute(spec) || spec == "/") {
            return refuse + "the spec file must be a clean absolute path: " + spec;
        }
        const size_t slash = spec.rfind('/');
        if (!isSetupSpecFileName(std::string_view(spec).substr(slash + 1))) {
            return refuse + "not a setup spec file name: " + spec;
        }
        const std::string folder = slash == 0 ? std::string("/") : spec.substr(0, slash);
        if (folder != request.specDirectory) return refuse + "the spec file is not in the spec directory: " + spec;
        return std::string();
    }

    // Bootstrap.
    if (request.dryRun) return refuse + "no dry run is built";
    if (!request.specFile.empty() || !request.specDirectory.empty()) return refuse + "it takes no spec file";
    if (request.trees.empty() || request.trees.size() > 2) return refuse + "it needs one or two trees";
    for (const std::string &tree : request.trees) {
        problem = setupFolderProblem(tree, "--tree");
        if (!problem.empty()) return refuse + problem;
        if (std::find(request.libraryRoots.begin(), request.libraryRoots.end(), tree) == request.libraryRoots.end()) {
            return refuse + "--tree is not a library folder: " + tree;
        }
    }
    if (request.trees.size() == 2 &&
        (pathAtOrUnder(request.trees[0], request.trees[1]) || pathAtOrUnder(request.trees[1], request.trees[0]))) {
        return refuse + "the trees are the same folder, or one is inside the other: " + request.trees[0] + ", " +
               request.trees[1];
    }
    return std::string();
}

// The request on its own: everything a caller could get wrong.
std::string checkRequest(const CliRequest &request) {
    const CliCommand cmd = request.command;
    const std::string name = cliCommandName(cmd);
    const bool mutating = isMutatingCommand(cmd);

    if (!isSetupWriteCommand(cmd) && hasSetupOptions(request)) return name + " takes no setup options";
    if (isSetupWriteCommand(cmd)) return checkSetupRequest(request);
    if (isTagCommand(cmd)) return checkTagRequest(request);
    if (hasTagOptions(request)) return name + " takes no tag options";

    // scan names one income folder instead of ids (see the invariant).
    if (cmd == CliCommand::Scan) {
        if (!request.ids.empty()) return "scan takes no ids";
        if (request.dryRun) return "scan: no dry run is built";
        if (request.income.empty()) return "refusing scan with no income: the CLI would need --all";
        if (hasNul(request.income)) return "scan: income name contains a NUL byte";
        if (!request.incomePath.empty() && (request.incomePath[0] != '/' || hasNul(request.incomePath))) {
            return "scan: the income path must be absolute: " + request.incomePath;
        }
        if (request.income[0] == '-' && request.incomePath.empty()) {
            return "scan: income " + request.income + " starts with '-' and needs its absolute path";
        }
    } else if (!request.income.empty() || !request.incomePath.empty()) {
        return name + " takes no income";
    }

    if (mutating && cmd != CliCommand::Scan && request.ids.empty()) {
        return "refusing " + name + " with no ids: the CLI would act on every root";
    }
    if (!mutating && !request.ids.empty()) return name + " takes no ids";
    for (const std::string &id : request.ids) {
        if (!isSidecarId(id)) return name + ": not a sidecar id: " + id;
    }
    if (request.dryRun && !mutating) return name + " has no --dry-run";

    if (cmd == CliCommand::Assign) {
        if (request.collection.empty()) return "assign needs a collection";
        if (hasNul(request.collection)) return "assign: collection contains a NUL byte";
    } else if (!request.collection.empty()) {
        return name + " takes no collection";
    }

    if (cmd == CliCommand::Reject) {
        if (hasNul(request.reason)) return "reject: reason contains a NUL byte";
    } else if (!request.reason.empty()) {
        return name + " takes no reason";
    }

    if (cmd != CliCommand::Status && !request.filters.empty()) return name + " takes no filters";
    for (const auto &filter : request.filters) {
        // The CLI splits at the first '=' and drops an empty key (cli.ts parseArgs).
        if (filter.first.empty() || filter.first.find('=') != std::string::npos ||
            hasNul(filter.first) || hasNul(filter.second)) {
            return "status: invalid filter key: " + filter.first;
        }
    }
    return std::string();
}

} // anonymous namespace

const char *cliCommandWord(CliCommand command) {
    switch (command) {
        case CliCommand::Version: return "version";
        case CliCommand::Status: return "status";
        case CliCommand::Collections: return "collections";
        case CliCommand::Income: return "income";
        case CliCommand::Propose: return "propose";
        case CliCommand::Assign: return "assign";
        case CliCommand::Approve: return "approve";
        case CliCommand::Reject: return "reject";
        case CliCommand::Execute: return "execute";
        case CliCommand::Resume: return "execute";
        case CliCommand::Gc: return "gc";
        case CliCommand::Scan: return "scan";
        case CliCommand::Tags: return "tags";
        case CliCommand::TagApply: return "tag-apply";
        case CliCommand::Init: return "init";
        case CliCommand::Bootstrap: return "bootstrap";
        case CliCommand::Doctor: return "doctor";
    }
    return "version";
}

bool hasSetupOptions(const CliRequest &r) {
    return !r.targetRulesDir.empty() || !r.specFile.empty() || !r.specDirectory.empty() || !r.trees.empty() ||
           !r.libraryRoots.empty();
}

const char *cliCommandName(CliCommand command) {
    return command == CliCommand::Resume ? "resume" : cliCommandWord(command);
}

bool isMutatingCommand(CliCommand command) {
    switch (command) {
        case CliCommand::Version:
        case CliCommand::Status:
        case CliCommand::Collections:
        case CliCommand::Income:
        case CliCommand::Tags:
        case CliCommand::Doctor:
            return false;
        case CliCommand::Init:
        case CliCommand::Bootstrap:
        case CliCommand::TagApply:
        case CliCommand::Propose:
        case CliCommand::Assign:
        case CliCommand::Approve:
        case CliCommand::Reject:
        case CliCommand::Execute:
        case CliCommand::Resume:
        case CliCommand::Gc:
        case CliCommand::Scan:
            return true;
    }
    return true;
}

CommandClass commandClass(const CliRequest &request) {
    if (!isMutatingCommand(request.command)) return CommandClass::ReadOnly;
    if (request.command == CliCommand::TagApply) {
        return request.dryRun ? CommandClass::ReadOnly : CommandClass::TagWrite;
    }
    if (request.command == CliCommand::Execute || request.command == CliCommand::Resume) {
        return request.dryRun ? CommandClass::ExecuteDryRun : CommandClass::Detached;
    }
    if (request.command == CliCommand::Bootstrap) return CommandClass::Bootstrap;
    return CommandClass::Mutating;  // init, its dry run included
}

std::vector<std::string> processEnvironmentSnapshot() {
    std::vector<std::string> env;
    for (char **e = environ; e && *e; e++) env.emplace_back(*e);
    return env;
}

bool isSidecarId(std::string_view text) {
    if (text.size() != 12 || text.substr(0, 4) != "itk_") return false;
    for (char c : text.substr(4)) {
        bool hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
        if (!hex) return false;
    }
    return true;
}

bool isMbReleaseId(std::string_view text) {
    if (text.size() != 36) return false;
    for (size_t i = 0; i < text.size(); i++) {
        const char c = text[i];
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (c != '-') return false;
            continue;
        }
        const bool hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        if (!hex) return false;
    }
    return true;
}

bool isDiscogsReleaseId(std::string_view text) {
    if (text.empty() || text.size() > 16 || text[0] < '1' || text[0] > '9') return false;
    for (char c : text) {
        if (c < '0' || c > '9') return false;
    }
    return true;
}

bool isUndoId(std::string_view text) {
    if (text.size() != 14 || text.substr(0, 2) != "u_") return false;
    for (char c : text.substr(2)) {
        const bool hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
        if (!hex) return false;
    }
    return true;
}

bool pathAtOrUnder(std::string_view dir, std::string_view folder) {
    if (folder.empty() || dir.empty()) return false;
    if (folder == "/") return dir[0] == '/';
    if (dir.size() < folder.size() || dir.compare(0, folder.size(), folder) != 0) return false;
    return dir.size() == folder.size() || dir[folder.size()] == '/';
}

bool isSetupSpecFileName(std::string_view name) {
    // setupspec-<pid>-<serial>.json
    const std::string_view prefix = "setupspec-", suffix = ".json";
    if (name.size() <= prefix.size() + suffix.size() || name.substr(0, prefix.size()) != prefix ||
        name.substr(name.size() - suffix.size()) != suffix) {
        return false;
    }
    std::string_view middle = name.substr(prefix.size(), name.size() - prefix.size() - suffix.size());
    const size_t dash = middle.find('-');
    if (dash == std::string_view::npos) return false;
    auto positive = [](std::string_view digits) {
        if (digits.empty() || digits.size() > 20 || digits[0] == '0') return false;
        for (char c : digits) {
            if (c < '0' || c > '9') return false;
        }
        return true;
    };
    return positive(middle.substr(0, dash)) && positive(middle.substr(dash + 1));
}

bool isLexicallyCleanAbsolute(std::string_view path) {
    if (path.empty() || path[0] != '/') return false;
    if (path == "/") return true;
    if (path.back() == '/') return false;
    size_t start = 1;
    while (start <= path.size()) {
        size_t slash = path.find('/', start);
        if (slash == std::string_view::npos) slash = path.size();
        std::string_view segment = path.substr(start, slash - start);
        if (segment.empty() || segment == "." || segment == "..") return false;
        start = slash + 1;
    }
    return true;
}

CliInvocation buildInvocation(const CliConfig &config, const CliRequest &request) {
    std::string problem = checkRequest(request);
    if (!problem.empty()) return refused(problem);
    if (request.command == CliCommand::Resume && !config.cliListsCommands &&
        !cliSupportsPerRootResume(config.cliVersion)) {
        return refused("refusing resume: CLI " +
                       (config.cliVersion.empty() ? std::string("version unknown") : config.cliVersion) +
                       "; before 0.2.1 the CLI ignores the ids and resumes every placing root");
    }

    CliInvocation inv;
    inv.commandClass = commandClass(request);

    auto noCli = [&inv](std::string message) {
        inv.status = BuildStatus::NoCli;
        inv.message = std::move(message);
        return inv;
    };

    const std::string &cli = config.cliPath;
    if (cli.empty()) return noCli(noCliText(config.noCliReason));
    if (hasNul(cli) || cli[0] != '/') return noCli("the intake CLI path must be absolute: " + cli);
    if (hasNul(config.rulesDir)) return noCli("the rules folder path contains a NUL byte");
    if (hasNul(config.bunPath)) return noCli("the bun path contains a NUL byte");
    if (!config.baseEnvironment) return noCli("no environment snapshot was given");

    std::vector<std::string> env = *config.baseEnvironment;
    // Malformed entries (no '=', or a NUL) would only confuse the child.
    std::vector<std::string> cleaned;
    cleaned.reserve(env.size());
    for (std::string &entry : env) {
        size_t eq = entry.find('=');
        if (eq == std::string::npos || eq == 0 || hasNul(entry)) continue;
        cleaned.push_back(std::move(entry));
    }
    env = std::move(cleaned);

    const bool script = isScriptCliPath(cli);

    // bun: explicit, else probed. A bad explicit bun only matters when the
    // CLI needs bun to start.
    std::string bun;
    bool probe = config.bunPath.empty();
    if (!probe) {
        if (config.bunPath[0] == '/' && isExecutableFile(config.bunPath)) {
            bun = config.bunPath;
        } else if (script) {
            return noCli("bun is not an executable file: " + config.bunPath);
        } else {
            probe = true;
        }
    }
    if (probe) bun = findBun(config.bunSearchDirs.empty() ? defaultBunSearchDirs(env) : config.bunSearchDirs);

    if (script) {
        if (bun.empty()) return noCli("bun was not found; it is needed to run " + cli);
        if (!isReadableFile(cli)) return noCli("the intake CLI script is not a readable file: " + cli);
        inv.executable = bun;
        inv.arguments = {bun, cli};
    } else {
        inv.executable = cli;
        inv.arguments = {cli};
    }

    // Command word, the income (scan), the release dir (tag commands) or
    // ids, then options, then --json.
    std::vector<std::string> &args = inv.arguments;
    args.push_back(cliCommandWord(request.command));
    if (request.command == CliCommand::Scan) {
        args.push_back(request.income[0] == '-' ? request.incomePath : request.income);
    }
    if (request.command == CliCommand::Init) {
        args.push_back("--rules-dir");
        args.push_back(request.targetRulesDir);
        args.push_back("--spec");
        args.push_back(request.specFile);
    }
    if (request.command == CliCommand::Bootstrap) {
        for (const std::string &tree : request.trees) {
            args.push_back("--tree");
            args.push_back(tree);
        }
        args.push_back("--out");
        args.push_back(request.targetRulesDir);
    }
    if (!request.releaseDir.empty()) {
        args.push_back("--release-dir");
        args.push_back(request.releaseDir);
    }
    std::unordered_set<std::string> seenIds;
    for (const std::string &id : request.ids) {
        if (seenIds.insert(id).second) args.push_back(id);
    }
    if (request.command == CliCommand::Resume) args.push_back("--resume");
    if (request.command == CliCommand::Assign) {
        args.push_back("--collection");
        args.push_back(request.collection);
        args.push_back("--by");
        args.push_back("user");
    }
    if (request.command == CliCommand::Reject && !request.reason.empty()) {
        args.push_back("--reason");
        args.push_back(request.reason);
    }
    for (const auto &filter : request.filters) {
        args.push_back("--filter");
        args.push_back(filter.first + "=" + filter.second);
    }
    if (request.command == CliCommand::TagApply) {
        switch (request.tagForm) {
            case TagApplyForm::Choices:
                args.push_back("--choices");
                args.push_back(request.choicesFile);
                if (request.rememberArtist) args.push_back("--remember-artist");
                break;
            case TagApplyForm::AllBetter:
                args.push_back("--all-better");
                args.push_back("--files-from");
                args.push_back(request.filesFrom);
                break;
            case TagApplyForm::Clear: args.push_back("--clear"); break;
            case TagApplyForm::Undo:
                args.push_back("--undo");
                args.push_back(request.undoId);
                break;
            case TagApplyForm::Recover: args.push_back("--recover"); break;
        }
    }
    if (!request.mbRelease.empty()) {
        args.push_back("--mb");
        args.push_back(request.mbRelease);
    }
    if (!request.discogsRelease.empty()) {
        args.push_back("--discogs");
        args.push_back(request.discogsRelease);
    }
    if (request.offline) args.push_back("--offline");
    if (request.dryRun) args.push_back("--dry-run");
    args.push_back("--json");

    setEnv(env, "PATH", buildPath(bun.empty() ? std::string() : dirName(bun), environmentValue(env, "PATH")));
    if (!config.rulesDir.empty()) setEnv(env, "INTAKE_RULES_DIR", config.rulesDir);
    inv.environment = std::move(env);
    inv.status = BuildStatus::Ok;
    return inv;
}

} // namespace intake
