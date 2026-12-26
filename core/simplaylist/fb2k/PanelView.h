#pragma once
#include "common/Drawing.h"
#include "common/Host.h"
#include "common/Input.h"
#include "simplaylist/ArtHost.h"
#include "simplaylist/DropPlan.h"
#include "simplaylist/HeaderBarModel.h"
#include "simplaylist/PanelHostParams.h"
#include "simplaylist/RoleBandPlan.h"
#include "simplaylist/StatusViews.h"
#include "simplaylist/WheelRoute.h"
#include <SDK/foobar2000.h>
JL_COMPONENT_BEGIN(simplaylist)
// The border between core's PanelController and the window it runs in. PanelView is what the controller asks of the
// window: the Mac's view controller and windows/simplaylist's PanelWindow implement it. PanelInput is what the window
// tells and asks the controller, which implements it. The controller owns every model, the selection holder and the
// playlist callbacks, and holds no platform type. Main thread.
//
// Points, y down, from the part's top left corner; for the panel, from the panel's. The list is the exception:
// - What scrolls with it is in the document's points: setDocument, redraw, listPlan, the tag field and the tool tip's area.
// - What the pointer does is from the corner of the list's visible part, which doesn't move when the list scrolls: presses,
//   hovers, drags, menus, mouse() and isAt(). The document's point is that plus the offset.
//
// Timers, hops and the clock are Services'; opening a Preferences page is the host's ui_control. Neither is here.
struct RowPaintPlan; struct HeadingRun;                            // simplaylist/RowPaintPlan.h and HeadingText.h
struct PanelParts;                                                 // the component's other parts, which its Main makes; a window only hands them on
namespace BrowserLinks { struct Navigation; }

enum class PanelPart { List, Header, Band, FindBar, StatusPill };
enum class PanelCommand { SelectAll, Remove, Undo, Redo, Cut, Copy, Paste, Find, FindNext, FindPrevious };   // from the host's Edit menu, on the Mac also from the main menu
enum class DropEffect { None, Copy, Move, Link };
struct PanelFrames { Rect list, header, band, findBar; bool headerShown = true, bandShown = false, findBarShown = false; };   // in a panel too low for the rest the list's height is below 0
// Where the panel is on screen. The controller decides from it who has the status pill, which panel is a Browser that the user
// can see, and whether a saved position can be restored yet.
struct PanelScene {
    bool inWindow = false;                                         // it has a size that counts
    // Which window that is, only to be compared: on Windows the topmost one it lies in. In another one than before, what the
    // user had begun ends as if the panel had left, also when it moved straight there.
    const void* window = nullptr;
    bool windowShown = false, windowMinimised = false, windowActive = false;
    bool hidden = false;                                           // itself or anything it lies in, as a tab in the background
    bool hasArea = false;                                          // not wholly cut off by what it lies in
    bool shown() const { return inWindow && windowShown && !windowMinimised && !hidden; }   // Windows calls a minimised window visible, the Mac doesn't
    bool onScreen() const { return shown() && hasArea; }
    // Its place in the layout can be seen. What the user has begun there, a tag field or an open list, ends when this does,
    // and not with a window that is only minimised or hidden with its program.
    bool inPlace() const { return inWindow && !hidden; }
};
// How the panel is dressed, for the window to paint by.
struct PanelLook { PanelBackground background; ui::AccentMode accent = ui::AccentMode::None; ui::SizeVariant headerSize = ui::SizeVariant::Normal; };
struct PanelPointer : PointerInput {
    // The event's own, in seconds on Clock::awake's scale, which stops while the computer sleeps. Whatever is told of one
    // event has the very same number: the pill compares its press with the one that closed its list.
    double time = 0;
    bool focuses = false;                                          // a press that gave the list the focus
};
struct ToolTip { std::string text; Rect over; };                   // empty text: none
struct BandButton { std::string title, toolTip; };                 // empty title: no button
struct BandBack { bool shown = false, enabled = false; };          // the Browser's Back at the band's left end (S52), a chevron that takes no focus
struct TagFieldSpec { Rect frame; std::string text; Font font; Align align = Align::Left; std::string placeholder, spoken; };   // spoken: what a screen reader calls it
enum class TagFieldEnd { Return, Escape, Left };                   // Left: the focus went elsewhere
struct FindBarState { std::string text, status; bool canStep = false; };   // text: only what the field starts with; status: "3 of 12"
struct TextPrompt { std::string title, message, ok, cancel, text; };   // text: what its field starts with
enum class SearchMove { Back, PreviousSource, NextSource, Field };
enum class InputSeen { Press, Key, Modifiers };

