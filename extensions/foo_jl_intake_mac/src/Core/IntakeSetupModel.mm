//
//  IntakeSetupModel.mm
//  foo_jl_intake
//
//  See IntakeSetupModel.h.
//

#include "IntakeSetupModel.h"

#include "IntakeJsonNS.h"

#include "intake/IntakeErrorMap.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace intake JL_HIDDEN {

namespace {

std::string str(NSString *s) {
    const char *bytes = s.UTF8String;
    return bytes ? std::string(bytes) : std::string();
}

bool isBool(id value) {
    return [value isKindOfClass:[NSNumber class]] && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

// A JSON integer (not a boolean, not a float).
bool getInteger(NSDictionary *d, NSString *key, long long &out) {
    id value = d[key];
    if (![value isKindOfClass:[NSNumber class]] || isBool(value)) return false;
    if (CFNumberIsFloatType((__bridge CFNumberRef)value)) return false;
    out = [value longLongValue];
    return true;
}

bool getStrings(NSDictionary *d, NSString *key, std::vector<std::string> &out) {
    id value = d[key];
    if (![value isKindOfClass:[NSArray class]]) return false;
    out.clear();
    for (id item in (NSArray *)value) {
        if (![item isKindOfClass:[NSString class]]) return false;
        out.push_back(str(item));
    }
    return true;
}

bool holds(const std::vector<std::string> &list, const char *name) {
    return std::find(list.begin(), list.end(), name) != list.end();
}

bool listsMap(const std::vector<std::string> &found) {
    return holds(found, "genre-map.yaml") || holds(found, "label-map.yaml");
}

std::string baseName(const std::string &path) {
    const size_t slash = path.rfind('/');
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

std::string joined(const std::vector<std::string> &items, const char *separator) {
    std::string out;
    for (size_t i = 0; i < items.size(); i++) {
        if (i > 0) out += separator;
        out += items[i];
    }
    return out;
}

// The <name> of a path that is exactly /Volumes/<name>; "" otherwise.
std::string volumeName(const CliError &e) {
    static const std::string prefix = "/Volumes/";
    if (!e.hasPath || e.path.size() <= prefix.size() || e.path.compare(0, prefix.size(), prefix) != 0) return {};
    const std::string name = e.path.substr(prefix.size());
    return name.find('/') == std::string::npos ? name : std::string();
}

std::vector<SetupPage> fullOrder(const SetupModel &m) {
    std::vector<SetupPage> pages;
    if (doctorListed(m.cliInfo)) pages.push_back(SetupPage::Requirements);
    pages.insert(pages.end(), {SetupPage::Income, SetupPage::Library, SetupPage::Journal, SetupPage::Rules});
    return pages;
}

std::string lstatSentence(MapsAfterStop maps, const std::string &out) {
    switch (maps) {
        case MapsAfterStop::None: return "No maps were written.";
        case MapsAfterStop::Both: return "Both maps were written to " + out + ".";
        case MapsAfterStop::GenreOnly:
            return "Only genre-map.yaml was written to " + out + ". Remove it before you build again.";
        case MapsAfterStop::LabelOnly:
            return "Only label-map.yaml was written to " + out + ". Remove it before you build again.";
    }
    return "No maps were written.";
}

// The N a message starts with ("3 library folder(s) could not be read"), or 0.
long long leadingCount(const std::string &msg) {
    size_t i = 0;
    while (i < msg.size() && msg[i] >= '0' && msg[i] <= '9') i++;
    if (i == 0 || i > 12 || i >= msg.size() || msg[i] != ' ') return 0;
    return std::stoll(msg.substr(0, i));
}

std::string okText(const BootstrapData &d) {
    std::string text = "Maps built: " + std::to_string(d.collections) + " collections, " + std::to_string(d.artists) +
                       " artists, " + std::to_string(d.labels) + " labels, from " + std::to_string(d.releases) +
                       " releases.";
    if (d.unparsed != 0) text += " " + std::to_string(d.unparsed) + " folder names could not be parsed.";
    if (d.readErrors != 0) {
        text += " " + std::to_string(d.readErrors) + " folders could not be read and were skipped";
        if (!d.readErrorPaths.empty()) text += ", such as " + d.readErrorPaths[0];
        text += ".";
    }
    if (!d.report.empty()) text += " Name variants: " + d.report;
    return text;
}

} // anonymous namespace

const char *setupPageName(SetupPage page) {
    switch (page) {
        case SetupPage::Checking: return "Checking";
        case SetupPage::CheckFailed: return "CheckFailed";
        case SetupPage::Requirements: return "Requirements";
        case SetupPage::Income: return "Income";
        case SetupPage::Library: return "Library";
        case SetupPage::Journal: return "Journal";
        case SetupPage::Rules: return "Rules";
        case SetupPage::Maps: return "Maps";
        case SetupPage::Done: return "Done";
    }
    return "Checking";
}

bool parseInitData(const Json &json, InitData &out, std::string &why) {
    const id data = foundationValue(json);
    @autoreleasepool {
        out = InitData();
        if (![data isKindOfClass:[NSDictionary class]]) {
            why = "init data is not an object";
            return false;
        }
        NSDictionary *d = data;
        if (![d[@"rules_dir"] isKindOfClass:[NSString class]]) {
            why = "init data: rules_dir is not a string";
            return false;
        }
        out.rulesDir = str(d[@"rules_dir"]);
        if (!isBool(d[@"dry_run"])) {
            why = "init data: dry_run is not a boolean";
            return false;
        }
        out.dryRun = [d[@"dry_run"] boolValue];
        if (!getStrings(d, @"files", out.files)) {
            why = "init data: files is not a list of strings";
            return false;
        }
        if (!getStrings(d, @"found", out.found)) {
            why = "init data: found is not a list of strings";
            return false;
        }
        return true;
    }
}

bool parseBootstrapData(const Json &json, BootstrapData &out, std::string &why) {
    const id data = foundationValue(json);
    @autoreleasepool {
        out = BootstrapData();
        if (![data isKindOfClass:[NSDictionary class]]) {
            why = "bootstrap data is not an object";
            return false;
        }
        NSDictionary *d = data;
        if (![d[@"out"] isKindOfClass:[NSString class]]) {
            why = "bootstrap data: out is not a string";
            return false;
        }
        out.out = str(d[@"out"]);
        struct Count {
            NSString *key;
            long long *value;
        };
        const Count counts[] = {{@"collections", &out.collections}, {@"artists", &out.artists},
                                {@"labels", &out.labels},           {@"releases", &out.releases},
                                {@"unparsed", &out.unparsed},       {@"read_errors", &out.readErrors}};
        for (const Count &c : counts) {
            if (!getInteger(d, c.key, *c.value)) {
                why = "bootstrap data: " + str(c.key) + " is not an integer";
                return false;
            }
        }
        if (!getStrings(d, @"read_error_paths", out.readErrorPaths)) {
            why = "bootstrap data: read_error_paths is not a list of strings";
            return false;
        }
        id report = d[@"report"];
        if ([report isKindOfClass:[NSString class]]) {
            out.report = str(report);
        } else if (report != nil && report != [NSNull null]) {
            why = "bootstrap data: report is not a string or null";
            return false;
        }
        return true;
    }
}

bool doctorListed(const CliVersionInfo &info) {
    return cliSupportsCommand(info, CliCommand::Doctor);
}

bool mapsOffered(const CliVersionInfo &info, const std::vector<std::string> &initFound) {
    return cliSupportsCommand(info, CliCommand::Bootstrap) && !listsMap(initFound);
}

std::vector<SetupPage> setupSteps(const SetupModel &m) {
    if (m.mode == SetupMode::MapsOnly) return {SetupPage::Library, SetupPage::Maps};
    std::vector<SetupPage> pages = fullOrder(m);
    if (mapsOffered(m.cliInfo, m.initFound)) pages.push_back(SetupPage::Maps);
    return pages;
}

int setupStepNumber(const SetupModel &m) {
    const std::vector<SetupPage> steps = setupSteps(m);
    for (size_t i = 0; i < steps.size(); i++) {
        if (steps[i] == m.page) return static_cast<int>(i) + 1;
    }
    return 0;
}

std::vector<std::string> mapsOnlyTrees(const SetupModel &m) {
    return {m.spec.library, m.spec.hiresLibrary};
}

std::vector<std::string> buildTrees(const SetupModel &m) {
    return setupTrees(m.spec);
}

std::string buildOut(const SetupModel &m) {
    if (m.mode == SetupMode::MapsOnly) return m.savedRulesDir;
    return m.create.folder.empty() ? cleanTypedPath(m.rulesDir) : m.create.folder;
}

std::vector<SetupProblem> pageProblems(const SetupModel &m) {
    if (m.mode == SetupMode::MapsOnly) {
        if (m.page != SetupPage::Library && m.page != SetupPage::Maps) return {};
        return lexicalTreeProblems(mapsOnlyTrees(m), m.incomeFolders, m.savedRulesDir);
    }
    const std::vector<SetupProblem> all = lexicalSetupProblems(m.spec, m.rulesDir);
    switch (m.page) {
        case SetupPage::Income: return problemsFor(all, SetupField::Income);
        case SetupPage::Library: {
            std::vector<SetupProblem> out = problemsFor(all, SetupField::Library);
            const std::vector<SetupProblem> hires = problemsFor(all, SetupField::HiresLibrary);
            out.insert(out.end(), hires.begin(), hires.end());
            return out;
        }
        case SetupPage::Journal: return problemsFor(all, SetupField::Journal);
        case SetupPage::Rules: return problemsFor(all, SetupField::Rules);
        default: return {};
    }
}

bool canCreate(const SetupModel &m) {
    return m.mode == SetupMode::Full && m.page == SetupPage::Rules && pageProblems(m).empty() && !m.dryRun.running &&
           m.dryRun.resultOk && !m.dryRun.resultKey.empty() && m.dryRun.resultKey == dryRunKey(m.spec, m.rulesDir) &&
           (m.create.phase == CreatePhase::Idle || m.create.phase == CreatePhase::Failed);
}

bool canBuild(const SetupModel &m) {
    if (m.page != SetupPage::Maps || m.build.phase == BuildPhase::Running || !m.build.blocker.empty()) return false;
    if (m.build.phase == BuildPhase::Finished && m.build.result.buttons != MapsButtons::LaterBuild) return false;
    return m.mode == SetupMode::Full || pageProblems(m).empty();
}

bool canContinue(const SetupModel &m) {
    switch (m.page) {
        case SetupPage::Checking:
        case SetupPage::CheckFailed: return false;
        case SetupPage::Requirements: return true;
        case SetupPage::Income:
        case SetupPage::Library:
        case SetupPage::Journal: return !m.diskChecking && pageProblems(m).empty();
        case SetupPage::Rules: return canCreate(m);
        case SetupPage::Maps: return canBuild(m);
        case SetupPage::Done: return true;
    }
    return false;
}

SetupPage nextPage(const SetupModel &m) {
    if (m.mode == SetupMode::MapsOnly) {
        switch (m.page) {
            case SetupPage::Checking: return SetupPage::Library;
            case SetupPage::Library: return SetupPage::Maps;
            default: return SetupPage::Done;
        }
    }
    const std::vector<SetupPage> order = fullOrder(m);
    if (m.page == SetupPage::Checking) return order.front();
    if (m.page == SetupPage::Rules) return mapsOffered(m.cliInfo, m.initFound) ? SetupPage::Maps : SetupPage::Done;
    for (size_t i = 0; i + 1 < order.size(); i++) {
        if (order[i] == m.page) return order[i + 1];
    }
    return SetupPage::Done;
}

std::optional<SetupPage> previousPage(const SetupModel &m) {
    if (m.mode == SetupMode::MapsOnly) {
        if (m.page == SetupPage::Maps && m.build.phase == BuildPhase::Idle) return SetupPage::Library;
        return std::nullopt;
    }
    if (m.page == SetupPage::Rules &&
        (m.create.phase == CreatePhase::Running || m.create.phase == CreatePhase::Reported ||
         m.create.phase == CreatePhase::Done)) {
        return std::nullopt;
    }
    const std::vector<SetupPage> order = fullOrder(m);
    for (size_t i = 1; i < order.size(); i++) {
        if (order[i] == m.page) return order[i - 1];
    }
    return std::nullopt;
}

std::string dryRunKey(const SetupSpec &spec, const std::string &rulesDir) {
    return setupSpecJson(cleanedSetupSpec(spec)) + "\n" + cleanTypedPath(rulesDir);
}

std::string setupGateText(SetupMode mode, const CliVersionInfo &info) {
    if (mode == SetupMode::Full && !cliSupportsCommand(info, CliCommand::Init)) return kSetupInitNotListedText;
    if (mode == SetupMode::MapsOnly && !cliSupportsCommand(info, CliCommand::Bootstrap)) {
        return kSetupBootstrapNotListedText;
    }
    return std::string();
}

std::string setupUnsupportedText(const std::string &gateDetail) {
    return "This CLI is not supported: " + gateDetail + ".";
}

std::string setupCliCannotRunText(const std::string &rendered) {
    return "The CLI cannot run: " + rendered;
}

std::string dryRunOkText(const InitData &data, const std::string &rulesDir) {
    std::vector<std::string> names;
    for (const std::string &file : data.files) names.push_back(baseName(file));
    std::string text = "Intake will write " + joined(names, ", ") + " in " + cleanTypedPath(rulesDir) + ".";
    if (listsMap(data.found)) text += " The collection maps already there are kept.";
    return text;
}

std::vector<std::string> initErrorTexts(const EnvelopeResult &result, const std::string &rulesDir) {
    std::vector<std::string> lines;
    if (result.outcome == CliOutcome::Ok) return lines;
    if (result.outcome == CliOutcome::Timeout) {
        lines.push_back("The CLI did not answer within 15 minutes. Click Check Again.");
        return lines;
    }
    if (result.outcome == CliOutcome::Cancelled) {
        lines.push_back("The CLI was stopped.");
        return lines;
    }
    const std::string folder = cleanTypedPath(rulesDir);
    std::vector<std::string> badArgs, volumes, existing, other;
    for (const CliError &e : result.errors) {
        if (e.code == "E_BAD_ARGS") {
            badArgs.push_back(e.msg.empty() ? renderError(e) : e.msg);
        } else if (e.code == "E_NOT_FOUND" && !volumeName(e).empty()) {
            const std::string line =
                "The volume " + volumeName(e) + " is not mounted. Mount it, then click Check Again.";
            if (std::find(volumes.begin(), volumes.end(), line) == volumes.end()) volumes.push_back(line);
        } else if (e.code == "E_NOT_FOUND") {
            other.push_back("The CLI could not read the setup file: " + e.msg + ". Click Check Again.");
        } else if (e.code == "E_EXISTS") {
            existing.push_back(baseName(e.path));
        } else if (e.code == "E_IO") {
            other.push_back("Could not write " + (e.hasPath ? baseName(e.path) : std::string("the rules")) + ": " +
                            e.msg + ". No rules file was written. Check that you can write to " + folder + ".");
        } else {
            other.push_back(renderError(e));
        }
    }
    lines.insert(lines.end(), badArgs.begin(), badArgs.end());
    if (!badArgs.empty()) lines.push_back("Change them here or go Back.");
    lines.insert(lines.end(), volumes.begin(), volumes.end());
    if (!existing.empty()) {
        lines.push_back("Rules already exist in " + folder + ": " + joined(existing, ", ") +
                        ". Intake never overwrites rules. Choose another folder, or click Cancel and choose this "
                        "folder under Rules folder.");
    }
    lines.insert(lines.end(), other.begin(), other.end());
    if (lines.empty()) lines.push_back("The CLI failed without saying why.");
    return lines;
}

std::string setupLaneBusyText(const std::string &why) {
    return "Intake is busy (" + why + "). Try again when it ends.";
}

std::string setupCreateSentence(bool autoScanOn) {
    if (autoScanOn) {
        return "Create turns Intake on: it scans these income folders now and whenever new files arrive, writing a "
               "small .intake.json in each release folder and unpacking archives next to them, and nothing goes into "
               "your library until you approve and execute it.";
    }
    return "Create turns Intake on; automatic scan is off, so it scans nothing by itself and nothing goes into your "
           "library until you approve and execute it.";
}

std::string setupDoneText(const std::string &folder, bool autoScanOn, bool turnedOnBundled, bool mapsKept) {
    std::string text = "Intake is set up. Rules written to " + folder + "; Intake now uses them. ";
    if (autoScanOn) {
        text += "Intake is on: it scans these income folders now and whenever new files arrive, writing a small "
                ".intake.json in each release folder and unpacking archives next to them, and nothing goes into "
                "your library until you approve and execute it.";
    } else {
        text += "Intake is on; automatic scan is off, so it scans nothing by itself.";
    }
    if (turnedOnBundled) text += " The bundled CLI is turned on.";
    if (mapsKept) text += " The collection maps already in the folder are kept.";
    return text;
}

std::string setupWritingText(const std::string &folder) {
    return "Writing the rules to " + folder + "…";
}

std::string buildRunningText(double startedAt, double now) {
    const double minutes = std::floor(std::max(0.0, now - startedAt) / 60.0);
    return std::string(kBuildBusyText) + " Started " + std::to_string(static_cast<long long>(minutes)) + " min ago.";
}

std::string buildBlockedText(const std::string &reason) {
    return "Build waits: " + reason + ".";
}

BuildResultText bootstrapResultText(const EnvelopeResult &result, const std::string &out, BuildStop stop,
                                    MapsAfterStop maps) {
    BuildResultText r;
    if (stop == BuildStop::None && result.outcome == CliOutcome::Timeout) stop = BuildStop::Cap;
    if (stop != BuildStop::None) {
        const char *head = stop == BuildStop::Cap         ? "Stopped after 15 minutes. "
                           : stop == BuildStop::TurnedOff ? "Stopped: Intake was turned off. "
                                                          : "Stopped: the rules folder changed. ";
        r.text = head + lstatSentence(maps, out);
        r.buttons = MapsButtons::Done;
        r.refresh = true;
        return r;
    }
    if (result.outcome == CliOutcome::Ok || result.outcome == CliOutcome::Partial) {
        BootstrapData data;
        std::string why;
        r.buttons = MapsButtons::Done;
        r.refresh = true;
        if (!parseBootstrapData(result.data, data, why)) {
            r.text = "The maps were built, but the CLI's answer could not be read: " + why + ".";
            r.ok = true;
            return r;
        }
        r.ok = true;
        r.text = okText(data);
        r.reportPath = data.report;
        return r;
    }
    if (result.outcome == CliOutcome::Cancelled) {
        r.text = "The build was stopped.";
        r.buttons = MapsButtons::Done;
        r.refresh = true;
        return r;
    }
    std::vector<std::string> lines;
    bool exists = false;
    for (const CliError &e : result.errors) {
        if (e.code == "E_EXISTS") {
            exists = true;
        } else if (e.code == "E_IO") {
            const long long n = leadingCount(e.msg);
            if (n >= 1) {
                std::string line = e.path;
                if (n > 1) line += " (and " + std::to_string(n - 1) + " more)";
                lines.push_back(line +
                                " could not be read, or went away during the build. No maps were written. Check the "
                                "share, then click Build again.");
            } else {
                lines.push_back(e.path + ": " + e.msg + ". No maps were written.");
            }
        } else if (e.code == "E_NOT_FOUND" && !volumeName(e).empty()) {
            lines.push_back("The volume " + volumeName(e) + " is not mounted. Mount it, then click Build again.");
        } else if (e.code == "E_NOT_FOUND") {
            lines.push_back(e.path + " is not a folder, or no releases were found under it. Check the library folder.");
        } else {
            lines.push_back(renderError(e));
        }
    }
    if (exists) {
        r.text = "Collection maps already exist in " + out + ". Intake never replaces them; nothing was changed.";
        r.buttons = MapsButtons::Done;
        r.refresh = true;
        return r;
    }
    r.text = lines.empty() ? std::string("The CLI failed without saying why.") : joined(lines, "\n");
    r.buttons = MapsButtons::LaterBuild;
    return r;
}

std::string bootstrapLogLine(const EnvelopeResult &result, const std::string &out, BuildStop stop) {
    if (stop == BuildStop::None && result.outcome == CliOutcome::Timeout) stop = BuildStop::Cap;
    switch (stop) {
        case BuildStop::Cap: return "setup: collection map build stopped after 15 minutes (" + out + ")";
        case BuildStop::TurnedOff: return "setup: collection map build stopped: Intake was turned off (" + out + ")";
        case BuildStop::RulesChanged:
            return "setup: collection map build stopped: the rules folder changed (" + out + ")";
        case BuildStop::None: break;
    }
    if (result.outcome == CliOutcome::Ok || result.outcome == CliOutcome::Partial) {
        BootstrapData d;
        std::string why;
        if (!parseBootstrapData(result.data, d, why)) return "setup: collection maps built in " + out + " (" + why + ")";
        return "setup: collection maps built in " + out + ": " + std::to_string(d.collections) + " collections, " +
               std::to_string(d.artists) + " artists, " + std::to_string(d.labels) + " labels, from " +
               std::to_string(d.releases) + " releases";
    }
    std::vector<std::string> rendered;
    for (const CliError &e : result.errors) rendered.push_back(renderError(e));
    if (rendered.empty()) rendered.push_back(result.detail.empty() ? std::string("stopped") : result.detail);
    return "setup: collection map build failed (" + out + "): " + joined(rendered, "; ");
}

SetupPrefsChange setupPrefsAfterInit(const std::string &rulesDir, bool cliPathEmpty) {
    SetupPrefsChange change;
    change.rulesDir = rulesDir;
    change.turnOnBundled = cliPathEmpty;
    return change;
}

bool lateInitApplies(const SetupSettings &atCreate, const SetupSettings &now) {
    return atCreate == now;
}

BuildStop buildStopFor(const SetupSettings &now, const std::string &out) {
    if (now.cliPath.empty() && !now.useBundledCli) return BuildStop::TurnedOff;
    if (now.rulesDir != out) return BuildStop::RulesChanged;
    return BuildStop::None;
}

std::string laneHolderText(LaneHolder holder) {
    switch (holder) {
        case LaneHolder::Execute: return "execute running";
        case LaneHolder::Scan: return "a background scan";
        case LaneHolder::TagWrite: return "a tag write";
        case LaneHolder::DryRun: return "a dry run";
        case LaneHolder::Mutating: return "another intake command";
        case LaneHolder::Bootstrap: return "building collection maps";
        case LaneHolder::None: break;
    }
    return std::string();
}

std::string bootstrapBlocker(const BootstrapLaneInput &in) {
    if (!in.ready) return "the check for an execute run left by an earlier session";
    if (in.holder != LaneHolder::None) return laneHolderText(in.holder);
    if (in.followUps) return "the swap and delete after an execute run";
    if (in.proposeChain) return "the propose in chunks";
    if (in.confirmation) return "the open question";
    return std::string();
}

std::string topLevelLine(const std::string &root, const TopLevelListing &listing) {
    if (!listing.ok) return root + ": Could not be read: " + listing.error;
    if (listing.names.empty()) return root + ": No folders found.";
    const size_t shown = std::min<size_t>(listing.names.size(), 6);
    std::vector<std::string> first(listing.names.begin(), listing.names.begin() + static_cast<long>(shown));
    std::string line = root + ": " + joined(first, ", ");
    if (listing.names.size() > shown) line += " and " + std::to_string(listing.names.size() - shown) + " more";
    return line;
}

} // namespace intake
