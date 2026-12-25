//
//  FoldState.h
//  foo_jl_shell
//
//  A column's bottom part that folds open below its top part (the
//  visualisation pane, a side's drawer): whether it is open, when it is
//  sized, which height it gets and remembers, and the minimums that keep an
//  opening from growing the window (D358). The view implements Host, does
//  the folding and forwards what happens to it. What the view says about
//  heights is measured, never taken from what was asked for. Main thread.
//

#pragma once

#include "common/Executor.h"
#include "common/Log.h"
#include "shell/ShellConfig.h"
#include "shell/ShellGeometry.h"

#include <optional>

JL_COMPONENT_BEGIN(shell)

inline constexpr double kFoldAnimation = 0.2;  // seconds
inline constexpr double kFoldToggleWidth = 28;
inline constexpr double kFoldToggleHeight = 24;
inline constexpr double kFoldToggleSymbolSize = 15;

class FoldState {
public:
    class Host {
    public:
        virtual ~Host() = default;
        /// Puts the bottom in, folded, or takes it out.
        virtual void insertBottom() = 0;
        virtual void removeBottom() = 0;
        /// The column once its window has been laid out; 0 while there is no
        /// view, window or height.
        virtual double layOutColumn() = 0;
        /// As they are now: the column that top and bottom share, the
        /// bottom, and whether it is folded (from the start of an animated
        /// fold on).
        virtual double columnHeight() = 0;
        virtual double bottomHeight() = 0;
        virtual bool bottomFolded() = 0;
        /// The least height of the top (pages) and the bottom (pane).
        virtual void setMinimums(const PaneMinimums& minimums) = 0;
        /// Moves the divider so that the bottom is this tall.
        virtual void setBottomHeight(double height) = 0;
        /// At once, the window keeping its size. No height: there is no
        /// layout yet.
        virtual void unfold(std::optional<double> height) = 0;
        virtual void fold() = 0;
        /// False: no window, or the system wants less motion.
        virtual bool animates() = 0;
        /// The bottom is folded and has the height to unfold to. At the end
        /// the view calls animationEnded(true) if isLatest(flip), so that a
        /// fold started meanwhile isn't disturbed.
        virtual void animateUnfold(unsigned flip) = 0;
        /// Ends with animationEnded(false).
        virtual void animateFold() = 0;
        /// The toggle shows isOpen().
        virtual void syncToggle() = 0;
        /// Before every flip to open, and before the bottom is first sized
        /// if it was left open.
        virtual void willOpen() = 0;
        /// After every flip, after the bottom came or went, and once it has
        /// been sized.
        virtual void didChange() = 0;
        /// The first fold, once.
        virtual void didFirstFold() = 0;
        /// For the log line of the first sizing, in parentheses.
        virtual std::optional<std::string> detail() = 0;
        /// Keeps the view, and this object with it, until it is dropped.
        virtual std::shared_ptr<void> keepAlive() = 0;
    };

    struct Setup {
        std::string openKey, heightKey;  // state keys (ShellSettings.h)
        std::string name;                // starts the log lines
    };

    /// The open state is read here, the height whenever the bottom opens.
    FoldState(Host& host, ShellConfig& config, Log& log, Executor& executor, Setup setup);

    /// What is wanted and remembered, also without a bottom.
    bool isOpen() const { return open_; }
    bool hasBottom() const { return hasBottom_; }

    /// Added, it comes back open if it was left open. Each does nothing if
    /// that is so already.
    void addBottom();
    void removeBottom();

    /// The shell has been in its window for a run loop turn: sizes the
    /// bottom, now or once the column has a height.
    void prepare();
    /// The column was laid out, `height` tall.
    void laidOut(double height);

    /// A click on the toggle; the new state is stored.
    void toggle();
    /// The same without storing it: the state follows something else, which
    /// `reason` names in the log. Does nothing when it is so already.
    void setOpen(bool open, const std::optional<std::string>& reason);

    /// The column is about to be `column` tall, less a footer's room: an open
    /// bottom gets the minimums for that first, so the change never grows
    /// the window.
    void fitOpen(double column, bool footer);

    bool isLatest(unsigned flip) const { return flips_ == flip; }
    void animationEnded(bool open);

    /// Top and bottom have new heights. `dividerDrag`: by the user's hand;
    /// only that height is remembered, once the drag has ended.
    void resized(bool dividerDrag);

private:
    void flip(bool remember, const std::optional<std::string>& reason);
    double wantedHeight() const;
    void unfold(double height);
    void setOpenMinimums(double height, double column);
    void restoreMinimums();
    void firstFold();
    void saveHeight();
    void log(const std::string& text) { log_.line(setup_.name + text); }

    Host& host_;
    ShellConfig& config_;
    Log& log_;
    Executor& executor_;
    const Setup setup_;
    bool open_ = false, hasBottom_ = false;
    bool prepareRequested_ = false;  // the shell's window point has passed
    bool prepared_ = false;          // the bottom has been sized
    bool preparePending_ = false;
    bool foldedOnce_ = false;
    bool minimumsLowered_ = false;   // open in a column too short for the usual ones
    bool restorePending_ = false;
    double knownHeight_ = 0;         // the open bottom's height before a drag
    unsigned flips_ = 0;             // which flip an animation belongs to
    TimerToken save_;
    LifeToken life_;
};

JL_COMPONENT_END
