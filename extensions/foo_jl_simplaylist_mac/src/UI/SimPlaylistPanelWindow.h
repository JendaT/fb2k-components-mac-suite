//
//  SimPlaylistPanelWindow.h
//  foo_simplaylist_mac
//
//  A panel on the Mac, as core's controller sees it (core/simplaylist/fb2k/PanelView.h): the views under one root and what
//  only the system can do. What the panel shows and does is the controller's. SDK. Main thread.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#import "SimPlaylistPanelList.h"
#include "simplaylist/fb2k/PanelView.h"

#include <functional>
#include <memory>
#include <optional>

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistFindBar, SimPlaylistTagField, SimPlaylistPanelMenu;

namespace simplaylist {

// What the window's surroundings do for it. All but none may be empty.
struct PanelAround {
    std::function<void()> landed;
    // The search the panel is part of, asked before any other in its window. None: it is in none.
    std::function<std::optional<bool>(jl::simplaylist::SearchMove)> embeddedSearch;
    std::function<void()> backToResults;                           // the window's search, whose results the Browser shows
    // In the system's place, for a picture of the panel or a test: opening a menu, the pixels in a point, and whether a
    // scroller's knob is held.
    std::function<void(SimPlaylistPanelMenu *, NSPoint)> showMenu;
    std::optional<double> scale;
    std::optional<bool> knobHeld;
};

class PanelWindow final : public jl::simplaylist::PanelView {
public:
    explicit PanelWindow(PanelAround around);
    ~PanelWindow() override;
    PanelWindow(const PanelWindow &) = delete;

    // Makes the views and tells the controller that the window is there.
    NSView *open(std::shared_ptr<jl::simplaylist::PanelInput> input);
    // The controller is told, and nothing reaches it any more.
    void close();

    NSView *root() const { return m_root; }
    NSScrollView *scroll() const { return m_scroll; }
    SimPlaylistPanelList *list() const { return m_list; }
    SimPlaylistPanelPart *part(jl::simplaylist::PanelPart part) const;
    SimPlaylistFindBar *_Nullable findBar() const { return m_find; }
    SimPlaylistTagField *_Nullable tagField() const { return m_tag; }
    SimPlaylistStatusPopover *statusList();
    void setStatusList(SimPlaylistStatusPopover *list);
    // What a drag of these offers other views and apps.
    static SimPlaylistDragSource *dragSource(const jl::simplaylist::PanelDragContent &content);
    PanelAround around;
#if SIMPLAYLIST_PROBE
    __weak SimPlaylistPanelMenu *_Nullable openMenu = nil;
#endif

    // The system's side, from the views' delegate.
    void sizesMayHaveChanged();
    void clipMoved();
    void holdChanged(bool held);
    void tagFieldEnds(jl::simplaylist::TagFieldEnd how);
    void statusListDidClose();
    void displayOptionsChanged();

    // --- PanelView ---
    jl::Size panelSize() const override;
    jl::Size listSize() const override;
    double scale() const override;
    double screenHeight() const override;
    jl::simplaylist::PanelScene scene() const override;
    bool listFocused() const override;
    bool reducesTransparency() const override;
    jl::TextMeasurer &measurer() override;
    jl::Size sortMark(bool descending) const override;
    double findBarHeight() const override;
    double overlayBars() const override;
    bool scrollHeld() const override;
    void endScrollHold() override;
    std::optional<jl::Point> mouse() const override;
    bool isAt(jl::Point at) const override;
    double doubleClickTime() const override;
    bool buttonsDown() const override;
    bool inputQueued() const override;
    void watchInput(bool on) override;
    void place(const jl::simplaylist::PanelFrames &frames) override;
    void placePill(std::optional<jl::Rect> frame) override;
    void setDocument(jl::Size content, jl::Point offset) override;
    void redraw(jl::simplaylist::PanelPart part) override;
    void redraw(jl::simplaylist::PanelPart part, const jl::Rect &area) override;
    void showAtOnce(const std::function<void()> &change) override;
    void drawNow() override;
    void lookChanged() override;
    void focus(jl::simplaylist::PanelPart part) override;
    void setCursor(jl::simplaylist::PanelPart part, jl::Cursor c) override;
    void setToolTip(jl::simplaylist::PanelPart part, std::string text, const jl::Rect &over) override;
    bool openTagField(const jl::simplaylist::TagFieldSpec &spec) override;
    void moveTagField(const jl::Rect &frame) override;
    std::string tagFieldText() const override;
    void closeTagField(bool focusAtOnce) override;
    void showMenu(jl::simplaylist::PanelPart part, jl::Point at, jl::simplaylist::PanelMenu menu) override;
    bool startDrag(jl::simplaylist::PanelDragContent content) override;
    void setClipboard(jl::simplaylist::PanelDragContent content) override;
    std::unique_ptr<jl::simplaylist::PanelDrop> clipboard() override;
    void askText(jl::simplaylist::TextPrompt prompt, std::function<void(std::optional<std::string>)> onMain) override;
    void showStatusList(std::vector<jl::simplaylist::status::ListRow> rows) override;
    void commandsChanged() override {}        // the Mac asks can() as a menu opens
    void configurationChanged() override {}   // the layout has the words
    void landed() override;
    void beep() override;
    bool toSearch(jl::simplaylist::SearchMove move) override;
    bool searchReachable(bool browserVisible) const override;
    bool navigate(const jl::simplaylist::BrowserLinks::Navigation &go, bool browserVisible) override;

private:
    struct Sizes {
        jl::Size panel, list;
        double bars = 0;
        bool operator==(const Sizes &) const = default;
    };
    Sizes sizes() const { return {panelSize(), listSize(), overlayBars()}; }
    void put(NSView *_Nullable view, const jl::Rect &frame);
    void showFindBar(bool shown);
    NSView *_Nullable viewOf(jl::simplaylist::PanelPart part) const;

    std::shared_ptr<jl::simplaylist::PanelInput> m_input;
    std::shared_ptr<jl::TextMeasurer> m_fonts;
    NSView *m_root = nil;
    NSScrollView *m_scroll = nil;
    SimPlaylistPanelList *m_list = nil;
    SimPlaylistPanelPart *m_header = nil, *m_band = nil, *m_pill = nil;
    SimPlaylistFindBar *m_find = nil;
    SimPlaylistTagField *m_tag = nil;
    SimPlaylistStatusPopover *m_statusList = nil;
    NSVisualEffectView *m_blur = nil;
    id m_hears = nil;                         // the views' delegate and observer
    id m_monitor = nil;
    Sizes m_told;
    mutable std::optional<double> m_screenScale;   // while in no window
    bool m_open = false, m_held = false, m_placing = false, m_tagEnding = false, m_inMonitor = false;
};

}  // namespace simplaylist

NS_ASSUME_NONNULL_END
