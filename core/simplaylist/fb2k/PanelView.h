#pragma once
#include "common/Drawing.h"
#include "common/Input.h"
#include "common/Services.h"
#include <SDK/foobar2000.h>
JL_COMPONENT_BEGIN(simplaylist)
// The border between core's PanelController and the window it runs in. PanelView is what the controller asks of the
// window: the Mac's view controller and windows/simplaylist's PanelWindow implement it. PanelInput is what the window
// tells and asks the controller, which implements it. The controller owns every model, the selection holder and the
// playlist callbacks, and holds no platform type. Points, y down. Main thread.
// Later slices add functions with a body, so that neither platform stops compiling.
struct RowPaintPlan; struct HeaderPlan; struct RoleBandPlan; struct StatusPillPlan;   // core/simplaylist, values
enum class PanelPart { List, Header, Band, FindBar, StatusPill };
enum class PanelCommand { SelectAll, Remove, Undo, Redo, Cut, Copy, Paste, Find, FindNext, FindPrevious };   // from the host's Edit menu, on the Mac also from the main menu
enum class DropEffect { None, Copy, Move, Link };
struct PanelFrames { Rect list, header, band, findBar, pill; bool headerShown = true, bandShown = false, findBarShown = false, pillShown = false; };
struct TagFieldSpec { Rect frame; std::string text; Font font; Align align = Align::Left; };
struct FindBarState { std::string text, status; bool canStep = false; };   // text: only what the field starts with; status: "3 of 12"
struct HostMenu { metadb_handle_list tracks; GUID caller{}; int before = 0; };   // the host's commands for these tracks go in ahead of our item `before`; 0: at the end
struct PanelDragContent {
    metadb_handle_list tracks; Bytes entities;                     // JSON of common/DragEntities.h
    std::string playlist; std::vector<std::size_t> positions;      // where they are from; the Mac's older payload for Plorg and Queue Manager needs them
};
// What is being dragged over the panel, or lies on the clipboard. Read when first asked for.
struct PanelDrop {
    virtual ~PanelDrop() = default;
    virtual bool ours() const = 0;                                 // from a panel of this component, still going on: the controllers share its capture
    virtual bool hasEntities() const = 0, hasTracks() const = 0, hasFiles() const = 0;   // hasFiles: files, folders and links
    virtual std::optional<Bytes> entities() = 0;
    virtual metadb_handle_list tracks() = 0;                       // the host's own formats
    virtual void resolveFiles(std::function<void(metadb_handle_list tracks)> onMain) = 0;   // later, in the drop's order; keeps the data by itself
};
struct PanelView {
    virtual ~PanelView() = default;
    // Facts, asked at any time
    virtual Size panelSize() const = 0;
    virtual Size listSize() const = 0;                             // the visible part of the list, scroll bars taken off
    virtual double scale() const = 0;
    virtual double screenHeight() const = 0;
    virtual bool shown() const = 0;                                // false for a tab in the background
    virtual bool listFocused() const = 0;
    virtual bool scrollHeld() const = 0;                           // the user holds the scroll bar
    virtual TextMeasurer& measurer() = 0;
    // Effects. None of them calls the controller back before it returns, except place(), focus(), showMenu() and startDrag()
    virtual void place(const PanelFrames& frames) = 0;             // may change listSize(): resized() comes inside
    virtual void setDocument(Size content, Point offset) = 0;      // size and position together, with no paint between
    virtual void redraw(PanelPart part) = 0;
    virtual void redraw(PanelPart part, const Rect& area) = 0;     // Windows draws the whole part anyway
    virtual void focus(PanelPart part) = 0;
    virtual void setCursor(PanelPart part, Cursor c) = 0;
    virtual void setToolTip(PanelPart part, std::string text, const Rect& over) = 0;   // empty text: none
    virtual void openTagField(const TagFieldSpec& spec) = 0;
    virtual std::string tagFieldText() const = 0;
    virtual void closeTagField() = 0;
    // chosen comes once, after the menu has closed: our id, or 0 for none and for a command of the host, which has run by
    // then. The Mac calls back later, Windows before showMenu() returns. The panel may be gone: the controller guards both.
    virtual void showMenu(PanelPart part, Point at, std::vector<MenuItem> items, std::optional<HostMenu> host, std::function<void(int id)> highlighted, std::function<void(int id)> chosen) = 0;
    virtual void startDrag(PanelDragContent content) = 0;          // from dragged(). dragEnded() follows: later on the Mac, inside this call on Windows
    virtual void setClipboard(PanelDragContent content) = 0;
    virtual std::unique_ptr<PanelDrop> clipboard() = 0;            // null: nothing usable
    virtual void commandsChanged() = 0;                            // playlist() or can() may answer differently: Windows renews the host's edit context
    virtual void configurationChanged() = 0;
    virtual void beep() = 0;
};
struct PanelInput {
    virtual ~PanelInput() = default;
    // Life
    virtual void opened() = 0;                                     // the window exists; before it nothing of PanelView is asked
    virtual void firstDrawn() = 0;                                 // once, after the list's first paint: status providers wait for it
    virtual void resized() = 0; virtual void shownChanged() = 0; virtual void focusChanged(bool focused) = 0;   // focusChanged: takes and gives back the host's selection holder
    virtual void themeChanged() = 0;                               // fonts too: every measured thing is stale
    // Saves, then lets go of tracks, lists and streams: EventPanel's saveForQuit and stopForQuit (PanelEvents.h), once,
    // whichever is asked first. On Windows this is, before PanelCallbacks::quit; the Mac doesn't call it. The window may outlive it.
    virtual void quitting() = 0;
    virtual std::string configuration() const = 0; virtual void configure(std::string_view words) = 0;   // the jl_* words; anything unknown is ignored
    // Painting: asked in paint, changes nothing
    virtual RowPaintPlan listPlan(const Rect& visible) const = 0;  // in document points; says which style, holds selection, focus, playing row, matches and drop mark
    virtual HeaderPlan headerPlan(Size size) const = 0;
    virtual RoleBandPlan bandPlan(Size size) const = 0; virtual StatusPillPlan pillPlan(Size size) const = 0;
    virtual FindBarState findBar() const = 0;
    virtual std::shared_ptr<const Image> cover(const std::string& key) const = 0;   // a key of the plan; null: the placeholder. A cover that arrives redraws the list
    // Mouse, keys, scrolling
    virtual double lineHeight() const = 0;                         // one line of the wheel and of the scroll bar's arrows
    virtual void scrolled(Point offset) = 0; virtual void scrollHeldChanged(bool held) = 0;   // scrolled: by the user, or at the edge during a drag
    virtual void pressed(PanelPart part, const PointerInput& p) = 0; virtual void dragged(PanelPart part, const PointerInput& p) = 0;
    virtual void released(PanelPart part, const PointerInput& p) = 0; virtual void pressCancelled(PanelPart part) = 0;
    virtual void hovered(PanelPart part, std::optional<Point> at) = 0;
    virtual bool wheel(const WheelInput& w) = 0;                   // true: taken (cover size); else the platform scrolls
    virtual bool wantsKey(const KeyInput& k) const = 0; virtual bool key(const KeyInput& k) = 0;
    // Menus and commands
    virtual void menuWanted(PanelPart part, std::optional<Point> at) = 0;   // none: from the keyboard, at the focused row
    virtual bool can(PanelCommand c) const = 0; virtual void run(PanelCommand c) = 0;
    virtual std::optional<std::size_t> playlist() const = 0;       // the host's number of the shown playlist, for the edit context; none: nothing shown
    virtual metadb_handle_list selectedTracks() const = 0; virtual GUID selectionType() const = 0;   // for the user's shortcuts of context commands
    // Drags and clipboard
    virtual DropEffect dragOver(PanelDrop& drop, Point at, unsigned modifiers) = 0;   // sets the drop mark
    virtual void dragLeft() = 0;
    virtual void dropped(PanelDrop& drop, Point at, unsigned modifiers) = 0;   // returns quickly; the source is blocked
    virtual void dragEnded(DropEffect effect) = 0;                 // of our own drag; Move is never reported by another program
    // Fields
    virtual void tagFieldEnded(bool save) = 0;
    virtual void findEdited(std::string_view text) = 0; virtual void findClosed() = 0;
};
// configuration: as from configuration(); empty for the defaults. view outlives the controller.
std::unique_ptr<PanelInput> makePanelController(PanelView& view, std::shared_ptr<const Services> services, std::string_view configuration);
JL_COMPONENT_END
