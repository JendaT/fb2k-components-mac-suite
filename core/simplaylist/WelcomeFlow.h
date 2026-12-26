//
//  WelcomeFlow.h
//  foo_simplaylist_mac
//
//  When the welcome sheet shows and what its answer does, as WelcomeSheetPolicy.h decides. The windows, the panels and the
//  sheet itself are the platform's (Integration/WelcomeCoordinator.h).
//
//  - The first panel that lands reads welcome_seen once. Answered: nothing more for the rest of the process. Unanswered: a
//    check a second later, and again a moment after each recheck() while no sheet is up. One sheet, once a process, on the
//    chosen panel's window.
//  - Done and Skip write, in one transaction, what welcomeWrites says against the values read when the sheet showed. Each
//    write is read back; the first that doesn't read back stops the rest, so the sheet shows again next launch.
//  - A sheet that goes with its window is unanswered and may show again. At the quit nothing is written.
//  - Preferences shows the same sheet on its own window whatever the automatic one has done. An answer there counts as one.
//

#pragma once

#include "QuitGate.h"
#include "WelcomeSheetPolicy.h"
#include "common/Executor.h"
#include "common/Settings.h"

JL_COMPONENT_BEGIN(simplaylist)

// Main thread.
class WelcomeFlow {
public:
    class Host {
    public:
        virtual ~Host() = default;
        // The remembered panels that are still there, in the order they landed.
        virtual std::vector<WelcomePanel> panels() = 0;
        virtual bool appModal() = 0;
        // The sheet, on that panel's window. It may throw. What the sheet says goes to changed() and ended().
        virtual void beginOnPanel(size_t panel, const WelcomeValues &preselected) = 0;
        virtual void sheetGone() = 0;                                // ended, or it couldn't begin: let go of it
        virtual void bringSheetToFront() = 0;

        virtual void preview(const PreviewLook &look) = 0;           // to every panel
        virtual void endPreviews(bool keep) = 0;

        // welcome_seen isn't answered: from now on recheck() when a remembered panel or its window may be shown.
        virtual void watch() = 0;
        virtual void stopWatching() = 0;                             // for good. The panels are forgotten too

        virtual void transaction(const std::function<void()> &body) = 0;   // the config's; body runs without one too
        virtual void settingsChanged() = 0;
        virtual void say(const std::string &line) = 0;               // the console, after "[SimPlaylist] Welcome: "
        virtual bool guarded(const char *what, const std::function<void()> &body) = 0;   // false: it threw

        // For the probe.
        virtual void note(const char *, const std::string &) {}
        virtual std::string panelNote(size_t) { return {}; }
        virtual void amend(WelcomeWritePlan &, WelcomeOutcome, const WelcomeStored &) {}
    };
    using Begin = std::function<void(const WelcomeValues &preselected)>;   // as beginOnPanel
    using Told = std::function<void()>;

    WelcomeFlow(Host &host, Executor &executor, QuitGate &gate, SettingsStore &settings)
        : m_host(host), m_executor(executor), m_gate(gate), m_settings(settings) {}
    WelcomeFlow(const WelcomeFlow &) = delete;
    WelcomeFlow &operator=(const WelcomeFlow &) = delete;

    // A panel's open has landed. True: remember the panel.
    bool landed();
    // Something changed that may let the sheet show.
    void recheck() { schedule(kRecheckDelay); }

    // The sheet's.
    bool sheetUp() const { return m_sheetUp; }
    void changed(const WelcomeValues &values);
    void ended(WelcomeOutcome outcome, const WelcomeValues &values, WelcomeVia via);

    // Preferences' button. begin puts the sheet on its window; empty if that window can't have one. told runs once the sheet
    // has ended, after its writes, but not at the quit; for a sheet that is up already, begin isn't called and told waits
    // for that one's end.
    void showFromPreferences(Told told, const Begin &begin);

    // At the quit, once the sheet has been closed.
    void stop() { finish(); }
    bool finished() const { return m_phase == Phase::Finished; }

    static constexpr Millis kFirstCheckDelay{1000};    // after the first panel, and after a sheet that went with its window
    static constexpr Millis kRecheckDelay{300};
    static constexpr Millis kTransitionLapse{5000};    // a window's full-screen change with no end by then counts as over

private:
    enum class Phase {
        Unchecked,  // no panel has landed yet
        Waiting,    // unanswered: a check is due, or waits for a recheck
        Showing,    // the sheet is up
        Finished,   // answered, quitting, or answered with a write that didn't read back: nothing more this process
    };
    struct Run {
        std::vector<WelcomeWrite> made;
        std::optional<WelcomeWrite> unconfirmed;
    };

    void schedule(Millis delay);
    void check();
    bool attach(const Begin &begin, const WelcomeStored &stored, int64_t seen, bool fromPreferences, const std::string &shown);
    Run write(const WelcomeWritePlan &plan);
    void endPreviews(const std::optional<WelcomePreviewEnd> &end);
    void tell(const std::vector<Told> &told);
    void finish();
    int64_t seen();
    WelcomeStored readStored();

    Host &m_host;
    Executor &m_executor;
    QuitGate &m_gate;
    SettingsStore &m_settings;

    Phase m_phase = Phase::Unchecked;
    TimerToken m_check;
    bool m_checkPending = false;
    bool m_sheetUp = false;
    bool m_fromPreferences = false;
    // Read when the sheet showed: what its writes go by.
    WelcomeStored m_stored;
    int64_t m_seen = 0;
    WelcomePreview m_preview;
    std::vector<Told> m_told;  // one a press of Preferences' button
};

JL_COMPONENT_END
