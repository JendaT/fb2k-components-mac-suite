//
//  WelcomeFlow.cpp
//  foo_simplaylist_mac
//

#include "WelcomeFlow.h"

#include "ConfigKeys.h"
#include "common/UiMetrics.h"

JL_COMPONENT_BEGIN(simplaylist)

namespace {

const char *keyOf(WelcomeKey key) {
    switch (key) {
        case WelcomeKey::DisplayStyle:
            return simplaylist_config::kDisplayStyle;
        case WelcomeKey::DisplaySize:
            return simplaylist_config::kDisplaySize;
        case WelcomeKey::GridTileSize:
            return simplaylist_config::kGridTileSize;
        case WelcomeKey::WelcomeSeen:
            return simplaylist_config::kWelcomeSeen;
    }
    return "-";
}

const char *viaWord(WelcomeVia via) {
    switch (via) {
        case WelcomeVia::Key:
            return "key";
        case WelcomeVia::Button:
            return "button";
        case WelcomeVia::Quit:
            return "quit";
        case WelcomeVia::Window:
            return "window";
    }
    return "-";
}

const char *stepWord(WelcomeStep step) {
    switch (step) {
        case WelcomeStep::Quitting:
            return "quitting";
        case WelcomeStep::Answered:
            return "answered";
        case WelcomeStep::Showing:
            return "showing";
        case WelcomeStep::NoPanel:
            return "no_panel";
        case WelcomeStep::Hidden:
            return "hidden";
        case WelcomeStep::Busy:
            return "busy";
        case WelcomeStep::Show:
            break;
    }
    return "-";
}

double rowHeightOf(int64_t size) { return (double)jl::ui::rowHeight(static_cast<jl::ui::SizeVariant>(size)); }

int64_t readInt(SettingsStore &settings, const char *key, int64_t fallback) {
    return settings.getInt(simplaylist_config::getFullKey(key), fallback);
}

}  // namespace

int64_t WelcomeFlow::seen() { return readInt(m_settings, simplaylist_config::kWelcomeSeen, 0); }

// As the panels read them. No Browsing switch.
WelcomeStored WelcomeFlow::readStored() {
    WelcomeStored stored;
    stored.displayStyle = readInt(m_settings, simplaylist_config::kDisplayStyle, simplaylist_config::kDefaultDisplayStyle);
    stored.displaySize = readInt(m_settings, simplaylist_config::kDisplaySize, simplaylist_config::kDefaultDisplaySize);
    stored.gridTileSize = readInt(m_settings, simplaylist_config::kGridTileSize, simplaylist_config::kDefaultGridTileSize);
    return stored;
}

bool WelcomeFlow::landed() {
    switch (m_phase) {
        case Phase::Finished:
            return false;
        case Phase::Unchecked: {
            const bool quitting = m_gate.isShuttingDown();
            if (quitting || welcomeAnswered(seen())) {  // the one read an answered profile pays
                m_host.note("welcome_check", quitting ? "reason=quitting" : "reason=answered");
                finish();
                return false;
            }
            m_phase = Phase::Waiting;
            m_host.watch();
            m_host.note("welcome_check", "reason=scheduled");
            schedule(kFirstCheckDelay);
            return true;
        }
        case Phase::Waiting:
            schedule(kRecheckDelay);
            return true;
        case Phase::Showing:
            return true;
    }
    return false;
}

// One check due at a time, while waiting.
void WelcomeFlow::schedule(Millis delay) {
    if (m_phase != Phase::Waiting || m_checkPending) return;
    m_checkPending = true;
    m_check = m_executor.after(delay, [this] {
        m_checkPending = false;
        m_host.guarded("The welcome sheet's check", [this] { check(); });
    });
}

void WelcomeFlow::check() {
    if (m_phase != Phase::Waiting) return;
    WelcomeSituation situation;
    situation.quitting = m_gate.isShuttingDown();
    situation.welcomeSeen = situation.quitting ? 0 : seen();
    situation.sheetUp = m_sheetUp;
    situation.appModal = m_host.appModal();
    situation.panels = m_host.panels();
    const WelcomeStepResult result = welcomeStep(situation);
    if (result.step != WelcomeStep::Show) {
        m_host.note("welcome_check", std::string("reason=") + stepWord(result.step));
        if (result.step == WelcomeStep::Quitting || result.step == WelcomeStep::Answered) finish();
        return;
    }
    if (!result.panel || *result.panel >= situation.panels.size()) return;
    const size_t panel = *result.panel;
    const WelcomeStored stored = readStored();
    m_phase = Phase::Showing;
    const std::string shown = "kind=auto " + m_host.panelNote(panel) + " panels=" + std::to_string(situation.panels.size()) +
                              " chosen=" + std::to_string(panel);
    const auto begin = [this, panel](const WelcomeValues &preselected) { m_host.beginOnPanel(panel, preselected); };
    // One that couldn't begin has written nothing, and tries again next launch.
    if (!attach(begin, stored, situation.welcomeSeen, false, shown)) finish();
}

