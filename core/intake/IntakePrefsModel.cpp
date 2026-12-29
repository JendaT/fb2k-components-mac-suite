//
//  IntakePrefsModel.cpp
//  foo_jl_intake
//

#include "intake/IntakePrefsModel.h"

#include <utility>

#include "intake/IntakeLog.h"
#include "intake/IntakeSettings.h"

JL_COMPONENT_BEGIN(intake)

namespace {

IntakeRgba defaultTint(std::size_t slot) {
    return tintOf(IntakePalette(), kTintSlots[slot]);
}

// With "\r\n" and a lone "\r" as "\n", which parseFolderLines takes alike.
std::string unifiedLineEnds(std::string_view typed) {
    std::string out;
    for (std::size_t i = 0; i < typed.size(); i++) {
        if (typed[i] == '\r' && i + 1 < typed.size() && typed[i + 1] == '\n') continue;
        out += typed[i] == '\r' ? '\n' : typed[i];
    }
    return out;
}

}  // namespace

PrefsModel::PrefsModel(PrefsHost host, PrefsView &view)
    : host_(std::move(host)),
      view_(view),
      page_(prefsPage(host_.defaultLogLevel, host_.style)),
      disk_(std::make_shared<const PrefsDisk>(host_.disk)),
      lane_(host_.executor->makeLane("com.foobar2000.intake.prefs-checks", Priority::Default)),
      saved_{{PrefsPart::CliPath, config::kCliPath, false, {}},
             {PrefsPart::BunPath, config::kBunPath, false, {}},
             {PrefsPart::RulesFolder, config::kRulesDir, false, {}},
             {PrefsPart::WatchedFolders, config::kWatchFolders, true, {}},
             {PrefsPart::ShareLinks, config::kShareLinks, true, {}}} {}

// --- the page ---

void PrefsModel::load() {
    loadSettings();
    refreshAll();
}

void PrefsModel::refreshAll() {
    refreshWatchedFolders();
    refreshShareLinks();
    refreshPathNotes();
    refreshStatus();
}

void PrefsModel::willAppear() {
    shown_ = true;
    if (std::exchange(rereadPending_, false)) reread();
    // The requirements are checked again when the page is shown again, but
    // not the first time: load() has just run doctor.
    if (shownBefore_) doctorKey_.reset();
    shownBefore_ = true;
    refreshStatus();
    refreshPathNotes();
    // The mount agent may have pointed a link elsewhere meanwhile.
    refreshShareLinks();
}

void PrefsModel::didDisappear() {
    shown_ = false;
}

void PrefsModel::settingsWrittenBySetup() {
    if (shown_) {
        rereadPending_ = false;
        reread();
    } else {
        rereadPending_ = true;
    }
}

void PrefsModel::statusChanged() {
    refreshStatus();
    showPathNotes();  // with the version of the CLI that answers now
    refreshSetupProbes();
}

void PrefsModel::reread() {
    logDebug("prefs: settings changed by the setup flow; fields read again");
    load();
}

// --- settings ---

std::string PrefsModel::setting(const char *key) const {
    return trimmedSetting(host_.settings->getString(config::storedKey(key), ""));
}

bool PrefsModel::useBundled() const {
    return host_.settings->getInt(config::storedKey(config::kUseBundledCli), 0) != 0;
}

void PrefsModel::loadSettings() {
    bool ownCli = false;
    for (Saved &s : saved_) {
        // A list is stored as typed; its lines are cleaned where they are used.
        s.value = shownText(s.list ? host_.settings->getString(config::storedKey(s.key), "") : setting(s.key));
        if (s.part == PrefsPart::CliPath || s.part == PrefsPart::BunPath) ownCli = ownCli || !s.value.empty();
    }
    view_.setOn(PrefsPart::OwnCli, ownCli);
    for (const Saved &s : saved_) view_.setTyped(s.part, s.value);
    for (const PrefsCard &card : page_.cards) {
        for (const PrefsItem &i : card.items) {
            if (i.kind == PrefsItem::Kind::Toggle) {
                view_.setOn(i.part, storedSetting(i.row, *host_.settings) != 0);
            } else if (i.kind == PrefsItem::Kind::Choice) {
                view_.setChoice(i.part, static_cast<std::size_t>(storedSetting(i.row, *host_.settings)));
            }
        }
    }
    useBundledShown_ = useBundled();
    loadTints();
}

