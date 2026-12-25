//
//  PageSwitcher.h
//  foo_jl_shell
//
//  Which of a column's pages shows, which elements exist yet, and the
//  overlay that can cover the pages (P12-5). The view implements Host and
//  forwards what happens to it. Main thread.
//

#pragma once

#include "common/Log.h"
#include "shell/ShellConfig.h"

#include <optional>

JL_COMPONENT_BEGIN(shell)

class PageSwitcher {
public:
    class Host {
    public:
        virtual ~Host() = default;
        /// The next page's slot, without its element.
        virtual void createPage(const std::string& element) = 0;
        /// Puts the page into the page area, hidden, which instantiates its
        /// element; below the overlay if that is there.
        virtual void loadPage(std::size_t index, bool belowOverlay) = 0;
        virtual void setPageHidden(std::size_t index, bool hidden) = 0;
        virtual void tearDownPage(std::size_t index) = 0;
        /// Puts the overlay over everything in the page area, hidden.
        virtual void pinOverlay() = 0;
        virtual void setOverlayHidden(bool hidden) = 0;
        /// The covered pages are asked for: the owner hides the overlay.
        virtual void dismissOverlay() = 0;
        /// The switcher's segment; -1 for none. Only with several pages.
        virtual void showSegment(int index) = 0;
        /// Diagnostics only (PageCpuSampler).
        virtual void startCpuSampling() = 0;
        virtual void pageSelected(const std::string& element) = 0;
    };

    struct Setup {
        std::vector<std::string> elements;
        std::vector<std::string> titles;  // one per element (pageTitles)
        std::string slot;                 // for log lines; "page" is the content column's
        /// Drawer tabs: an element is instantiated by its page's first
        /// selection while the pages are active, not at the start.
        bool lazy = false;
        bool diagnostics = false;
    };

    PageSwitcher(Host& host, ShellConfig& config, Log& log, Setup setup)
        : host_(host), config_(config), log_(log), setup_(std::move(setup)) {}

    /// The state key that remembers the page by its element; "" for none.
    /// Only a click writes it.
    void setSelectionKey(std::string key) { selectionKey_ = std::move(key); }

    /// The view is there: creates the pages, selects the remembered one (or
    /// the first), then takes in an overlay that was set before.
    void start();

    /// Lazy pages: active loads the selected page. Loaded pages stay.
    void setActive(bool active);
    /// A click on the switcher. It dismisses the overlay first, then selects
    /// the page, even the one that was, and remembers it.
    void click(int index);
    /// The same without remembering. False before start and for no such page.
    bool showPage(int index);

    /// The overlay element, nullopt for none. The host has taken out the old
    /// view. Pinned now, or at the end of start().
    void setOverlay(std::optional<std::string> element);
    void setOverlayShown(bool shown);
    bool overlayShown() const { return overlayShown_; }
    /// It is wanted and there.
    bool overlayCovers() const { return overlayShown_ && overlay_ && overlayPinned_; }

    void tearDown();

    const std::vector<std::string>& elements() const { return setup_.elements; }
    const std::vector<std::string>& titles() const { return setup_.titles; }
    int selected() const { return selected_; }  // -1 for none
    std::string selectedElement() const { return selected_ >= 0 ? setup_.elements[static_cast<std::size_t>(selected_)] : std::string(); }
    std::string selectedTitle() const { return selected_ >= 0 ? setup_.titles[static_cast<std::size_t>(selected_)] : std::string(); }
    bool active() const { return active_; }

private:
    bool exists(int index) const { return index >= 0 && static_cast<std::size_t>(index) < loaded_.size(); }
    bool loaded(int index) const { return exists(index) && loaded_[static_cast<std::size_t>(index)]; }
    int remembered() const;
    void load(int index);
    void select(int index);
    void pin();
    void applyOverlay();
    void syncSegment();
    void uncover();

    Host& host_;
    ShellConfig& config_;
    Log& log_;
    const Setup setup_;
    std::string selectionKey_;
    std::vector<bool> loaded_;  // one per created page
    std::optional<std::string> overlay_;
    int selected_ = -1;
    bool started_ = false, active_ = false;
    bool overlayShown_ = false, overlayPinned_ = false;
    bool covered_ = false;  // as last logged
};

/// Diagnostics (meter=1): the process's CPU use over a few windows after
/// each page switch. Comparing pages while a track plays shows what hidden
/// pages cost. The view owns the timer and reads the clocks, in seconds.
class PageCpuSampler {
public:
    static constexpr double kWindow = 5.0;
    static constexpr int kWindows = 3;

    void start(double cpu, double now) { cpu_ = cpu; now_ = now; samples_ = 0; }
    /// The log line for the window that ends now.
    std::string sample(double cpu, double now, const std::string& pageTitle, bool playing);
    bool finished() const { return samples_ >= kWindows; }

private:
    double cpu_ = 0, now_ = 0;
    int samples_ = 0;
};

JL_COMPONENT_END
