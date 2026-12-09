//
//  ShellDependencyRules.h
//  foo_simplaylist_mac
//
//  JL Shell as a jl_dependency dependency of the Try JL Shell card (p9-design P9-10, P9-D20, corrections N10 and N14):
//  what its releases are called, the oldest version the card installs, and when the shell counts as installed and loaded.
//
//  The set (P14): the card's Install installs JL Shell together with Album Art and Playback Controls, the two suite
//  components the shell's default layout needs, with one confirmation, the downloads in sequence and one restart. The
//  members, when each counts as loaded, the gate's combined state, which members a click installs, the install's flow as a
//  reducer (event in, next step out), every text the gate and the sheets show, and the resume note that carries the set
//  across the restart. Integration/ShellDependency.mm's set manager runs these through the shared JLComponentInstaller.
//
//  Releases (release_component.sh, p9-design section 5): tag shell-v<version>, asset foo_jl_shell.fb2k-component, both in
//  the suite's one repository, with a SHA256SUMS asset beside them; jl_dependency refuses a release without one.
//
//  kShellMinVersion is the shell's first release (p9-design section 12, question 5). No shell release exists yet, so it
//  is the version the design names as the example; it must be set to the real first release before that release is
//  checked from the card.
//
//  The shared core, shared/jl_dependency/jl_dependency_core.h, is included under hidden visibility (N10), after the
//  standard headers it uses, and the functions here with it, so none of its inline functions, and nothing naming its
//  types, is exported from this bundle.
//
//  Pure C++: no SDK, no Foundation. Tested by Tests/ShellDependencyTests.mm.
//

#pragma once

#include "ShellTrial.h"

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <optional>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

// The shared core and the functions below that take its types are hidden alike, so no symbol naming jl_dep is exported.
#pragma GCC visibility push(hidden)
#include "../../../../shared/jl_dependency/jl_dependency_core.h"

