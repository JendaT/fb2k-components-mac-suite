//
//  PageSwitcher.cpp
//  foo_jl_shell
//

#include "shell/PageSwitcher.h"

#include "common/Numbers.h"

#include <algorithm>

JL_COMPONENT_BEGIN(shell)

void PageSwitcher::start() {
    started_ = true;
    for (std::size_t i = 0; i < setup_.elements.size(); ++i) {
        host_.createPage(setup_.elements[i]);
        loaded_.push_back(false);
        if (!setup_.lazy) load(static_cast<int>(i));
    }
    select(remembered());
    if (overlay_) pin();
}

int PageSwitcher::remembered() const {
    if (selectionKey_.empty()) return 0;
    const std::string saved = config_.loadString(selectionKey_, "");
    const auto found = std::find(setup_.elements.begin(), setup_.elements.end(), saved);
    return saved.empty() || found == setup_.elements.end() ? 0 : static_cast<int>(found - setup_.elements.begin());
}

void PageSwitcher::load(int index) {
    if (!exists(index) || loaded(index)) return;
    loaded_[static_cast<std::size_t>(index)] = true;  // first: the element may come back here while it loads
    host_.loadPage(static_cast<std::size_t>(index), overlayPinned_);
}

void PageSwitcher::setActive(bool active) {
    if (active_ == active) return;
    active_ = active;
    if (!active || !setup_.lazy || !started_ || selected_ < 0) return;
    load(selected_);
    host_.setPageHidden(static_cast<std::size_t>(selected_), overlayCovers());
}

void PageSwitcher::uncover() {
    if (overlayCovers()) host_.dismissOverlay();
}

void PageSwitcher::click(int index) {
    uncover();
    select(index);
    if (!selectionKey_.empty() && selected_ >= 0) config_.saveString(selectionKey_, selectedElement());
}

bool PageSwitcher::showPage(int index) {
    if (!started_ || !exists(index)) return false;
    uncover();
    select(index);
    return true;
}

void PageSwitcher::select(int index) {
    if (!exists(index) || index == selected_) return;
    if (setup_.lazy && active_) load(index);
    const bool covered = overlayCovers();
    for (int i = 0; exists(i); ++i) {
        if (loaded(i)) host_.setPageHidden(static_cast<std::size_t>(i), i != index || covered);
    }
    selected_ = index;
    syncSegment();
    // A side's single page needs no line.
    if (setup_.elements.size() > 1 || setup_.slot == "page") log_.line(setup_.slot + ": " + selectedTitle());
    if (setup_.diagnostics) host_.startCpuSampling();
    host_.pageSelected(setup_.elements[static_cast<std::size_t>(index)]);
}

void PageSwitcher::setOverlay(std::optional<std::string> element) {
    overlay_ = std::move(element);
    overlayPinned_ = false;
    if (!started_) return;
    if (overlay_) pin();
    else applyOverlay();
}

void PageSwitcher::pin() {
    host_.pinOverlay();
    overlayPinned_ = true;
    applyOverlay();
}

void PageSwitcher::setOverlayShown(bool shown) {
    overlayShown_ = shown;
    if (started_) applyOverlay();
}

void PageSwitcher::applyOverlay() {
    const bool covers = overlayCovers();
    if (overlayPinned_) host_.setOverlayHidden(!covers);
    if (loaded(selected_)) host_.setPageHidden(static_cast<std::size_t>(selected_), covers);
    syncSegment();
    if (covers == covered_) return;
    covered_ = covers;
    if (covers) log_.line(setup_.slot + ": " + *overlay_ + " over the pages");
    // Hidden, not removed: a removed overlay is moving to other pages.
    else if (overlay_ && selected_ >= 0) log_.line(setup_.slot + ": " + selectedTitle());
}

void PageSwitcher::syncSegment() {
    if (setup_.elements.size() > 1) host_.showSegment(overlayCovers() ? -1 : selected_);
}

void PageSwitcher::tearDown() {
    for (std::size_t i = 0; i < loaded_.size(); ++i) {
        if (loaded_[i]) host_.tearDownPage(i);
    }
}

std::string PageCpuSampler::sample(double cpu, double now, const std::string& pageTitle, bool playing) {
    const double elapsed = now - now_;
    const double percent = elapsed > 0 ? 100.0 * (cpu - cpu_) / elapsed : 0;
    cpu_ = cpu;
    now_ = now;
    ++samples_;
    return "cpu on page " + pageTitle + ": " + num::fixed(percent, 1) + "% of one core over " + num::fixed(elapsed, 1) + " s (" +
           (playing ? "playing" : "stopped") + ")";
}

JL_COMPONENT_END
