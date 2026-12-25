//
//  FoldState.cpp
//  foo_jl_shell
//

#include "shell/FoldState.h"

#include "common/Numbers.h"

#include <cmath>

JL_COMPONENT_BEGIN(shell)

namespace {

constexpr Millis kHeightSaveDelay{300};  // after the last step of a drag

std::string points(double v) {
    return num::fixed(v, 0);
}

const char* stateText(bool open) {
    return open ? "open" : "folded";
}

}  // namespace

FoldState::FoldState(Host& host, ShellConfig& config, Log& log, Executor& executor, Setup setup)
    : host_(host), config_(config), log_(log), executor_(executor), setup_(std::move(setup)),
      open_(config.loadInt(setup_.openKey, 0) != 0) {}

void FoldState::addBottom() {
    if (hasBottom_) return;
    host_.insertBottom();
    hasBottom_ = true;
    prepared_ = false;
    if (prepareRequested_) prepare();
    host_.didChange();
}

void FoldState::removeBottom() {
    if (!hasBottom_) return;
    save_.reset();
    host_.removeBottom();
    hasBottom_ = false;
    prepared_ = false;
    host_.didChange();
}

void FoldState::prepare() {
    prepareRequested_ = true;
    if (!hasBottom_ || prepared_) return;
    const double column = host_.layOutColumn();
    if (column <= 0) return;  // laidOut() tries again
    prepared_ = true;

    // One turn, nothing drawn in between: unfolded at the wanted height, then
    // folded again unless it was left open.
    const double height = wantedHeight();
    if (open_) host_.willOpen();
    unfold(height);
    if (open_) {
        knownHeight_ = host_.bottomHeight();
    } else {
        host_.fold();
        restoreMinimums();
    }
    host_.syncToggle();
    const auto detail = host_.detail();
    log(std::string(open_ ? ": open" : ": folded, opens") + " at " + points(height) + " pt of a " + points(column) + " pt column" +
        (detail ? " (" + *detail + ")" : ""));
    if (!open_) firstFold();
    host_.didChange();
}

void FoldState::laidOut(double height) {
    // The window point came before the column had a height. One turn later,
    // so that the column isn't changed from inside its layout.
    if (!prepareRequested_ || prepared_ || !hasBottom_ || preparePending_ || height <= 0) return;
    preparePending_ = true;
    executor_.postMain(life_.guard([this] {
        const auto alive = host_.keepAlive();
        preparePending_ = false;
        prepare();
    }));
}

void FoldState::toggle() {
    flip(true, std::nullopt);
}

void FoldState::setOpen(bool open, const std::optional<std::string>& reason) {
    if (open == open_) return;
    if (hasBottom_ && !prepared_) {
        // Not sized yet: prepare() opens it or leaves it folded, as wanted.
        if (open) host_.willOpen();
        open_ = open;
        host_.syncToggle();
        log(std::string(": ") + stateText(open) + " (" + reason.value_or("set") + ")");
        host_.didChange();
        return;
    }
    flip(false, reason);
}

void FoldState::flip(bool remember, const std::optional<std::string>& reason) {
    if (hasBottom_ && !prepared_) prepare();
    const bool open = !open_;
    if (open) host_.willOpen();
    open_ = open;
    const auto finish = [&] {
        if (remember) config_.saveInt(setup_.openKey, open ? 1 : 0);
    };
    const std::string line = std::string(": ") + stateText(open) + (remember ? "" : " (" + reason.value_or("set") + ")");
    if (!hasBottom_) {
        // Nothing to unfold (an overlay without pane elements): the view
        // shows what the state means.
        finish();
        host_.syncToggle();
        log(line);
        host_.didChange();
        return;
    }
    host_.syncToggle();

    const unsigned flip = ++flips_;
    const bool animate = host_.animates();
    if (open) {
        // From the column as it is now, before anything unfolds.
        const double height = wantedHeight();
        unfold(height);
        if (animate) {
            // An animation goes to the height the bottom folded at, which may
            // be too tall for the column by now. Folded again at this one,
            // nothing drawn, it keeps the minimums for it.
            host_.fold();
            host_.animateUnfold(flip);
        } else {
            animationEnded(true);
        }
    } else if (animate) {
        host_.animateFold();
    } else {
        host_.fold();
        animationEnded(false);
    }
    finish();
    log(line);
    host_.didChange();
}