// Off shows the default colour, so that taking the tick out brings it back.
void PrefsModel::loadTints() {
    tintTimer_.reset();
    pendingTintMask_ = 0;
    savedTints_ = config::loadPalette(*host_.settings);
    for (std::size_t slot = 0; slot < kTintSlotCount; slot++) {
        const IntakeRgba value = tintOf(savedTints_, kTintSlots[slot]);
        view_.setTint(slot, value == 0 ? defaultTint(slot) : value);
        view_.setTintOff(slot, value == 0);
    }
}

bool PrefsModel::saveTyped(PrefsPart part, std::string value) {
    for (Saved &s : saved_) {
        if (s.part != part || s.value == value) continue;
        // An edit control there changes the line ends by itself.
        if (s.list && host_.style == path::Style::Windows && unifiedLineEnds(s.value) == unifiedLineEnds(value)) {
            continue;
        }
        host_.settings->setString(config::storedKey(s.key), value);
        s.value = std::move(value);
        return true;
    }
    return false;
}

void PrefsModel::save() {
    bool changed = writeTints();
    bool pathsChanged = false;
    for (const Saved &s : saved_) {
        std::string value = view_.typed(s.part);
        if (!s.list) value = std::string(text::trim(value));
        if (!saveTyped(s.part, std::move(value))) continue;
        changed = true;
        pathsChanged = pathsChanged || !s.list;
    }
    if (pathsChanged) refreshPathNotes();
    if (changed) host_.settingsChanged();
}

void PrefsModel::resetAll() {
    // An edit that ended later would be written again.
    view_.finishEditing();
    for (std::size_t slot = 0; slot < kTintSlotCount; slot++) view_.closeColourPicker(slot);
    bool changed = false;
    const auto reset = [&](const char *key) {
        if (host_.settings->presence(config::storedKey(key)) == SettingsStore::Presence::Absent) return;
        host_.resetSetting(key);
        changed = true;
    };
    for (const PrefsCard &card : page_.cards) {
        for (const PrefsItem &i : card.items) {
            if (!i.row.key.empty()) reset(i.row.key.c_str() + std::string_view(config::kPrefix).size());
        }
    }
    for (const TintSlot slot : kTintSlots) reset(tintKey(slot));
    load();
    if (changed) host_.settingsChanged();
}

void PrefsModel::commitEdits() {
    view_.finishEditing();
    save();
}

// --- the controls ---

void PrefsModel::listEdited(PrefsPart part) {
    if (part == PrefsPart::WatchedFolders) refreshWatchedFolders();
    if (part == PrefsPart::ShareLinks) refreshShareLinks();
}

void PrefsModel::editingEnded(PrefsPart part) {
    const PrefsItem *item = page_.find(part);
    if (item && item->kind == PrefsItem::Kind::Path) {
        const std::string typed = view_.typed(part);
        const std::string clean(text::trim(typed));
        if (clean != typed) view_.setTyped(part, clean);
    }
    save();
}

void PrefsModel::switched(PrefsPart part, bool on) {
    const PrefsItem *item = page_.find(part);
    if (!item || item->kind != PrefsItem::Kind::Toggle) return;
    changeSetting(item->row, *host_.settings, on ? 1 : 0);
    if (part == PrefsPart::UseBundled) {
        useBundledShown_ = on;
        refreshPathNotes();
        refreshSetupSection();
    }
    host_.settingsChanged();
}

void PrefsModel::picked(PrefsPart part, std::size_t index) {
    const PrefsItem *item = page_.find(part);
    if (!item || index >= item->row.choices.size()) return;
    changeSetting(item->row, *host_.settings, static_cast<double>(item->row.choices[index].first));
    host_.settingsChanged();
}

