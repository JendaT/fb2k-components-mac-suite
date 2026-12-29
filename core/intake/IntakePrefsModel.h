//
//  IntakePrefsModel.h
//  foo_jl_intake
//
//  What the preferences page (IntakePrefsRows) does: reads the settings into
//  the controls, writes what the user changes, and fills the texts that
//  follow the settings, the disk and the loader. The page holds the controls
//  (PrefsView) and tells the model what happens to them.
//
//  Applying changes: a field or a list is saved when editing ends and when
//  the page goes away (save()), a checkbox and the log level at once, a
//  colour kTintWriteDelay after its last change or with the next save, so
//  the rows are drawn again once and not for every move of the mouse. Each
//  round of writes tells the host once (settingsChanged).
//
//  That holds on every system. A page of foobar2000's Windows preferences
//  gives the model the component's own store too, not a draft that waits for
//  Apply: Test CLI, Reload now, doctor and the setup sheet run on what is
//  stored, and the sheet writes there itself. Such a page has nothing to
//  apply but the edit under way (save()), Cancel takes nothing back, and its
//  Reset button is resetAll().
//
//  The disk is asked on a lane of the model's own, never on the main thread:
//  the paths in the fields and the saved rules folder after every settings
//  change, the folder on every status change too, the share links when the
//  page shows and after every edit. A newer question discards the answers
//  to the ones before it.
//
//  doctor runs while a CLI is in use: when the page appears, when the CLI in
//  use changes, and on Check Again.
//
//  Main thread only. The host's callbacks may come after the model is gone;
//  they then do nothing.
//

#pragma once

#include "common/Base.h"
#include "common/Executor.h"
#include "common/Settings.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "intake/IntakePrefsRows.h"
#include "intake/IntakeSetupController.h"
#include "intake/IntakeTint.h"

JL_COMPONENT_BEGIN(intake)

inline constexpr Millis kTintWriteDelay{250};

struct DoctorReply {
    std::vector<DoctorFinding> findings;
    std::string error;   // doctor failed or timed out
    std::string notRun;  // no call was made: why
};

struct PrefsHost {
    // The component's own, never a draft (see above); it outlives the page.
    SettingsStore *settings = nullptr;
    // Removes a key (without the prefix): its default applies again.
    std::function<void(const char *key)> resetSetting;
    // The page has written settings.
    std::function<void()> settingsChanged;
    int defaultLogLevel = 1;

    std::shared_ptr<Executor> executor;
    PrefsDisk disk;  // called on the model's lane
    std::string home;
    path::Style style = path::kNative;

    // Main thread.
    std::function<std::vector<std::string>()> environment;
    std::function<BundledCli()> bundledCli;
    std::function<LoaderStatus()> status;
    std::function<bool()> setupBusy;
    std::function<std::string()> setupBusyText;
    std::function<void(std::function<void(bool ok, const std::string &line)>)> testCli;
    // Asks the CLI for its version too; done when the load that serves this
    // call has ended.
    std::function<void(std::function<void(const LoaderStatus &)>)> reload;
    std::function<void(std::function<void(const DoctorReply &)>)> doctor;
};

// The page's controls. Main thread. finishEditing, and hiding a field that is
// being edited (setOn of the disclosure), may call editingEnded.
class PrefsView {
public:
    virtual ~PrefsView() = default;

    // A field's or a list's text, and a colour in sRGB; nothing for one that
    // has none (a pattern). An unedited text comes back byte for byte as
    // setTyped gave it, or save() takes it for an edit. Only the line ends of
    // a list may differ, and only with the Windows style, whose edit controls
    // need "\r\n"; the ranges of setMarks count in the text typed() returned.
    virtual std::string typed(PrefsPart part) = 0;
    virtual std::optional<IntakeRgba> tint(std::size_t slot) = 0;
    // Ends the edit under way, if it is in this page, so that typed() has it.
    virtual void finishEditing() = 0;

