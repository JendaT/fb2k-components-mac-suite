//
//  IntakeTagWindow.h
//  foo_jl_intake
//
//  The tag review window (tag plan Part 1 step 4, "The window") without its
//  controls: one album's tag fields side by side, what the files say, what
//  MusicBrainz, Discogs and the spelling list say, and the value picked for
//  each. TagWindow holds the state and says what every control shows; a
//  TagWindowView draws that and reports what the user does.
//
//  What it does and doesn't do:
//   - it owns the model (IntakeTagReview) and changes the picks in it: a
//     click on a candidate cell picks it, a click on Current clears the
//     pick, a double-click or Return on New value types one, a right-click
//     offers the column ("Use Discogs for TITLE on all tracks", asking
//     first when that source matched only some tracks);
//   - it runs no CLI call. Every button that needs one asks through
//     `events`: the flow (IntakeTagSession) runs the call, feeds the reply
//     back (open, merge, the model's applyAllBetter and markApplied, then
//     modelChanged) and shows its lines (progress, notices, the preview);
//   - the flow also says which controls a running call blocks (block); the
//     window adds the model's own rules (Apply's title and state, picks off
//     while a write is owed, Clear only with stored picks, Undo only with
//     done records, Finish and Read again only with their issue).
//
//  Top to bottom: the header (the album, its status and where the files are
//  read from, a status change, one line per source with a menu of the other
//  releases, the issues, the interrupted or running write with its button,
//  the flow's note, the progress line with Stop and its note), the table
//  (Field, Current or "Tidal", MusicBrainz, Discogs, Spelling list, New
//  value; a column is hidden when its source is absent; groups Album, one
//  per track, IDs last and collapsed; above 30 tracks the track groups start
//  collapsed; a file that takes no writes is greyed with its reason; an
//  album field whose files disagree expands into one line per value with its
//  files, which take no picks), the notice (a line, the CLI's msg under a
//  Details disclosure, listed rows, a button), and the footer (the counts,
//  "Remember these artist spellings" with the names it saves, Clear stored
//  picks, Undo…, Pick all better, Preview…, Close, Apply). No default
//  button: Return edits New value.
//
//  Keyboard (key()): Left and Right between the cells a row can pick from
//  (on a group row the table's own: collapse and expand), Space picks the
//  focused cell, Return types New value, both toggle a group, Escape closes.
//  In the field being typed in, Escape cancels the typing and does not reach
//  the window. A candidate cell's spoken label carries its hint word.
//
//  Typing: starts from the pick or the current value; the start text alone
//  picks nothing and leaves a pick as it was, an empty value removes the
//  field. A reply that comes while typing waits until the typing ends, and a
//  button pressed while typing takes the typed value first. The user's
//  column widths are kept; they are fitted again only when a column is shown
//  or hidden. The window's size and place are kept for the session only.
//
//  Closing: Close, Escape and the close box ask first while picks are
//  unapplied (while a write runs: those it doesn't include);
//  closeWithoutAsking (quit) doesn't. The flow may let go of the window in
//  events.closed.
//
//  Lifetime: the window owns its view; a view keeps a weak reference and
//  takes a strong one for each call it makes here.
//
//  Main thread only.
//

#pragma once

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include "common/Base.h"
#include "common/Colour.h"
#include "common/Executor.h"
#include "common/Input.h"
#include "intake/IntakeTagReview.h"

JL_COMPONENT_BEGIN(intake)

// A button the window has no call for: the flow runs it.
enum class TagRequest {
    None,
    Preview,
    AllBetter,
    Apply,      // rememberArtist() for --remember-artist
    Clear,
    Finish,     // the interrupted write (--recover)
    ReadAgain,  // after write_in_progress
    Stop,       // the progress line's Stop
    Reopen,     // a notice's "Reopen the comparison"
    LookUpByAudio,
};