// The host's commands for these tracks go in place of our item `slot`, which isn't shown itself.
struct HostMenu {
    metadb_handle_list tracks; GUID caller{}; int slot = 0;
    // Once the host's commands are made and before the menu opens: puts the decorators' actions behind the slot and sets
    // what has to be asked last. Not called if the host makes no menu: then none is shown, ours neither.
    std::function<void(std::vector<MenuItem>& items)> made = {};
};
struct MenuKey { int id = 0; KeyInput key; };
struct PanelMenu {
    std::vector<MenuItem> items;
    std::vector<MenuKey> keys = {};                                // shown beside our items with these ids. They are the list's keys, which work without the menu
    std::optional<HostMenu> host = {};
    bool layoutItems = false;                                      // ahead of ours, what the layout offers at this place
    // While it is open. The id of the item under the pointer, 0 for none; and a submenu that opens or closes, 0 for the menu itself.
    std::function<void(int id)> highlighted = {};
    std::function<void(int id, bool open)> submenu = {};
    // Always comes, once, and after submenu's last: our id, or 0 for none, for a command of the host, which has run by then,
    // and if no menu was shown at all. Before showMenu() returns or later. The panel may be gone: the controller guards both.
    std::function<void(int id)> chosen = {};
};

struct PanelDragContent {
    metadb_handle_list tracks; Bytes entities;                     // JSON of common/DragEntities.h
    // Where they are from; the Mac's older payload for Plorg and Queue Manager needs it. playlistIndex: the host's number, -1
    // for none. Their count is what the drag's picture says.
    std::string playlist; std::vector<std::size_t> positions; std::int64_t playlistIndex = -1;
    bool positionsOfActive = false;                                // so that an older reader, which takes them for the active playlist's, may have them
    bool captured = true;                                          // false: the tracks couldn't be read, and the payload says so
    bool movesFiles = false;                                       // outside, a drop moves the files unless the user says otherwise. Not on Windows
};
// What is being dragged over the panel, or lies on the clipboard. Read when first asked for.
// The controller takes what planDrop makes of the reader's answers. What it leaves is tracks()' and then resolveFiles', for a
// system whose data only the host can read; there the reader has the entities alone.
struct PanelDrop : DropReader {
    virtual bool ours() const = 0;                                 // from a panel of this component, still going on: the controllers share its capture
    // From the types alone, as nothing is read while a drag moves. hasTracks: another process's playlist payload or the host's
    // own formats; hasFiles: files, folders and links, and a text that isSupportedUrlText.
    virtual bool hasEntities() const = 0, hasTracks() const = 0, hasFiles() const = 0;
    virtual metadb_handle_list tracks() { return {}; }             // the host's own formats
    virtual bool resolveFiles(std::function<void(metadb_handle_list tracks)> /*onMain*/) { return false; }   // later, in the drop's order, also when the panel has closed; keeps the data by itself. False: nothing will come

    std::optional<drag::OrderedDrop> entities() override { return std::nullopt; }
    std::optional<Payload> payload() override { return std::nullopt; }
    std::optional<std::vector<std::string>> tidalRows() override { return std::nullopt; }
    std::optional<Locations> locations() override { return std::nullopt; }
    std::optional<std::vector<std::string>> files() override { return std::nullopt; }
    std::optional<std::vector<std::string>> webUrls() override { return std::nullopt; }
    std::optional<std::string> text() override { return std::nullopt; }
};