namespace simplaylist {

inline constexpr const char *kShellDisplayName = "JL Shell";
inline constexpr const char *kShellReleaseTagPrefix = "shell-v";
inline constexpr const char *kShellReleaseAsset = "foo_jl_shell.fb2k-component";
inline constexpr const char *kShellMinVersion = "0.2.0";
inline constexpr const char *kShellRepository = "JendaT/fb2k-components-mac-suite";
inline constexpr const char *kShellDependentName = "SimPlaylist";

// jl_dependency's serviceAvailable for the shell (P9-10, N14): jl_shell resolves and, when the loaded version can be read
// through componentversion (ShellTrial.h's shellVersionFrom), it is at least kShellMinVersion. The gate's state is
// Available as soon as this says so, before it compares any version (jl_dependency_core.h, gateState), so the version
// has to be checked here. A version that can't be read, or doesn't parse as X.Y.Z, is unknown, and then jl_shell
// resolving is enough: the gate never waits at "restart" for a version it can't read.
inline bool shellServiceAvailable(bool shellResolves, const std::optional<std::string> &loadedVersion) {
    if (!shellResolves) return false;
    if (!loadedVersion) return true;
    const jl_dep::Version loaded = jl_dep::parseVersion(*loadedVersion);
    if (!loaded.valid) return true;
    return jl_dep::compare(loaded, jl_dep::parseVersion(kShellMinVersion)) >= 0;
}

// The newest published shell release among GitHub's releases, as JLComponentInstaller's lookup picks it: a shell-v tag,
// no draft or prerelease, the package and SHA256SUMS each at the release's own download URL.
inline jl_dep::Pick pickShellRelease(const std::vector<jl_dep::Release> &releases) {
    return jl_dep::pickRelease(releases, kShellRepository, kShellReleaseTagPrefix, kShellReleaseAsset);
}

// Whether a picked release may be installed: the lookup refuses one older than the minimum version (JLComponentInstaller,
// findRelease, with the descriptor's minVersion).
inline bool shellReleaseMeetsMinimum(const jl_dep::Pick &pick) {
    return pick.found && jl_dep::compare(pick.version, jl_dep::parseVersion(kShellMinVersion)) >= 0;
}

// ---------------------------------------------------------------------------------------------------------------------
// The set (P14): JL Shell with Album Art and Playback Controls
// ---------------------------------------------------------------------------------------------------------------------

// One member: its name, its component file (user-components/<file>/<file>.component, the bundle's executable and its
// componentversion file name), its release tags and asset (release_component.sh), the oldest version the card installs,
// and, for the shell only, the element that must resolve for it to count as loaded.
struct ShellSetMember {
    const char *displayName;
    const char *componentFile;
    const char *tagPrefix;
    const char *assetName;
    const char *minVersion;
    const char *elementName;  // nullptr: its componentversion entry alone proves it loaded (review I6)
};

// Table order is install order: the shell first. Album Art 1.2.0 brings the Hero view, Playback Controls 0.2.0 the
// stacked bar; both are the releases published after this card (D420).
inline constexpr size_t kShellSetShell = 0;
inline constexpr size_t kShellSetSize = 3;
inline constexpr ShellSetMember kShellSet[kShellSetSize] = {
    {kShellDisplayName, kShellComponentFile, kShellReleaseTagPrefix, kShellReleaseAsset, kShellMinVersion,
     kShellElementName},
    {"Album Art", "foo_jl_album_art", "albumart-v", "foo_jl_album_art.fb2k-component", "1.2.0", nullptr},
    {"Playback Controls", "foo_jl_playback_controls", "playback-controls-v", "foo_jl_playback_controls.fb2k-component",
     "0.2.0", nullptr},
};

// What the host and the disk say about one member: its componentversion entry (componentVersionFrom: nullopt none, ""
// loaded with no readable version), whether its element resolves (the shell's jl_shell), and the version of its bundle
// in user-components ("" none).
struct ShellSetFacts {
    std::optional<std::string> entryVersion;
    bool elementResolves = false;
    std::string onDisk;
};

// Loaded (review I6): the shell by jl_shell resolving, as before (N14); the others by their componentversion entry, not
// by an element name ("playback-controls", with a hyphen, is foobar2000's own element).
inline bool shellSetMemberLoaded(const ShellSetMember &member, const ShellSetFacts &facts) {
    return member.elementName ? facts.elementResolves : facts.entryVersion.has_value();
}

// shellServiceAvailable generalised (review I6): loaded and new enough. The version is the loaded one; when that can't
// be read, the bundle's on disk; when neither can be, loaded is enough, so the gate never waits for a version it can't
// read. With the loaded version unreadable, a newer bundle just installed counts already: nothing better is known.
inline bool shellSetMemberAvailable(const ShellSetMember &member, const ShellSetFacts &facts) {
    if (!shellSetMemberLoaded(member, facts)) return false;
    jl_dep::Version version = jl_dep::parseVersion(facts.entryVersion.value_or(std::string()));
    if (!version.valid) version = jl_dep::parseVersion(facts.onDisk);
    if (!version.valid) return true;
    return jl_dep::compare(version, jl_dep::parseVersion(member.minVersion)) >= 0;
}

// One member's state, as jl_dependency's gate works it out for one component: Available, Missing, TooOld or
// RestartPending.
inline jl_dep::GateState shellSetMemberState(const ShellSetMember &member, const ShellSetFacts &facts) {
    return jl_dep::gateState(shellSetMemberAvailable(member, facts), jl_dep::parseVersion(facts.onDisk),
                             jl_dep::parseVersion(member.minVersion), false, false, false);
}

// The gate's state for the whole set, with the core's precedence (jl_dep::gateState): Working while the set's install
// runs (from the click to the restart question, the confirmation included); Available when every member is; another
// dependent's install lock; the last failure; then any member Missing, any TooOld, and otherwise RestartPending.
inline jl_dep::GateState shellSetState(const std::vector<jl_dep::GateState> &members, bool running, bool failed,
                                       bool lockedByOther) {
    if (running) return jl_dep::GateState::Working;
    bool all = true, missing = false, old = false;
    for (jl_dep::GateState state : members) {
        all = all && state == jl_dep::GateState::Available;
        missing = missing || state == jl_dep::GateState::Missing;
        old = old || state == jl_dep::GateState::TooOld;
    }
    if (all) return jl_dep::GateState::Available;
    if (lockedByOther) return jl_dep::GateState::BusyElsewhere;
    if (failed) return jl_dep::GateState::Failed;
    if (missing) return jl_dep::GateState::Missing;
    if (old) return jl_dep::GateState::TooOld;
    return jl_dep::GateState::RestartPending;
}

// What a click installs, in table order: the members Missing or TooOld, and those foobar2000 did not load after the last
// install's restart (`forced`, review I2), reinstalled although their bundle is on disk. A member waiting for a restart
// is skipped: Try Again after a failure installs only what is still missing.
inline std::vector<size_t> shellSetMembersToInstall(const std::vector<jl_dep::GateState> &members,
                                                    const std::vector<bool> &forced) {
    std::vector<size_t> out;
    for (size_t i = 0; i < members.size(); i++) {
        const jl_dep::GateState state = members[i];
        const bool force = i < forced.size() && forced[i] && state != jl_dep::GateState::Available;
        if (state == jl_dep::GateState::Missing || state == jl_dep::GateState::TooOld || force) out.push_back(i);
    }
    return out;
}

// --- Texts ---

// "A", "A and B", "A, B and C".
inline std::string shellSetNameList(const std::vector<std::string> &names) {
    std::string out;
    for (size_t i = 0; i < names.size(); i++) {
        if (i > 0) out += i + 1 == names.size() ? " and " : ", ";
        out += names[i];
    }
    return out;
}

inline std::string shellSetNames(const std::vector<size_t> &members) {
    std::vector<std::string> names;
    for (size_t member : members) {
        if (member < kShellSetSize) names.push_back(kShellSet[member].displayName);
    }
    return shellSetNameList(names);
}

// A member with a version: "Album Art 1.2.0".
using ShellSetVersion = std::pair<size_t, std::string>;

inline std::string shellSetNamesWithVersions(const std::vector<ShellSetVersion> &members) {
    std::vector<std::string> names;
    for (const ShellSetVersion &member : members) {
        if (member.first < kShellSetSize) names.push_back(std::string(kShellSet[member.first].displayName) + " " + member.second);
    }
    return shellSetNameList(names);
}

inline constexpr const char *kShellSetWaiting = "Waiting for confirmation...";
inline constexpr const char *kShellSetNoFolder = "foobar2000's component folder could not be found.";
inline constexpr const char *kShellSetLookupFailed = "The release could not be looked up.";
inline constexpr const char *kShellSetRestartFailed = "foobar2000 could not restart itself; quit and open it again.";
inline constexpr const char *kShellSetReleasesPage = "https://github.com/JendaT/fb2k-components-mac-suite/releases";

// The gate's info line in the states that wait for the user. `members` holds each member's state and on-disk version;
// `toInstall` what a click installs (shellSetMembersToInstall); `holder` who holds the install lock. Working, Failed and
// Available carry the step, the failure and the note after a restart, which the manager keeps.
inline std::string shellSetMessage(jl_dep::GateState state, const std::vector<jl_dep::GateState> &members,
                                   const std::vector<std::string> &onDisk, const std::vector<size_t> &toInstall,
                                   const std::string &holder) {
    auto withState = [&](jl_dep::GateState wanted) {
        std::vector<ShellSetVersion> out;
        for (size_t i = 0; i < members.size() && i < onDisk.size(); i++) {
            if (members[i] == wanted) out.emplace_back(i, onDisk[i]);
        }
        return out;
    };
    switch (state) {
        case jl_dep::GateState::Missing:
            return "Needs " + shellSetNames(toInstall) +
                   (toInstall.size() == 1 ? ", a free component from the same suite." : ", free components from the same suite.");
        case jl_dep::GateState::TooOld: {
            const std::vector<ShellSetVersion> old = withState(jl_dep::GateState::TooOld);
            if (old.size() == 1) {
                return shellSetNamesWithVersions(old) + " is installed; this needs " + kShellSet[old[0].first].minVersion +
                       " or later.";
            }
            std::vector<ShellSetVersion> needed;
            for (const ShellSetVersion &member : old) needed.emplace_back(member.first, kShellSet[member.first].minVersion);
            return shellSetNamesWithVersions(old) + " are installed; this needs " + shellSetNamesWithVersions(needed) +
                   " or later.";
        }
        case jl_dep::GateState::RestartPending: {
            const std::vector<ShellSetVersion> waiting = withState(jl_dep::GateState::RestartPending);
            return shellSetNamesWithVersions(waiting) +
                   (waiting.size() == 1 ? " is installed. Restart foobar2000 to load it."
                                        : " are installed. Restart foobar2000 to load them.");
        }
        case jl_dep::GateState::BusyElsewhere:
            return "A suite component is being installed from " + holder + "...";
        case jl_dep::GateState::Available:
        case jl_dep::GateState::Working:
        case jl_dep::GateState::Failed:
            break;
    }
    return std::string();
}

// One member in the confirmation: its release when the lookup found one, and the version on disk it replaces.
struct ShellSetOffer {
    size_t member = 0;
    bool found = false;
    std::string version;
    std::string tag;
    uint64_t size = 0;
    std::string installed;  // "" when nothing is on disk
};

inline std::string shellSetMegabytes(uint64_t bytes) {
    char text[32];
    std::snprintf(text, sizeof text, "%.1f MB", static_cast<double>(bytes) / (1024.0 * 1024.0));
    return text;
}

// "Install JL Shell, Album Art and Playback Controls?", "Update Album Art?", "Install JL Shell and update Album Art?"
inline std::string shellSetConfirmTitle(const std::vector<ShellSetOffer> &offers) {
    std::vector<size_t> installs, updates;
    for (const ShellSetOffer &offer : offers) {
        if (offer.found) (offer.installed.empty() ? installs : updates).push_back(offer.member);
    }
    if (updates.empty()) return "Install " + shellSetNames(installs) + "?";
    if (installs.empty()) return "Update " + shellSetNames(updates) + "?";
    return "Install " + shellSetNames(installs) + " and update " + shellSetNames(updates) + "?";
}

inline std::string shellSetConfirmButton(const std::vector<ShellSetOffer> &offers) {
    for (const ShellSetOffer &offer : offers) {
        if (offer.found && offer.installed.empty()) return "Install";
    }
    return "Update";
}

// The confirmation's table (P17), one row per member: its name, its version ("1.0.1 → 1.2.0" for an update) and its size,
// with the asset and the release's tag as the row's tooltip; or, for a member whose release wasn't found or reached
// (review Q1), that it is skipped, across the version and size columns.
struct ShellSetConfirmRow {
    std::string name;
    std::string version;
    std::string size;    // "" when skipped
    std::string detail;  // the tooltip: "<asset> from release <tag>", "" when skipped
    bool skipped = false;
};

inline constexpr const char *kShellSetSkipped = "not found or not reachable; skipped";

inline std::vector<ShellSetConfirmRow> shellSetConfirmRows(const std::vector<ShellSetOffer> &offers) {
    std::vector<ShellSetConfirmRow> rows;
    for (const ShellSetOffer &offer : offers) {
        if (offer.member >= kShellSetSize) continue;
        const ShellSetMember &member = kShellSet[offer.member];
        ShellSetConfirmRow row;
        row.name = member.displayName;
        if (!offer.found) {
            row.version = kShellSetSkipped;
            row.skipped = true;
        } else {
            row.version = offer.installed.empty() ? offer.version : offer.installed + " \xE2\x86\x92 " + offer.version;
            row.size = shellSetMegabytes(offer.size);
            row.detail = std::string(member.assetName) + " from release " + offer.tag;
        }
        rows.push_back(row);
    }
    return rows;
}

// The note under the table (P17, R8): where the downloads come from and how they are checked, where they go (shown on
// one line, truncated in the middle, R7), and the restart. `installs`: how many members the confirmation installs.
struct ShellSetConfirmNote {
    std::string source;
    std::string folder;
    std::string restart;
};

inline ShellSetConfirmNote shellSetConfirmNote(size_t installs, const std::string &repository, const std::string &folder) {
    ShellSetConfirmNote note;
    note.source = installs == 1 ? "Downloaded from its GitHub release on " + repository +
                                      " and checked against the release's SHA-256 checksum."
                                : "Each is downloaded from its GitHub release on " + repository +
                                      " and checked against that release's SHA-256 checksum.";
    note.folder = "Installs to " + folder + ".";
    note.restart = std::string("foobar2000 then needs a restart to load ") + (installs == 1 ? "it." : "them.");
    return note;
}

// The gate's line while the set runs: "Looking up the latest Album Art release...", then each installer step as
// "Album Art (2 of 3): Downloading" ("Album Art: Downloading" when it is the only one).
inline std::string shellSetLookupText(size_t member) {
    return std::string("Looking up the latest ") + (member < kShellSetSize ? kShellSet[member].displayName : "") +
           " release...";
}

inline std::string shellSetStepText(size_t member, size_t ordinal, size_t count, const std::string &step) {
    std::string text = member < kShellSetSize ? kShellSet[member].displayName : "";
    if (count > 1) text += " (" + std::to_string(ordinal + 1) + " of " + std::to_string(count) + ")";
    return text + ": " + step;
}

// The bar across the whole set (review M4): an installer's unknown fraction stays unknown.
inline double shellSetProgress(size_t ordinal, size_t count, double fraction) {
    if (fraction < 0 || count == 0) return -1;
    return (static_cast<double>(ordinal) + std::min(fraction, 1.0)) / static_cast<double>(count);
}

inline std::string shellSetInstallFailedText(size_t member, const std::string &error) {
    return std::string(member < kShellSetSize ? kShellSet[member].displayName : "A component") +
           " could not be installed: " + (error.empty() ? std::string("unknown error.") : error);
}

// The restart question: "JL Shell 0.2.0 and Album Art 1.2.0 are installed." / "Restart foobar2000 now to load them?"
inline std::string shellSetRestartTitle(const std::vector<ShellSetVersion> &waiting) {
    return shellSetNamesWithVersions(waiting) + (waiting.size() == 1 ? " is installed." : " are installed.");
}

inline std::string shellSetRestartQuestion(const std::vector<ShellSetVersion> &waiting) {
    return waiting.size() == 1 ? "Restart foobar2000 now to load it?" : "Restart foobar2000 now to load them?";
}

// After the restart: the note when every member listed loaded, else the failure naming those that didn't.
inline std::string shellSetInstalledNote(const std::vector<ShellSetVersion> &loaded) {
    return shellSetNamesWithVersions(loaded) + " installed.";
}

inline std::string shellSetNotLoadedText(const std::vector<size_t> &notLoaded) {
    return "Installed, but foobar2000 did not load " + shellSetNames(notLoaded) + ".";
}

// --- The flow (review I1, I5): the manager reports what happened, and does what comes back ---

enum class ShellSetStep {
    LookUp,      // look up `member`'s release
    Confirm,     // the one confirmation, with every lookup's result
    Install,     // install `member`'s release, install `ordinal` of `count`
    AskRestart,  // every release found is installed: the restart question
    Stop,        // nothing to do (no member to install, declined, cancelled): show the state the disk gives
    Fail,        // show `message` until the next click
    Wait,        // nothing now: the step in flight reports back (or the run is over)
};

enum class ShellSetEvent {
    Start,            // the click; the run's `members` are set
    LookupDone,       // the member's release was found
    LookupFailed,     // with the installer's error
    Cancelled,        // the lookup or install in flight stopped on Cancel
    Confirmed,
    Declined,
    InstallDone,
    InstallFailed,    // with the installer's error
    CancelRequested,  // Cancel clicked: the step in flight is asked to stop; whatever it reports, the run stops after it
};

enum class ShellSetPhase { Idle, LookingUp, Confirming, Installing, Ended };

struct ShellSetRun {
    std::vector<size_t> members;            // what the click installs, table order
    std::vector<int> found;                 // per members[i]: -1 not answered yet, 0 no release, 1 a release
    std::vector<std::string> lookupErrors;  // per members[i], when found is 0
    size_t at = 0;                          // members[at] is being looked up or installed
    ShellSetPhase phase = ShellSetPhase::Idle;
    bool cancelRequested = false;
    std::vector<size_t> installed;          // table indices installed in this run
};

struct ShellSetAction {
    ShellSetStep step = ShellSetStep::Wait;
    size_t member = 0;    // LookUp, Install: a table index
    size_t ordinal = 0;   // Install: which install this is, from 0
    size_t count = 0;     // Install: how many this run makes
    std::string message;  // Fail
};

// The next step. Lookups go in table order; a release that isn't found leaves only that member out (review Q1), except
// JL Shell's, which fails the set before anything is downloaded. Installs go in order; a failure stops the rest, and
// members installed before it stay installed. A cancel stops the run once the step in flight reports back, whatever it
// reports (an install already moving its bundle into place finishes, JLComponentInstaller.cancel). Events that don't
// fit the phase are ignored.
inline ShellSetAction shellSetAdvance(ShellSetRun &run, ShellSetEvent event, const std::string &error = std::string()) {
    using Phase = ShellSetPhase;
    using Step = ShellSetStep;
    auto act = [](Step step, size_t member = 0) {
        ShellSetAction action;
        action.step = step;
        action.member = member;
        return action;
    };
    auto end = [&run](Step step, const std::string &message = std::string()) {
        run.phase = Phase::Ended;
        ShellSetAction action;
        action.step = step;
        action.message = message;
        return action;
    };
    auto install = [&run]() {
        ShellSetAction action;
        action.step = Step::Install;
        action.member = run.members[run.at];
        for (size_t i = 0; i < run.members.size(); i++) {
            if (run.found[i] != 1) continue;
            if (i < run.at) action.ordinal++;
            action.count++;
        }
        return action;
    };
    // The next found release from `from` on, or members.size()
    auto nextFound = [&run](size_t from) {
        size_t i = from;
        while (i < run.members.size() && run.found[i] != 1) i++;
        return i;
    };
    const size_t n = run.members.size();
    switch (event) {
        case ShellSetEvent::Start:
            run.found.assign(n, -1);
            run.lookupErrors.assign(n, std::string());
            run.at = 0;
            run.cancelRequested = false;
            run.installed.clear();
            if (n == 0) return end(Step::Stop);
            run.phase = Phase::LookingUp;
            return act(Step::LookUp, run.members[0]);
        case ShellSetEvent::CancelRequested:
            if (run.phase != Phase::Idle && run.phase != Phase::Ended) run.cancelRequested = true;
            return act(Step::Wait);
        case ShellSetEvent::Cancelled:
            if (run.phase != Phase::LookingUp && run.phase != Phase::Installing) return act(Step::Wait);
            return end(Step::Stop);
        case ShellSetEvent::LookupDone:
        case ShellSetEvent::LookupFailed: {
            if (run.phase != Phase::LookingUp) return act(Step::Wait);
            const bool found = event == ShellSetEvent::LookupDone;
            run.found[run.at] = found ? 1 : 0;
            if (!found) run.lookupErrors[run.at] = error.empty() ? std::string(kShellSetLookupFailed) : error;
            if (run.cancelRequested) return end(Step::Stop);
            if (!found && run.members[run.at] == kShellSetShell) return end(Step::Fail, run.lookupErrors[run.at]);
            if (run.at + 1 < n) {
                run.at++;
                return act(Step::LookUp, run.members[run.at]);
            }
            if (nextFound(0) == n) {
                for (const std::string &problem : run.lookupErrors) {
                    if (!problem.empty()) return end(Step::Fail, problem);
                }
                return end(Step::Fail, kShellSetLookupFailed);
            }
            run.phase = Phase::Confirming;
            return act(Step::Confirm);
        }
        case ShellSetEvent::Confirmed:
            if (run.phase != Phase::Confirming) return act(Step::Wait);
            if (run.cancelRequested) return end(Step::Stop);
            run.phase = Phase::Installing;
            run.at = nextFound(0);
            return install();
        case ShellSetEvent::Declined:
            if (run.phase != Phase::Confirming) return act(Step::Wait);
            return end(Step::Stop);
        case ShellSetEvent::InstallDone: {
            if (run.phase != Phase::Installing) return act(Step::Wait);
            run.installed.push_back(run.members[run.at]);
            if (run.cancelRequested) return end(Step::Stop);
            const size_t next = nextFound(run.at + 1);
            if (next == n) return end(Step::AskRestart);
            run.at = next;
            return install();
        }
        case ShellSetEvent::InstallFailed:
            if (run.phase != Phase::Installing) return act(Step::Wait);
            if (run.cancelRequested) return end(Step::Stop);
            return end(Step::Fail, shellSetInstallFailedText(run.members[run.at], error));
    }
    return act(Step::Wait);
}

// --- The resume note (review M5, M7) ---

// In jl_dependency's config domain, which the probe's footprint check reads, apart from the core's single
// jl.dependency.resume slot that Waveform Seekbar uses for BPM Analyzer.
inline constexpr const char *kShellSetResumeKey = "jl.dependency.simplaylist_set";

// The members waiting for a restart, with their versions: "foo_jl_shell 0.2.0;foo_jl_album_art 1.2.0". A version that
// doesn't parse as X.Y.Z is left out, so the text never holds the note's separators.
inline std::string encodeShellSetMembers(const std::vector<ShellSetVersion> &members) {
    std::string text;
    for (const ShellSetVersion &member : members) {
        const jl_dep::Version version = jl_dep::parseVersion(member.second);
        if (member.first >= kShellSetSize || !version.valid) continue;
        if (!text.empty()) text += ";";
        text += std::string(kShellSet[member.first].componentFile) + " " + jl_dep::toString(version);
    }
    return text;
}

// The other way: unknown components, versions that don't parse and repeats are skipped.
inline std::vector<ShellSetVersion> decodeShellSetMembers(const std::string &text) {
    std::vector<ShellSetVersion> out;
    std::istringstream in(text);
    std::string item;
    while (std::getline(in, item, ';')) {
        const size_t space = item.find(' ');
        if (space == std::string::npos) continue;
        const std::string file = item.substr(0, space);
        const jl_dep::Version version = jl_dep::parseVersion(item.substr(space + 1));
        if (!version.valid) continue;
        for (size_t i = 0; i < kShellSetSize; i++) {
            if (file != kShellSet[i].componentFile) continue;
            bool seen = false;
            for (const ShellSetVersion &member : out) seen = seen || member.first == i;
            if (!seen) out.emplace_back(i, jl_dep::toString(version));
        }
    }
    return out;
}

// The core's note format (jl_dep::encodeResume): component foo_jl_shell, the page to reopen, dependent SimPlaylist, the
// members in the version field, the time it was written.
inline std::string encodeShellSetResume(const std::vector<ShellSetVersion> &members, const std::string &pageGuid,
                                        int64_t now) {
    jl_dep::ResumeNote note;
    note.component = kShellComponentFile;
    note.pageGuid = pageGuid;
    note.dependent = kShellDependentName;
    note.version = encodeShellSetMembers(members);
    note.timestamp = now;
    return jl_dep::encodeResume(note);
}

// A note read at `now`, already deleted from the configuration: acted on only when it decodes, SimPlaylist wrote it,
// it is fresh (jl_dep::resumeIsFresh, ten minutes) and it names a member.
inline bool decodeShellSetResume(const std::string &text, int64_t now, std::vector<ShellSetVersion> &members,
                                 std::string &pageGuid) {
    jl_dep::ResumeNote note;
    if (text.empty() || !jl_dep::decodeResume(text, note)) return false;
    if (note.component != kShellComponentFile || note.dependent != kShellDependentName) return false;
    if (!jl_dep::resumeIsFresh(note, now)) return false;
    members = decodeShellSetMembers(note.version);
    pageGuid = note.pageGuid;
    return !members.empty();
}

}  // namespace simplaylist

#pragma GCC visibility pop