/// The minimums are set for this height first, since the system would grow
/// the window to honour the usual ones in a column too short for them.
void FoldState::unfold(double height) {
    const double column = host_.columnHeight();
    if (column <= 0) {
        host_.unfold(std::nullopt);
        return;
    }
    setOpenMinimums(height, column);
    host_.unfold(height);
}

/// Lowered ones stay until the bottom folds or the column grows enough.
void FoldState::setOpenMinimums(double height, double column) {
    const PaneMinimums minimums = openPaneMinimums(height, column);
    host_.setMinimums(minimums);
    minimumsLowered_ = !(minimums == PaneMinimums{});
    if (minimumsLowered_) {
        log(": a " + points(column) + " pt column is short for both minimums; pages " + points(minimums.pages) + ", pane " +
            points(minimums.pane) + " while open");
    }
}

/// A folded bottom doesn't count, so the top's is all the column must hold.
void FoldState::restoreMinimums() {
    restorePending_ = false;
    if (!minimumsLowered_) return;
    minimumsLowered_ = false;
    host_.setMinimums({});
}

void FoldState::fitOpen(double column, bool footer) {
    // Now the view still has the height from before the change, so the
    // column comes from the caller.
    const double fold = foldHeight(column, footer);
    if (!hasBottom_ || !prepared_ || !open_ || host_.bottomFolded() || fold <= 0) return;
    setOpenMinimums(paneHeight(config_.loadInt(setup_.heightKey, 0), fold), fold);
}

void FoldState::animationEnded(bool open) {
    if (open != open_ || !hasBottom_) return;  // flipped again meanwhile, or gone
    if (open) {
        // The column may have changed during the animation.
        const double wanted = wantedHeight();
        if (std::fabs(host_.bottomHeight() - wanted) > 1) host_.setBottomHeight(wanted);
        knownHeight_ = host_.bottomHeight();
    } else {
        restoreMinimums();
        firstFold();
    }
}

void FoldState::firstFold() {
    if (foldedOnce_ || !hasBottom_) return;
    foldedOnce_ = true;
    host_.didFirstFold();
}

/// The remembered height, or half the column, fitted to the column.
double FoldState::wantedHeight() const {
    return paneHeight(config_.loadInt(setup_.heightKey, 0), host_.columnHeight());
}

void FoldState::resized(bool dividerDrag) {
    if (!hasBottom_ || host_.bottomFolded() || !prepared_) return;
    if (minimumsLowered_ && !restorePending_ && columnHoldsPane(host_.columnHeight())) {
        // One turn later, as in laidOut().
        restorePending_ = true;
        executor_.postMain(life_.guard([this] {
            if (!restorePending_) return;
            const auto alive = host_.keepAlive();
            if (columnHoldsPane(host_.columnHeight())) {
                restoreMinimums();
            } else {
                restorePending_ = false;  // shorter again meanwhile
            }
        }));
    }
    const double height = host_.bottomHeight();
    if (!dividerDrag) {
        knownHeight_ = height;
        return;
    }
    // Dragging a side's divider changes the column's width only.
    if (std::fabs(height - knownHeight_) < 0.5) return;
    // The view stays until this is done, so a height dragged just before the
    // column goes is kept.
    save_ = executor_.after(kHeightSaveDelay, [this, alive = host_.keepAlive()] { saveHeight(); }, WhileTracking::Wait);
}

void FoldState::saveHeight() {
    if (!hasBottom_ || host_.bottomFolded()) return;
    const double height = host_.bottomHeight();
    knownHeight_ = height;
    const std::int64_t stored = std::llround(height);
    if (stored <= 0 || stored == config_.loadInt(setup_.heightKey, 0)) return;
    config_.saveInt(setup_.heightKey, stored);
    log(" height remembered: " + std::to_string(stored));
}

JL_COMPONENT_END