void PrefsModel::pressed(PrefsPart part) {
    switch (part) {
        case PrefsPart::Requirements: runDoctor(); break;
        case PrefsPart::RulesSetup: openRulesSection(); break;
        case PrefsPart::TestCli: testCli(); break;
        case PrefsPart::Reload: reload(); break;
        case PrefsPart::ResetColours: resetTints(); break;
        default: break;
    }
}

PrefsChooser PrefsModel::chooser(PrefsPart part) {
    return prefsChooser(part, view_.typed(part), host_.home, host_.style);
}

void PrefsModel::chosen(PrefsPart part, const std::string &path) {
    view_.setTyped(part, path);
    save();
}

// --- hints ---

template <class Ask, class Answer> void PrefsModel::check(std::uint64_t &current, Ask ask, Answer answer) {
    const std::uint64_t run = ++current;
    auto done = life_.guard([run, &current, answer = std::move(answer)](const auto &made) {
        if (run == current) answer(made);
    });
    lane_->post([ask = std::move(ask), done = std::move(done), executor = host_.executor]() mutable {
        executor->postMain([made = ask(), done = std::move(done)]() mutable { done(made); });
    });
}

void PrefsModel::refreshPathNotes() {
    const auto field = [this](PrefsPart part) { return std::string(text::trim(view_.typed(part))); };
    const PathFields fields{field(PrefsPart::CliPath), field(PrefsPart::BunPath), field(PrefsPart::RulesFolder)};
    check(
        pathCheck_,
        [fields, bundled = host_.bundledCli().path, environment = host_.environment(), disk = disk_,
         style = host_.style] { return pathChecks(fields, bundled, environment, *disk, style); },
        [this](const PathChecks &checks) {
            pathChecks_ = checks;
            showPathNotes();
        });
    refreshSetupProbes();
}

void PrefsModel::showPathNotes() {
    if (!pathChecks_) return;
    const LoaderStatus status = host_.status();
    const std::string own = status.cliSource == CliSource::Override ? status.cliInfo.cli : std::string();
    const PathNotes n = pathNotes(*pathChecks_, host_.bundledCli().version, own, useBundledShown_, host_.style);
    view_.setWords(PrefsPart::UseBundled, n.bundled);
    view_.setWords(PrefsPart::CliPath, n.cli);
    view_.setPrompt(PrefsPart::BunPath, n.bunPrompt);
    view_.setWords(PrefsPart::BunPath, n.bun);
    view_.setWords(PrefsPart::RulesFolder, n.rules);
}

void PrefsModel::refreshSetupProbes() {
    check(
        probeCheck_,
        [rulesDir = setting(config::kRulesDir), cliChosen = !setting(config::kCliPath).empty() || useBundled(),
         bundled = host_.bundledCli().path, disk = disk_,
         style = host_.style] { return setupProbes(rulesDir, cliChosen, bundled, *disk, style); },
        [this](const SetupProbes &probes) {
            probes_ = probes;
            refreshSetupSection();
        });
}

void PrefsModel::refreshSetupSection() {
    const LoaderStatus status = host_.status();
    RulesCardInput in;
    in.loaderState = status.state;
    in.noCliReason = status.noCliReason;
    in.cliInfo = status.cliInfo;
    in.rulesError = status.rulesError;
    in.setupBusy = host_.setupBusy();
    in.setupBusyText = host_.setupBusyText();
    in.cliPath = setting(config::kCliPath);
    in.useBundledCli = useBundled();
    in.savedRulesDir = setting(config::kRulesDir);
    if (probes_) {
        in.bundledPresent = probes_->bundledPresent;
        if (probes_->rulesDir == in.savedRulesDir) {
            in.rulesFound = probes_->rulesFound;
            in.maps = probes_->maps;
        }
    }
    in.home = host_.home;
    in.style = host_.style;
    rulesState_ = rulesCardState(in);
    view_.setRulesSection(rulesSection(rulesState_, host_.style));
}

void PrefsModel::showNote(PrefsPart part, const PrefsListNote &note) {
    view_.setMarks(part, note.marks);
    view_.setWords(part, note.note);
}