// The controls a running call can block.
enum TagControl : unsigned {
    kTagControlPicks = 1u << 0,  // clicks, typing, column picks
    kTagControlPreview = 1u << 1,
    kTagControlAllBetter = 1u << 2,
    kTagControlApply = 1u << 3,
    kTagControlClear = 1u << 4,
    kTagControlUndo = 1u << 5,
    kTagControlFinish = 1u << 6,
    kTagControlReadAgain = 1u << 7,
    kTagControlSwitchRelease = 1u << 8,
    kTagControlAll = (1u << 9) - 1,
};

// A line under the table, chosen by the flow (After Apply, Errors).
struct TagNotice {
    bool error = false;  // red; a note otherwise
    std::string text;
    std::string detail;              // the CLI's msg, under Details; shown, never parsed
    std::vector<std::string> lines;  // skipped or listed rows
    std::string buttonTitle;
    TagRequest buttonRequest = TagRequest::None;

    bool hasButton() const { return !buttonTitle.empty() && buttonRequest != TagRequest::None; }
};

// An alert's texts, a list (the preview's lines, the tracks a column pick
// leaves out) and its buttons, first the default.
struct TagPrompt {
    std::string message, info;
    std::vector<std::string> lines, buttons;
};

// --- what the controls show ---

struct TagTableRow {
    enum class Kind { Group, Field, Value };
    Kind kind = Kind::Field;
    // Kept across reloads (what is expanded, the selection): "album", "ids",
    // "track:<path>", "row:<path>\n<field>", "<row's key> value <n>".
    std::string key;
    size_t group = 0;                // Group: its place in the reply's groups
    std::string path, field, label;  // Field
    TagCurrentLine line;             // Value: one value of a mixed album field, only shown
    std::vector<std::shared_ptr<const TagTableRow>> children;
};
using TagTableRowPtr = std::shared_ptr<const TagTableRow>;

std::string tagRowKey(std::string_view path, std::string_view field);

enum class TagMark { None, Check, Warning };  // a question mark in yellow, a triangle in orange

struct TagCell {
    std::string text;
    Role colour = Role::Text;
    bool smallFont = false;      // in the lines' font
    std::string hint;            // the hint word, in its colour; "" for none
    TagHintColour hintColour = TagHintColour::None;
    bool hintDimmed = false;     // the file takes no writes: no colour
    std::string agree;           // "+2": other sources with this value
    TagMark mark = TagMark::None;
    std::string tip, spoken;
    bool picked = false;         // a tinted background
    bool focused = false;        // the keyboard's cell in the selected row: a ring
};

struct TagGroupCell {
    std::string title, note, tip;
    bool dimmed = false;
};

struct TagSourceLine {
    struct Release {
        std::string title, id;
        bool current = false;
    };
    std::string text;               // "" hides the line
    std::vector<Release> releases;  // of its menu
    bool hasMenu = false;           // another release than the current one is offered
};

struct TagHeader {
    std::string windowTitle;
    std::string title, status, statusChange;  // "" hides a line
    TagSourceLine mb, discogs;
    std::vector<std::string> issues;
    std::string recovery;  // the interrupted write, with Finish
    std::string write;     // the running write, with Read again
    std::string note;
};

struct TagButton {
    std::string title;
    bool shown = true, enabled = true;
    std::string tip;
};

struct TagControlStates {
    TagButton apply, preview, allBetter, clear, undo, finish, readAgain, switchRelease;
    std::vector<TagUndoRecord> undoRecords;  // of the undo menu, by tagUndoLabel
};

struct TagFooter {
    std::string counts;
    std::string rememberNames;  // "" hides them
    bool rememberEnabled = false, remember = false;
};

struct TagProgress {
    bool shown = false, stoppable = false;
    std::string text;
    std::string note;  // the line under it; "" hides it
};

struct TagColumnChoice {
    std::string title;
    bool enabled = false;
    TagSource source = TagSource::Unknown;
    std::string field;
};