struct PanelView {
    virtual ~PanelView() = default;
    // Facts, asked at any time
    virtual Size panelSize() const = 0;
    virtual Size listSize() const = 0;                             // the visible part of the list, scroll bars taken off
    virtual double scale() const = 0;                              // the main screen's while the panel is in no window
    virtual double screenHeight() const = 0;
    virtual PanelScene scene() const = 0;
    virtual bool listFocused() const = 0;
    virtual bool reducesTransparency() const = 0;                  // the user's wish, or a system without glass
    virtual TextMeasurer& measurer() = 0;
    virtual Size sortMark(bool descending) const = 0;              // the header's chevron, as the window draws it
    virtual double findBarHeight() const = 0;
    virtual double overlayBars() const = 0;                        // how wide scroll bars are that lie over the list; 0 for those beside it
    // The user holds the scroll bar. A hold can end unseen: a controller that waits for its end looks again from time to
    // time, and says so with endScrollHold().
    virtual bool scrollHeld() const = 0;
    virtual void endScrollHold() = 0;

    // The pointer and the keyboard as they are now, for the links and the wait of a click on one
    virtual std::optional<Point> mouse() const = 0;                // over the list or not; none in no window
    virtual bool isAt(Point at) const = 0;                         // a press there would come to the list: nothing lies over it
    virtual double doubleClickTime() const = 0;                    // seconds
    virtual bool buttonsDown() const = 0;
    virtual bool inputQueued() const = 0;                          // a press or a key, which stays queued
    virtual void watchInput(bool on) = 0;                          // sawInput() gets every press and key in the process, before whoever it is for

    // Effects. None of them calls the controller back before it returns, except place(), setDocument(), focus(),
    // openTagField(), closeTagField(), showMenu(), startDrag(), askText(), showStatusList() and toSearch()
    virtual void place(const PanelFrames& frames) = 0;             // may change listSize(): resized() comes inside then
    // The pill, over the list; none: hidden. Apart from the rest, as its place comes from listSize(). Changes no size.
    virtual void placePill(std::optional<Rect> frame) = 0;
    // Size and position together, with no paint between and no animation. A scroll bar that comes or goes changes listSize():
    // resized() comes inside then. The controller keeps the offset within the document, the window takes it as it is, and
    // scrolled() doesn't come.
    virtual void setDocument(Size content, Point offset) = 0;
    virtual void redraw(PanelPart part) = 0;
    virtual void redraw(PanelPart part, const Rect& area) = 0;     // also of what is out of view, which the Mac may have drawn ahead. Windows draws the whole part anyway
    // What change does to the list is shown without animation, and is on screen when this returns: not a frame later.
    virtual void showAtOnce(const std::function<void()>& change) = 0;
    virtual void drawNow() = 0;                                    // what was asked for is on screen when this returns, also under an open menu
    virtual void lookChanged() = 0;                                // look() answers differently: every part is drawn anew
    virtual void focus(PanelPart part) = 0;                        // the find bar: its field, all of it selected
    virtual void setCursor(PanelPart part, Cursor c) = 0;
    virtual void setToolTip(PanelPart part, std::string text, const Rect& over) = 0;   // empty text: none. The list's is asked for: listToolTip(). The pill's is its whole line, which may be drawn shortened; it stays set while the pill is hidden
    virtual bool openTagField(const TagFieldSpec& spec) = 0;       // with the focus, all of it selected. False: it can't have it, and there is no field
    virtual void moveTagField(const Rect& frame) = 0;
    virtual std::string tagFieldText() const = 0;                  // as typed, also while a word is being composed
    // If the field has the focus, the list gets it: at once, or a turn later and only if nobody else has taken it by then.
    // tagFieldEnded() doesn't come from this. Called inside tagFieldEnded(Left), where the field is still ending, it lets go
    // of the field at once and takes it off the list a turn later.
    virtual void closeTagField(bool focusAtOnce) = 0;
    virtual void showMenu(PanelPart part, Point at, PanelMenu menu) = 0;
    // From dragged(). dragEnded() follows: later on the Mac, inside this call on Windows. False: nothing of it can be
    // dragged, and dragEnded() doesn't come.
    virtual bool startDrag(PanelDragContent content) = 0;
    virtual void setClipboard(PanelDragContent content) = 0;
    virtual std::unique_ptr<PanelDrop> clipboard() = 0;            // null: nothing usable
    virtual void askText(TextPrompt prompt, std::function<void(std::optional<std::string> text)> onMain) = 0;   // none: cancelled. The Mac answers before it returns
    // Opens it at the pill, or gives the open one its rows; no rows: closes it. statusListClosed() comes once for each time it
    // opened, inside this call if it is closed here, and once if it couldn't open.
    virtual void showStatusList(std::vector<status::ListRow> rows) = 0;
    virtual void commandsChanged() = 0;                            // playlist() or can() may answer differently: Windows renews the host's edit context
    virtual void configurationChanged() = 0;
    virtual void landed() = 0;                                     // a playlist's rows are in and at their place: what waits for a panel to show something may start
    virtual void beep() = 0;