void PrefsModel::refreshWatchedFolders() {
    showNote(PrefsPart::WatchedFolders, watchedFoldersNote(view_.typed(PrefsPart::WatchedFolders), host_.style));
}

void PrefsModel::refreshShareLinks() {
    check(
        linkCheck_,
        [typed = view_.typed(PrefsPart::ShareLinks), disk = disk_, style = host_.style] {
            return shareLinkFlags(typed, *disk, style);
        },
        // The box still has the lines that the flags were made from: every
        // edit starts a newer check.
        [this](const std::vector<ShareLinkFlag> &flags) {
            showNote(PrefsPart::ShareLinks, shareLinksNote(view_.typed(PrefsPart::ShareLinks), flags));
        });
}

// --- setup ---

// While the CLI has not answered `version` yet, no call.
void PrefsModel::refreshRequirements() {
    const LoaderStatus status = host_.status();
    const std::string cliPath = setting(config::kCliPath);
    const bool bundled = useBundled();
    const bool chosen = !cliPath.empty() || bundled;
    if (chosen && status.cliInfo.cli.empty() && !status.cliInfo.hasCommands) {
        doctorKey_.reset();
        ++doctorRun_;
        view_.setRequirements(status.state == LoaderState::Loading ? requirementsRunning()
                                                                   : requirementsNotRun(kDoctorNoCliText));
        return;
    }
    const std::string key = chosen ? cliPath + "|" + (bundled ? "1" : "0") + "|" + status.cliInfo.cli + "|" +
                                         (doctorListed(status.cliInfo) ? "1" : "0")
                                   : "none";
    if (doctorKey_ == key) return;
    doctorKey_ = key;
    runDoctor();
}

void PrefsModel::runDoctor() {
    const std::uint64_t run = ++doctorRun_;
    view_.setRequirements(requirementsRunning());
    host_.doctor(life_.guard([this, run](const DoctorReply &reply) {
        if (run != doctorRun_) return;
        view_.setRequirements(!reply.notRun.empty()  ? requirementsNotRun(reply.notRun)
                              : !reply.error.empty() ? requirementsFailed(reply.error)
                                                     : requirementsFound(reply.findings));
    }));
}

void PrefsModel::openRulesSection() {
    const RulesCardState state = rulesState_;
    if (state.button == RulesCardButton::None) return;
    if (state.button == RulesCardButton::ShowInFinder) {
        if (!state.revealPath.empty()) view_.reveal(state.revealPath);
        return;
    }
    // Saves the fields first, so that no stale one overwrites what the sheet
    // writes. A rules folder or CLI path that wasn't saved yet changes what
    // the card offers: then it is made anew and nothing opens.
    const std::string rulesBefore = setting(config::kRulesDir);
    const std::string cliBefore = setting(config::kCliPath);
    commitEdits();
    if (setting(config::kRulesDir) != rulesBefore || setting(config::kCliPath) != cliBefore) {
        refreshSetupProbes();
        refreshSetupSection();
        return;
    }
    SetupDefaults defaults;
    defaults.rulesDir = state.setUpFolder;
    std::string why;
    if (!view_.openSetup(state.button == RulesCardButton::SetUp ? SetupMode::Full : SetupMode::MapsOnly, defaults,
                         why)) {
        logInfo("setup: the sheet did not open: " + why);
        view_.beep();
    }
}

// --- status ---

void PrefsModel::refreshStatus() {
    const LoaderStatus status = host_.status();
    const PrefsStatusValues v = prefsStatusValues(status);
    view_.setWords(PrefsPart::State, v.state);
    view_.setWords(PrefsPart::CliVersion, v.cliVersion);
    view_.setWords(PrefsPart::Releases, v.releases);
    view_.setWords(PrefsPart::LastError, v.lastError);
    const IncomeDisplay income = incomeDisplay(status);
    view_.setIncome(prefsIncomeRows(income));
    view_.setWords(PrefsPart::IncomeNote, shownText(income.note));
    refreshSetupSection();
    refreshRequirements();
}

