//
//  ColumnContents.h
//  foo_jl_shell
//
//  The content column below its pages: which panels the visualisation pane
//  has, which are parked, the overlay's element, and the pane's fold per
//  page (ShellPages.h, S2).
//

#pragma once

#include "shell/ShellConfig.h"
#include "shell/ShellGeometry.h"

#include <optional>

JL_COMPONENT_BEGIN(shell)

/// How the pane gets from the panels it has to the wanted ones. A panel
/// that stays or comes back keeps its element, running state and stream.
struct PanePlan {
    struct Panel {
        std::string element;
        PaneKind kind;
        std::optional<std::size_t> existing;  // else a new one
    };
    std::vector<std::size_t> remove;  // first, in this order
    std::vector<Panel> panels;        // the pane's order; an existing one is shown again
    /// Then hidden, out of the layout, but still in the window, so its
    /// element pauses and comes back at once.
    std::vector<std::size_t> park;
};
/// `existing`: the elements of today's panels, those in the pane first, then
/// the parked ones. `keep` lists what is parked rather than removed.
PanePlan planPane(const std::vector<std::string>& existing, const std::vector<std::string>& elements,
                  const std::vector<std::string>& keep);

class ColumnContents {
public:
    ColumnContents(ShellConfig& config, std::vector<std::string> elements, std::vector<std::string> keep, std::string overlay)
        : config_(config), elements_(std::move(elements)), keep_(std::move(keep)), overlay_(std::move(overlay)) {}

    static constexpr std::string_view kToggleName = "Visualisations";
    static constexpr std::string_view kShowTip = "Show Visualisations (right-click for modes)";
    static constexpr std::string_view kHideTip = "Hide Visualisations (right-click for modes)";

    const std::vector<std::string>& elements() const { return elements_; }
    const std::vector<std::string>& keep() const { return keep_; }
    const std::string& overlay() const { return overlay_; }  // "" for none
    /// Something shows when the pane opens: panels or an overlay.
    bool hasPane() const { return !elements_.empty() || !overlay_.empty(); }
    /// The overlay covers the pages exactly while the pane is open.
    bool overlayShown(bool open) const { return open && !overlay_.empty(); }

    struct Change {
        bool pane = false, overlay = false;
        bool any() const { return pane || overlay; }
    };
    Change set(std::vector<std::string> elements, std::vector<std::string> keep, std::string overlay);

    /// What to do with the overlay's slot, given the element of the one
    /// there is. Without an overlay the slot stays, hidden, so that coming
    /// back to its mode is instant.
    enum class OverlaySlot { Keep, Create, Replace };
    OverlaySlot overlaySlot(const std::optional<std::string>& current) const;

    /// S2, with the elements of the column's pages. The fold a page wants
    /// when it is selected; none if folds don't follow the page. Writes nothing.
    std::optional<bool> foldForPage(const std::vector<std::string>& pages, const std::string& element) const;
    /// pane_open. Read it before a toggle, which writes it, for the next.
    bool sharedOpen() const { return config_.loadInt(keys::kPaneOpen, 0) != 0; }
    /// After a toggle to `open` on page `selected` ("" for none): stores that
    /// page's fold and moves no other page.
    void rememberFold(const std::vector<std::string>& pages, const std::string& selected, bool open, bool sharedBefore);

private:
    bool followsPage(const std::vector<std::string>& pages) const;

    ShellConfig& config_;
    std::vector<std::string> elements_, keep_;
    std::string overlay_;
};

JL_COMPONENT_END
