#pragma once
#include "intake/IntakeSetupModel.h"

#include <functional>
#include <string>
#include <utility>
#include <vector>

// What the setup sheet is shown with in the recorded pages (fixtures/setup-sheet.txt): the Mac's test compares the
// window's views with that file, core's the page plan. Both write the lines described there, in the Mac's paths.

namespace setup_cases {
using namespace jl::intake;

struct Case {
    std::string name;
    SetupModel model;
};

inline constexpr double kNow = 1000.0;

inline SetupModel model(SetupPage page, SetupMode mode = SetupMode::Full) {
    SetupModel m;
    m.style = jl::path::Style::Posix;
    m.mode = mode;
    m.page = page;
    m.cliInfo.cli = "0.6.0";
    m.cliInfo.hasCommands = true;
    m.cliInfo.commands = {"scan", "status", "income", "version", "init", "bootstrap", "doctor"};
    m.cliInfo.hasFeatures = true;
    m.cliInfo.features = {"bootstrap-safe"};
    m.spec.income = {{"incoming", "/Users/x/Music/incoming", "web"}, {"shared", "/Users/x/Music/shared/", "soulseek"}};
    m.spec.library = "/Volumes/tunes/library";
    m.spec.journalPath = "/Volumes/tunes/music.meta/intake-journal.ndjson";
    m.rulesDir = "/Volumes/tunes/music.meta/rules";
    m.savedRulesDir = m.rulesDir;
    m.incomeFolders = {"/Users/x/Music/incoming"};
    return m;
}

inline void answered(SetupModel &m, bool ok) {
    m.dryRun.resultKey = dryRunKey(m.spec, m.rulesDir, m.style);
    m.dryRun.resultOk = ok;
    if (ok) m.dryRun.result.files = {m.rulesDir + "/income.yaml", m.rulesDir + "/styles.yaml"};
    else m.dryRun.errorLines = {"The first reason.", "The second reason."};
}

inline std::vector<Case> all() {
    std::vector<Case> cases;
    const auto add = [&](const char *name, SetupModel m, const std::function<void(SetupModel &)> &change = {}) {
        if (change) change(m);
        cases.push_back({name, std::move(m)});
    };
    constexpr auto kMaps = SetupMode::MapsOnly;

    add("checking", model(SetupPage::Checking));
    add("checking, maps only", model(SetupPage::Checking, kMaps));
    add("check failed", model(SetupPage::CheckFailed), [](SetupModel &m) { m.checkFailedText = "It can't run."; });

    add("requirements, running", model(SetupPage::Requirements), [](SetupModel &m) { m.doctorRunning = true; });
    add("requirements, failed", model(SetupPage::Requirements), [](SetupModel &m) { m.doctorError = "no answer"; });
    add("requirements, found", model(SetupPage::Requirements), [](SetupModel &m) {
        m.doctorDone = true;
        m.findings = {{"python", DoctorState::Found, "Python", "3.13 at /usr/bin/python3"},
                      {"beets", DoctorState::Missing, "beets", "beets not found."},
                      {"mutagen", DoctorState::Problem, "mutagen", "Too old."},
                      {"shim_override", DoctorState::Info, "Shim", "Set by you."}};
    });

    add("income", model(SetupPage::Income));
    add("income, none", model(SetupPage::Income), [](SetupModel &m) { m.spec.income.clear(); });
    add("income, problems", model(SetupPage::Income), [](SetupModel &m) {
        m.spec.income = {{"", "/Users/x/a", "web"}, {"b", "b", "vinyl"}, {"c", "/Users/x/c", "manual"}};
        m.diskProblems = {{SetupField::Income, 2, "Not found, or not a folder."}, {SetupField::Library, -1, "Not here."}};
    });
    add("income, disk check", model(SetupPage::Income), [](SetupModel &m) { m.diskChecking = true; });
    add("income, no doctor", model(SetupPage::Income), [](SetupModel &m) { m.cliInfo.commands.pop_back(); });

    add("library", model(SetupPage::Library));
    add("library, empty", model(SetupPage::Library), [](SetupModel &m) { m.spec.library.clear(); });
    add("library, two folders", model(SetupPage::Library), [](SetupModel &m) { m.spec.hiresLibrary = "/Volumes/tunes/hires"; });
    add("library, problems", model(SetupPage::Library), [](SetupModel &m) {
        m.spec.library = "library";
        m.spec.hiresLibrary = "/Volumes/tunes/../hires";
        m.diskProblems = {{SetupField::HiresLibrary, -1, "The volume tunes is not mounted."}};
    });
    add("library, maps only", model(SetupPage::Library, kMaps));
    add("library, maps only, over an income folder", model(SetupPage::Library, kMaps),
        [](SetupModel &m) { m.spec.library = "/Users/x/Music"; });

    add("journal", model(SetupPage::Journal));
    add("journal, empty", model(SetupPage::Journal), [](SetupModel &m) { m.spec.journalPath.clear(); });
    add("journal, a folder", model(SetupPage::Journal),
        [](SetupModel &m) { m.diskProblems = {{SetupField::Journal, -1, "This is a folder; the journal is a file."}}; });

    add("rules, before the check", model(SetupPage::Rules));
    add("rules, checking", model(SetupPage::Rules), [](SetupModel &m) { m.dryRun.running = true; });
    add("rules, still checking", model(SetupPage::Rules), [](SetupModel &m) { m.dryRun.running = m.dryRun.slow = true; });
    add("rules, fine", model(SetupPage::Rules), [](SetupModel &m) {
        m.spec.hiresLibrary = "/Volumes/tunes/hires/";
        m.autoScanOn = false;
        answered(m, true);
    });
    add("rules, refused", model(SetupPage::Rules), [](SetupModel &m) { answered(m, false); });
    add("rules, an old answer", model(SetupPage::Rules), [](SetupModel &m) {
        answered(m, false);
        m.rulesDir += "2";
    });
    add("rules, checked again", model(SetupPage::Rules), [](SetupModel &m) {
        answered(m, false);
        m.dryRun.running = true;
    });
    add("rules, inside the library", model(SetupPage::Rules), [](SetupModel &m) {
        m.rulesDir = m.spec.library + "/rules";
        answered(m, false);
    });
    add("rules, no folder", model(SetupPage::Rules), [](SetupModel &m) { m.rulesDir = "/"; });
    add("rules, busy", model(SetupPage::Rules), [](SetupModel &m) {
        answered(m, true);
        m.create.errorLines = {"Intake is busy (a scan). Try again when it ends."};
    });
    for (const auto &[name, phase] : {std::pair{"rules, creating", CreatePhase::Running},
                                      std::pair{"rules, creating for long", CreatePhase::Reported},
                                      std::pair{"rules, not created", CreatePhase::Failed}}) {
        add(name, model(SetupPage::Rules), [phase = phase](SetupModel &m) {
            m.create.phase = phase;
            if (phase != CreatePhase::Failed) answered(m, true);
            else m.create.errorLines = {"It could not be written."};
        });
    }
    add("rules, not created, checked again", model(SetupPage::Rules), [](SetupModel &m) {
        m.create.phase = CreatePhase::Failed;
        m.create.errorLines = {"It could not be written."};
        answered(m, false);
    });
    add("rules, not created, being checked", model(SetupPage::Rules), [](SetupModel &m) {
        m.create.phase = CreatePhase::Failed;
        m.create.errorLines = {"It could not be written."};
        answered(m, false);
        m.dryRun.running = true;
    });

    const auto created = [](SetupModel &m) {
        m.create.phase = CreatePhase::Done;
        m.create.folder = m.rulesDir;
        m.build.layoutLines = {"/Volumes/tunes/library: [A], [B]", "/Volumes/tunes/hires: No folders found."};
    };
    const auto afterCreate = [&](const char *name, const std::function<void(SetupModel &)> &change) {
        add(name, model(SetupPage::Maps), [&](SetupModel &m) {
            created(m);
            change(m);
        });
    };
    afterCreate("maps", [](SetupModel &) {});
    afterCreate("maps, reading", [](SetupModel &m) { m.build.layoutReading = true; });
    afterCreate("maps, waiting", [](SetupModel &m) {
        m.build.blocker = "a scan";
        m.create.turnedOnBundled = m.create.mapsKept = true;
    });
    afterCreate("maps, building", [](SetupModel &m) {
        m.build.phase = BuildPhase::Running;
        m.build.startedAt = kNow - 130;
    });
    afterCreate("maps, built", [](SetupModel &m) {
        m.build.phase = BuildPhase::Finished;
        m.build.result = {true, "Maps built.", "/Volumes/tunes/music.meta/rules/names.md", MapsButtons::Done, true};
    });
    afterCreate("maps, not built", [](SetupModel &m) {
        m.build.phase = BuildPhase::Finished;
        m.build.result.text = "They could not be built.";
    });
    add("maps only", model(SetupPage::Maps, kMaps));
    add("maps only, problems", model(SetupPage::Maps, kMaps), [](SetupModel &m) {
        m.spec.library = "/Users/x/Music";
        m.savedRulesDir = "/Users/x/Music/rules";
    });
    add("maps only, not built", model(SetupPage::Maps, kMaps), [](SetupModel &m) {
        m.build.phase = BuildPhase::Finished;
        m.build.result.text = "They could not be built.";
    });

    add("done", model(SetupPage::Done), created);
    add("done, the bundled CLI", model(SetupPage::Done), [&](SetupModel &m) {
        created(m);
        m.autoScanOn = false;
        m.create.turnedOnBundled = m.create.mapsKept = true;
    });
    return cases;
}

// --- the lines of a page ---

inline std::string inQuotes(const std::string &s) {
    std::string out = "\"";
    for (const char c : s) out += c == '\n' ? std::string("\\n") : std::string(1, c);
    return out + "\"";
}

}  // namespace setup_cases