    virtual void setTyped(PrefsPart part, const std::string &value) = 0;
    virtual void setPrompt(PrefsPart part, const std::string &prompt) = 0;
    virtual void setOn(PrefsPart part, bool on) = 0;        // a checkbox, the disclosure
    virtual void setChoice(PrefsPart part, std::size_t index) = 0;
    virtual void setTint(std::size_t slot, IntakeRgba colour) = 0;
    virtual void setTintOff(std::size_t slot, bool off) = 0;  // the checkbox; the colour can't be changed while it is on
    virtual void closeColourPicker(std::size_t slot) = 0;
    // A value, a note, or the hint of a control; a control's hint is its
    // help for screen readers too.
    virtual void setWords(PrefsPart part, const PrefsWords &words) = 0;
    virtual void setMarks(PrefsPart part, const std::vector<PrefsMark> &marks) = 0;
    virtual void setRequirements(const RequirementsState &state) = 0;
    virtual void setRulesSection(const RulesSection &section) = 0;
    virtual void setIncome(const std::vector<PrefsIncomeRow> &rows) = 0;
    virtual void setTesting(bool on) = 0;                   // the spinner; Test CLI can't be pressed meanwhile

    // The setup sheet on the page's window; false with `why`.
    virtual bool openSetup(SetupMode mode, const SetupDefaults &defaults, std::string &why) = 0;
    virtual void reveal(const std::string &path) = 0;       // in the file manager
    virtual void beep() = 0;
};

class PrefsModel {
public:
    PrefsModel(PrefsHost host, PrefsView &view);
    PrefsModel(const PrefsModel &) = delete;
    PrefsModel &operator=(const PrefsModel &) = delete;

    const PrefsPage &page() const { return page_; }

    // --- the page ---
    void load();        // the controls are there
    void willAppear();
    void didDisappear();
    // Every field, list and colour not written yet. Also before the page
    // goes away: the edit under way may not have ended.
    void save();
    // Every setting of the page back to its default, the colours too.
    void resetAll();

    // --- from outside ---
    // The setup sheet wrote settings: the page reads them again, at once or
    // when it is shown next. Not for the page's own changes.
    void settingsWrittenBySetup();
    // The loader's status or the setup sheet's busy line changed. Only while
    // the page shows.
    void statusChanged();

    // --- the controls ---
    void listEdited(PrefsPart part);    // a list, while typing
    void editingEnded(PrefsPart part);  // a field or a list
    void switched(PrefsPart part, bool on);
    void picked(PrefsPart part, std::size_t index);
    void pressed(PrefsPart part);       // a button, by its PrefsButton::part
    void tintPicked(std::size_t slot);
    void tintSwitchedOff(std::size_t slot, bool off);
    PrefsChooser chooser(PrefsPart part);
    void chosen(PrefsPart part, const std::string &path);

private:
    std::string setting(const char *key) const;
    bool useBundled() const;
    void loadSettings();
    void loadTints();
    void reread();
    void commitEdits();
    bool saveTyped(PrefsPart part, std::string value);

    void refreshAll();
    void refreshStatus();
    void refreshPathNotes();
    void showPathNotes();
    void refreshSetupProbes();
    void refreshSetupSection();
    void refreshRequirements();
    void refreshWatchedFolders();
    void refreshShareLinks();
    void showNote(PrefsPart part, const PrefsListNote &note);
    // `ask` on the lane, then `answer` with what it made, unless `current`
    // has moved on or the model is gone.
    template <class Ask, class Answer> void check(std::uint64_t &current, Ask ask, Answer answer);

    void runDoctor();
    void openRulesSection();
    void testCli();
    void reload();
    void resetTints();
    bool writeTints();
    void flushTints();

    PrefsHost host_;
    PrefsView &view_;
    const PrefsPage page_;
    std::shared_ptr<const PrefsDisk> disk_;
    std::shared_ptr<Lane> lane_;

    // What was last written or read, by part, as the controls show it.
    struct Saved {
        PrefsPart part;
        const char *key;
        bool list;
        std::string value;
    };
    std::vector<Saved> saved_;
    bool useBundledShown_ = false;

    IntakePalette savedTints_;
    IntakePalette pendingTints_;
    std::uint32_t pendingTintMask_ = 0;  // bit i: kTintSlots[i] isn't written yet
    TimerToken tintTimer_;

    std::optional<PathChecks> pathChecks_;  // the last answer
    std::optional<SetupProbes> probes_;
    RulesCardState rulesState_;
    std::optional<std::string> doctorKey_;  // the CLI the last doctor ran for; none: run at the next refresh

    std::uint64_t pathCheck_ = 0, probeCheck_ = 0, linkCheck_ = 0;
    std::uint64_t doctorRun_ = 0, reloadRun_ = 0;
    bool shown_ = false, shownBefore_ = false;
    bool rereadPending_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