class TagWindowView {
public:
    virtual ~TagWindowView() = default;
    // rows(), columns() and what is expanded; the selection stays on its key.
    virtual void showTable() = 0;
    // One row's cells, unless it is being typed in.
    virtual void showRow(const std::string &key) = 0;
    virtual void showHeader() = 0;
    virtual void showControls() = 0;
    virtual void showFooter() = 0;
    virtual void showProgress() = 0;
    virtual void showNotice() = 0;
    // Hands the text to TagWindow::endTyping and gives the table the keyboard.
    virtual void endTyping(bool keep) = 0;
    // `done` gets the index of the button chosen, once, on the main thread.
    // Button 0 is the one that acts, so a prompt that goes away without a
    // choice (Escape, its close box, its window closing) reports the last
    // button or a negative number, and 0 only when there is one button. A
    // prompt that is open when the window closes may also report nothing.
    // Works while the window is hidden.
    virtual void ask(const TagPrompt &prompt, std::function<void(int chosen)> done) = 0;
    virtual void bringToFront() = 0;
    // Closes the window without asking and reports it (windowClosed).
    virtual void close() = 0;
};

struct TagWindowEvents {
    std::function<void(TagRequest request)> request;
    std::function<void(const std::string &undoId)> undo;
    std::function<void(TagSource source, const std::string &releaseId)> switchSource;  // Mb or Discogs
    // After any prompt. The flow stops its reads.
    std::function<void()> closed;
    // A pick changed through the window (not through modelChanged). Optional.
    std::function<void()> picksChanged;
};

enum class TagKeyResult {
    Pass,    // the table's own
    Done,
    Toggle,  // expand or collapse the selected group
    Type,    // start typing in the selected row, if beginTyping lets it
};

class TagWindow : public std::enable_shared_from_this<TagWindow> {
public:
    // `now`: seconds on any clock, for the progress line.
    static std::shared_ptr<TagWindow> create(std::shared_ptr<Executor> executor, std::function<double()> now);
    // Before anything else is called.
    void setView(std::unique_ptr<TagWindowView> view);
    TagWindowEvents events;

    // --- the flow: the model ---

    // It may change it (applyAllBetter, markApplied, clearPicks), then calls
    // modelChanged.
    TagReviewModel &model() { return model_; }
    const TagReviewModel &model() const { return model_; }
    bool hasRelease() const { return hasRelease_; }
    // The first reply; its status is the one the window was opened with.
    TagMergeSummary open(TagRelease release);
    // Every later reply.
    TagMergeSummary merge(TagRelease release, TagReviewModel::MergeKind kind);
    // Shows the model again, after the typing when there is any.
    void modelChanged();

    // --- the flow: its lines ---

    // The title and header before a release came (Find intake record…).
    void setPlaceholderTitle(std::string title);
    // From the last reload; the header says so when it differs from the one
    // the window was opened with.
    void setLiveStatus(std::string status);
    void setHeaderNote(std::string note);  // "" for none
    // "Reading the files… 0:12", ticking each second from `start` (on `now`).
    void showProgress(std::string activity, std::string detail, double start, bool stoppable);
    void setProgressNote(std::string note);
    void hideProgress();  // the note too
    void tick();          // the elapsed time again
    void showNotice(std::optional<TagNotice> notice);
    void showPreview(const TagApplyReply &reply);  // of a dry run
    void ask(const TagPrompt &prompt, std::function<void(int chosen)> done);
    // Several reasons may block one control: the last set is its tooltip.
    void block(unsigned controls, const std::string &why);
    void unblock(unsigned controls);
    // On and with an artist picked.
    bool rememberArtist() const;
    // The write that runs now. It goes on after a close, so the prompt leaves
    // out the picks it writes.
    void setRunningWrite(TagRunningWrite running) { runningWrite_ = running; }

    void bringToFront();
    void requestClose();
    void closeWithoutAsking();
    bool closed() const { return closed_; }

    // --- the view: what to show ---