void PrefsModel::testCli() {
    commitEdits();
    view_.setTesting(true);
    view_.setWords(PrefsPart::Result, PrefsWords("Running intake version…"));
    host_.testCli(life_.guard([this](bool ok, const std::string &line) {
        view_.setTesting(false);
        view_.setWords(PrefsPart::Result,
                       PrefsWords("Test CLI: " + shownText(line), ok ? PrefsTone::Good : PrefsTone::Error));
    }));
}

void PrefsModel::reload() {
    commitEdits();
    // Only the latest click reports.
    const std::uint64_t run = ++reloadRun_;
    view_.setWords(PrefsPart::Result, PrefsWords("Reloading…"));
    host_.reload(life_.guard([this, run](const LoaderStatus &status) {
        if (run != reloadRun_) return;
        view_.setWords(PrefsPart::Result,
                       PrefsWords(status.state == LoaderState::Stopped ? "Not running." : "Reload finished."));
        refreshStatus();
    }));
}

// --- row colours ---

void PrefsModel::tintPicked(std::size_t slot) {
    if (slot >= kTintSlotCount) return;
    const std::uint32_t bit = 1u << slot;
    const std::optional<IntakeRgba> colour = view_.tint(slot);
    if (!colour) {
        // Not one that can be stored: the one before stays, and shows.
        const IntakeRgba kept = tintOf(pendingTintMask_ & bit ? pendingTints_ : savedTints_, kTintSlots[slot]);
        view_.setTint(slot, kept != 0 ? kept : defaultTint(slot));
        return;
    }
    jl::intake::setTint(pendingTints_, kTintSlots[slot], *colour);
    pendingTintMask_ |= bit;
    tintTimer_ = host_.executor->after(kTintWriteDelay, [this] { flushTints(); }, WhileTracking::Wait);
}

void PrefsModel::flushTints() {
    if (writeTints()) host_.settingsChanged();
}

// Black without any opacity is 0, which means no tint: the page shows it so.
bool PrefsModel::writeTints() {
    tintTimer_.reset();
    bool wrote = false;
    for (std::size_t slot = 0; slot < kTintSlotCount; slot++) {
        if (!(pendingTintMask_ & (1u << slot))) continue;
        const IntakeRgba value = tintOf(pendingTints_, kTintSlots[slot]);
        if (value == 0) {
            view_.closeColourPicker(slot);
            view_.setTint(slot, defaultTint(slot));
            view_.setTintOff(slot, true);
        }
        if (value == tintOf(savedTints_, kTintSlots[slot])) continue;
        host_.settings->setInt(config::storedKey(tintKey(kTintSlots[slot])), static_cast<std::int64_t>(value));
        jl::intake::setTint(savedTints_, kTintSlots[slot], value);
        wrote = true;
    }
    pendingTintMask_ = 0;
    return wrote;
}

void PrefsModel::tintSwitchedOff(std::size_t slot, bool off) {
    if (slot >= kTintSlotCount) return;
    // The others' colours go first; this one's is replaced.
    pendingTintMask_ &= ~(1u << slot);
    bool changed = writeTints();
    IntakeRgba value = 0;
    if (off) {
        view_.closeColourPicker(slot);
    } else {
        value = view_.tint(slot).value_or(0);
        if (value == 0) value = defaultTint(slot);
        view_.setTint(slot, value);
    }
    view_.setTintOff(slot, off);
    if (value != tintOf(savedTints_, kTintSlots[slot])) {
        host_.settings->setInt(config::storedKey(tintKey(kTintSlots[slot])), static_cast<std::int64_t>(value));
        jl::intake::setTint(savedTints_, kTintSlots[slot], value);
        changed = true;
    }
    if (changed) host_.settingsChanged();
}

void PrefsModel::resetTints() {
    for (std::size_t slot = 0; slot < kTintSlotCount; slot++) view_.closeColourPicker(slot);
    for (const TintSlot slot : kTintSlots) host_.resetSetting(tintKey(slot));
    const bool changed = !(savedTints_ == IntakePalette());
    loadTints();
    if (changed) host_.settingsChanged();
}

JL_COMPONENT_END