    // The search this panel belongs to: the one it is part of, or else one in its window
    virtual bool toSearch(SearchMove move) = 0;                    // false: there is none that takes it. Field: only the one it is part of
    // Whether a link leads anywhere now, and the way there. browserVisible: the user can see a Browser panel.
    virtual bool searchReachable(bool browserVisible) const = 0;
    virtual bool navigate(const BrowserLinks::Navigation& go, bool browserVisible) = 0;   // false: no search takes it
};

struct PanelInput {
    virtual ~PanelInput() = default;
    // Life
    virtual void opened() = 0;                                     // the window exists; before it nothing of PanelView is asked
    virtual void firstDrawn() = 0;                                 // once, a turn after the list's first paint and never inside it: status providers wait for it
    // panelSize(), listSize() or overlayBars() isn't what it was at the last call, or at opened(). Only then: the controller
    // places things in here, which may bring one more call inside.
    virtual void resized() = 0;
    virtual void sceneChanged() = 0;                               // or that of the window it is in: also as that becomes the active one or no longer is, and once the panel lies in another window
    virtual void focusChanged(bool focused) = 0;                   // the list's: takes and gives back the host's selection holder
    virtual void themeChanged() = 0;                               // fonts too: every measured thing is stale. Also reducesTransparency()
    // Saves, then lets go of tracks, lists and streams, also if saving throws: EventPanel's saveForQuit and stopForQuit
    // (PanelEvents.h), each once, whoever asks first (PanelQuit.h). On Windows this is, before PanelCallbacks::quit; the Mac
    // doesn't call it. The window may outlive it.
    virtual void quitting() = 0;
    // The window goes. Nothing of PanelView is asked from here on, though the controller may live until a call that is under
    // way has returned.
    virtual void closed() = 0;
    // The jl_* words; anything unknown is ignored. Both at any time: Windows configures a panel before its window is there, and
    // asks after quitting(). Before opened() and after closed() configure() only keeps the words. In an open panel it makes the
    // panel anew: the tag field closes and is saved, the pill and its list go and may come again, Find stays as it is.
    virtual HostParameters configuration() const = 0; virtual void configure(const HostParameters& words) = 0;

    // Painting: asked in paint. The answers may be worked out then, and covers asked for, but nothing is redrawn or placed inside.
    virtual PanelLook look() const = 0;
    virtual RowPaintPlan listPlan(const Rect& visible, const Rect& dirty) = 0;   // says which style, holds selection, focus, playing row, matches and drop mark
    // What the plan names by a track or a group. Good until the next listPlan.
    virtual std::string_view rowText(std::int64_t track, int place) const = 0;
    virtual std::string_view rowGlyph(std::int64_t track) const = 0;   // a decoration's
    virtual std::vector<HeadingRun> heading(std::int64_t group, std::int64_t subgroup, bool caption) const = 0;   // subgroup -1: the album's. caption: the one under a cover; Grid's is in the album's face, with its duration on a line of its own
    virtual art::ArtPicturePtr cover(std::int64_t track) const = 0;   // by the first track of its group; null: the placeholder. The platform's own (ArtPictures), album colours in it. One that arrives redraws the list
    virtual bool coverComes(std::int64_t track) const = 0;   // with no cover yet: one is on its way. The Mac draws its placeholder as it draws a cover, sheen and all
    virtual HeaderPlan headerPlan(Size size, const Rect& dirty) const = 0;
    virtual BandButton bandButton() const = 0;
    virtual BandBack bandBack() const = 0;
    virtual RoleBandPlan bandPlan(Size size, std::optional<Rect> button) const = 0;   // button: where the window has put it (roleBandButton). Back is where roleBandBack has it
    virtual status::PillPlan pillPlan(Size size) const = 0;
    virtual FindBarState findBar() const = 0;
    virtual ToolTip listToolTip(Point at) const = 0;               // at: from the visible part's corner. As one is about to show, or at each hover
    virtual std::string spoken(PanelPart part) const = 0;          // for a screen reader: the pill's line, the list's caption at the focus