    const std::vector<TagTableRowPtr> &rows() const { return rows_; }
    TagTableRowPtr rowAt(std::string_view key) const;  // null when there is none
    bool expanded(const std::string &key) const { return expanded_.count(key) > 0; }
    std::vector<TagColumn> columns() const;  // those shown
    std::string columnTitle(TagColumn column) const;
    // tagColumnWidths(columns(), width) when other columns are shown than at
    // the last call, else empty: the user's widths stay.
    std::vector<double> fitColumns(double width);
    // Nothing for a cell that a value's row lacks, or a field that has gone.
    std::optional<TagCell> cell(const TagTableRow &row, TagColumn column, bool selected) const;
    TagGroupCell groupCell(const TagTableRow &row) const;
    TagHeader header() const;
    TagControlStates controls() const;
    TagFooter footer() const;
    TagProgress progress() const;
    const std::optional<TagNotice> &notice() const { return notice_; }
    TagColumn focusColumn() const { return focus_; }

    // --- the view: what the user does ---

    void setExpanded(const std::string &key, bool expanded);
    void press(TagRequest request);
    void pressNoticeButton();
    void setRemember(bool on) { remember_ = on; }
    void chooseUndo(const std::string &undoId);
    void chooseRelease(TagSource source, const std::string &releaseId);
    // A click on a cell. pick() is what it does where there is something to
    // pick: Current clears the pick, a source's column picks its value. False
    // when nothing changed.
    void click(const TagTableRow &row, TagColumn column);
    bool pick(const TagTableRow &row, TagColumn column);
    // `row`: the selected one, null for none.
    TagKeyResult key(const KeyInput &input, const TagTableRow *row);
    // The menu of a cell; nothing for none.
    std::optional<TagColumnChoice> columnChoice(const TagTableRow &row, TagColumn column) const;
    bool picksAllowed() const;
    void chooseColumn(TagSource source, const std::string &field);

    bool mayType(const TagTableRow &row) const;
    // The text to start with; nothing when the row takes no pick.
    std::optional<std::string> beginTyping(const TagTableRow &row);
    // The field is a cell again by now.
    // `shown`: what the field showed before the user typed, read back from it,
    // since a control may alter the start text (NSString drops a leading
    // U+FEFF). `text`: what it holds now.
    void endTyping(bool keep, const std::string &shown, const std::string &text);
    bool typing() const { return typing_.has_value(); }

    // The close box: whether the window may close now. If not, it has asked.
    bool mayClose();
    // The native window has closed.
    void windowClosed();

private:
    struct Typing {
        std::string path, field;
    };
    struct Progress {
        std::string activity, detail;
        double start = 0;
        bool stoppable = false;
    };

    TagWindow(std::shared_ptr<Executor> executor, std::function<double()> now);

    void reload();
    void buildRows();
    void showHeader();
    void showFooter();
    void commitTyping();
    void closeNow();
    void askDiscardThenClose();
    // Null: every row.
    void picksChanged(const std::string *key);
    TagSourceLine sourceLine(TagSource source) const;
    // Null when it is not blocked.
    const std::string *blocked(unsigned control) const;
    TagButton button(std::string title, unsigned control) const;

    std::shared_ptr<Executor> executor_;
    std::function<double()> now_;
    std::unique_ptr<TagWindowView> view_;

    TagReviewModel model_;
    bool hasRelease_ = false;
    std::string openedStatus_;
    std::vector<TagGroup> groups_;
    std::vector<TagTableRowPtr> rows_;
    std::set<std::string> expanded_;  // keys of the groups and mixed rows
    std::set<std::string> seen_;      // groups shown at least once
    TagColumn focus_ = TagColumn::Current;
    std::vector<TagColumn> fitted_;
    std::map<unsigned, std::string> blocks_;
    bool remember_ = false;

    std::string placeholderTitle_, liveStatus_, headerNote_;
    std::optional<Progress> progress_;
    std::string progressNote_;
    TimerToken timer_;
    std::optional<TagNotice> notice_;

    std::optional<Typing> typing_;
    bool reloadPending_ = false;

    TagRunningWrite runningWrite_ = TagRunningWrite::None;
    bool closed_ = false, closing_ = false;
};

JL_COMPONENT_END