bool WelcomeFlow::attach(const Begin &begin, const WelcomeStored &stored, int64_t seen, bool fromPreferences,
                         const std::string &shown) {
    const WelcomeValues preselected = welcomePreselection(stored);
    m_sheetUp = true;
    m_fromPreferences = fromPreferences;
    m_stored = stored;
    m_seen = seen;
    m_preview = WelcomePreview{};
    m_host.note("welcome_shown", shown + " pre_style=" + std::to_string(preselected.style) +
                                     " pre_size=" + std::to_string(welcomeSizeValue(preselected)) +
                                     " size_key=" + keyOf(welcomeSizeControl(preselected.style).key));
    if (m_host.guarded("Showing the welcome sheet", [&] { begin(preselected); }) || !m_sheetUp) return true;
    m_sheetUp = false;
    m_fromPreferences = false;
    m_host.sheetGone();
    m_host.note("welcome_end", "outcome=closed via=exception writes=- readback=-");
    return false;
}

void WelcomeFlow::changed(const WelcomeValues &values) {
    if (!m_sheetUp || m_gate.isShuttingDown()) return;
    const PreviewLook look = welcomePreviewLook(values, m_stored, rowHeightOf);
    if (m_preview.change(look)) m_host.preview(look);
}

void WelcomeFlow::endPreviews(const std::optional<WelcomePreviewEnd> &end) {
    if (end) m_host.endPreviews(*end == WelcomePreviewEnd::Keep);
}

void WelcomeFlow::tell(const std::vector<Told> &told) {
    for (const Told &one : told) m_host.guarded("Preferences after the welcome sheet", one);
}

void WelcomeFlow::ended(WelcomeOutcome outcome, const WelcomeValues &values, WelcomeVia via) {
    if (!m_sheetUp) return;
    m_sheetUp = false;
    const bool fromPreferences = std::exchange(m_fromPreferences, false);
    const std::vector<Told> told = std::exchange(m_told, {});
    m_host.sheetGone();

    const bool quitting = m_gate.isShuttingDown();
    const std::optional<WelcomePreviewEnd> previewEnd = m_preview.end(outcome, quitting);
    if (outcome == WelcomeOutcome::Closed || quitting) {
        if (quitting) via = WelcomeVia::Quit;
        // At the quit this comes before the panels save their positions.
        endPreviews(previewEnd);
        m_host.note("welcome_end", std::string("outcome=closed via=") + viaWord(via) + " writes=- readback=-");
        if (via == WelcomeVia::Quit) {
            finish();
            return;
        }
        // Its window went. The automatic one may show again on a window that's left; Preferences' leaves that one's watch as
        // it was, and if it was waiting for this sheet to end, it looks again.
        if (!fromPreferences) m_phase = Phase::Waiting;
        schedule(kFirstCheckDelay);
        tell(told);
        return;
    }

    WelcomeWritePlan plan = welcomeWrites(outcome, values, m_stored, m_seen);
    m_host.amend(plan, outcome, m_stored);
    const Run run = write(plan);
    // After Done the panels were told of the change inside the write, and kept the look over what is now stored.
    endPreviews(previewEnd);
    finish();

    if (outcome == WelcomeOutcome::Done) m_host.say(welcomeDoneSummary(run.made));
    if (run.unconfirmed) {
        m_host.say(std::string(keyOf(run.unconfirmed->key)) + " didn't read back as written; the sheet shows again next launch");
    }
    std::string written;
    const auto add = [&written](const WelcomeWrite &write) { written += (written.empty() ? "" : ",") + std::string(keyOf(write.key)); };
    for (const WelcomeWrite &write : run.made) add(write);
    if (run.unconfirmed) add(*run.unconfirmed);
    m_host.note("welcome_end", std::string("outcome=") + (outcome == WelcomeOutcome::Done ? "done" : "skip") + " via=" +
                                   viaWord(via) + " writes=" + (written.empty() ? "-" : written) +
                                   " readback=" + (run.unconfirmed ? keyOf(run.unconfirmed->key) : "ok"));
    tell(told);
}

// In order, each read back, stopping at the first that doesn't. No playlist call.
WelcomeFlow::Run WelcomeFlow::write(const WelcomeWritePlan &plan) {
    Run run;
    bool displayWritten = false;
    m_host.transaction([&] {
        for (const WelcomeWrite &write : plan.writes) {
            const std::string key = simplaylist_config::getFullKey(keyOf(write.key));
            displayWritten = displayWritten || write.key != WelcomeKey::WelcomeSeen;
            m_settings.setInt(key, write.value);
            if (m_settings.getInt(key, write.value ^ 1) != write.value) {  // a missing key never reads as written
                run.unconfirmed = write;
                return;
            }
            run.made.push_back(write);
        }
    });
    if (plan.postSettingsChanged && displayWritten) m_host.settingsChanged();
    return run;
}

void WelcomeFlow::showFromPreferences(Told told, const Begin &begin) {
    if (m_gate.isShuttingDown()) return;
    if (m_sheetUp) {
        if (told) m_told.push_back(std::move(told));
        m_host.bringSheetToFront();
        return;
    }
    if (!begin) return;
    const WelcomeStored stored = readStored();
    const int64_t answered = seen();
    if (told) m_told.push_back(std::move(told));
    if (!attach(begin, stored, answered, true, "kind=prefs host=- panels=- chosen=-")) m_told.clear();
}

void WelcomeFlow::finish() {
    m_phase = Phase::Finished;
    m_check.reset();
    m_checkPending = false;
    m_host.stopWatching();
}

JL_COMPONENT_END