    // Mouse, keys, scrolling
    virtual double lineHeight() const = 0;                         // one line of the wheel and of the scroll bar's arrows
    // scrolled: the window has moved there, by the user, at the edge during a drag or by itself after a change of size. Within
    // the document, but for the Mac's bounce at its ends.
    virtual void scrolled(Point offset) = 0; virtual void scrollHeldChanged(bool held) = 0;
    // The primary button's alone. A secondary press, which on the Mac is also one with Control, brings menuWanted() and
    // nothing here. The capsule's corners (capsuleContains) are the list's.
    virtual void pressed(PanelPart part, const PanelPointer& p) = 0; virtual void dragged(PanelPart part, const PanelPointer& p) = 0;
    virtual void released(PanelPart part, const PanelPointer& p) = 0; virtual void pressCancelled(PanelPart part) = 0;
    virtual void hovered(PanelPart part, std::optional<Point> at) = 0;
    virtual bool cursorWanted(PanelPart part, Point at) = 0;       // the system asks anew which cursor: setCursor() comes inside. False: the system's own
    // Over the list or the pill. dx and dy above 0 are towards the end, as in WheelInput on Windows; AppKit's deltas are the
    // other way round. True: taken (cover size, larger away from the end); else the platform scrolls.
    virtual bool wheel(const WheelInput& w, WheelPhase phase) = 0;
    // A key while the list has the focus. shortcut: before the menu bar gets it; key: after, unless shortcut() took it.
    virtual bool shortcut(const KeyInput& k) = 0;
    virtual bool wantsKey(const KeyInput& k) const = 0; virtual bool key(const KeyInput& k) = 0;
    virtual void sawInput(InputSeen what, unsigned modifiers) = 0; // watchInput's

    // Menus and commands
    // A secondary press, or the keyboard's key: no point then, and the menu is at the focused row. On the list it ends
    // the tag field, as if the focus had left it, and a click that waits, and selects what the menu is about. On the header the
    // field stays, as it does for a press there that doesn't sort. The pill has no menu.
    virtual void menuWanted(PanelPart part, std::optional<Point> at) = 0;
    virtual void bandPressed() = 0;                                // its button
    virtual void bandBackPressed() = 0;
    virtual bool pillPressed() = 0;                                // by a screen reader. Whether the list is open now
    virtual bool can(PanelCommand c) const = 0; virtual void run(PanelCommand c) = 0;
    virtual std::optional<std::size_t> playlist() const = 0;       // the host's number of the shown playlist, for the edit context; none: nothing shown
    virtual metadb_handle_list selectedTracks() const = 0; virtual GUID selectionType() const = 0;   // for the user's shortcuts of context commands

    // Drags and clipboard. copy: the key that copies is held, Option on the Mac, Ctrl on Windows. Over the pill they are the list's
    virtual DropEffect dragOver(PanelDrop& drop, Point at, bool copy) = 0;   // sets the drop mark
    virtual void dragLeft() = 0;
    virtual bool dropped(PanelDrop& drop, Point at, bool copy) = 0;   // returns quickly; the source is blocked. False: not taken
    virtual void dragEnded(DropEffect effect) = 0;                 // of our own drag, also after closed() if the panel went meanwhile; Move is never reported by another program

    // Fields and the status list
    virtual void tagFieldEnded(TagFieldEnd how) = 0;               // the field stays until closeTagField(): after Return a tag that can't be saved leaves it open
    virtual void findEdited(std::string_view typed) = 0;
    virtual void findStepped(bool backward) = 0;                   // its buttons and Return
    virtual void findClosed(bool selectsMatch) = 0;                // by Escape, which selects the current match, or by its button
    virtual void statusListClosed(std::optional<double> pressTime) = 0;   // the time of the press that closed it, if one did
};
// words: as from configuration(); empty for the defaults. view outlives closed(). Shared, as whoever is calling a panel keeps it.
std::shared_ptr<PanelInput> makePanelController(PanelView& view, std::shared_ptr<const PanelParts> parts, const HostParameters& words);
JL_COMPONENT_END
