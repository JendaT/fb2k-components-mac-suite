//
//  StylePreview.h
//  foo_simplaylist_mac
//
//  The live style preview (p6-design 2.7, D179) and the pin a run of committed style switches keeps (D190).
//
//  A pin is the item a style change keeps in place: the right-clicked track, read where it is on screen
//  (-[SimPlaylistView offsetOfPlaylistIndex:offset:]), or the viewport's own capture (-anchorIndex:offset:). A step into
//  the pin's own display style applies it exactly, so a revert puts the panel back as it was; a step into another style
//  re-bases it for the column header that goes or comes (anchorAcrossStyles, D177), from the first track at or below the
//  viewport's top for a capture (anchorAtOrBelowTop).
//
//  StylePreview is the session while the Display Style menu is open (UI/SimPlaylistStyleMenu.h): each highlighted option
//  is the settings as stored with that choice taken, at the pin; nothing is written, so no other panel moves. On a panel
//  showing a linked playlist or the search view, "Same as Playlists" is the settings as stored in the ordinary style,
//  display_style, which the caller hands in (display-profiles design A.5, answer 4). A
//  SettingsChanged load that comes meanwhile keeps the choice shown over it (overlay), so another panel's change can't undo
//  the preview. A revert goes back to the stored settings at the pin exactly; a commit is the choice the item's action
//  stores, which the session already shows, so the load its notification sets off finds nothing to apply.
//
//  The welcome sheet drives the same session (D310): while it is up, each panel that follows the global style shows the
//  sheet's look (PreviewLook: the display style, and the row size or the tile size, as Done would store them) over the
//  stored settings, at the pin, with nothing written. Each session has one owner, the menu or the welcome sheet, and
//  only its owner's calls change it: a menu opened on a panel the sheet previews on begins nothing, shows nothing, commits
//  no step and neither reverts nor ends the sheet's session. Done ends it on the settings as then stored (keep): they
//  hold what it showed, so its step finds nothing to apply. Skip, closing and the quit revert it. The sheet's session lasts
//  as long as the sheet is up and leaves the panels in use, so its pin holds only while the pin's tracks are where its last
//  step left them on screen, in a clip of the same size, in the playlist it was read in (pinHolds, D313); after a scroll, a
//  resize, a playlist switch or a regroup that moved them, the next step, the keep or the revert goes by a pin read again
//  where the panel is (repin). A reload of the rows that moves nothing on screen keeps it, so Skip still lands exactly
//  where the session began.
//
//  StyleSwitchPin is D190's: a committed switch from or to Rows or Grid (isStyleSwitch) takes a fresh pin from the capture,
//  and keeps it while the viewport is where that switch left it (no scroll, no resize, no push between: ViewportMark). The
//  next switch then re-bases from that first pin, not from a capture of the style in between, so List -> Rows light ->
//  Rows none -> List comes back to the same track and offset, as a revert would. A fresh pin gives exactly the anchor the
//  controller gave before D190. A Display Style menu's session whose menu names no track in view begins with the pin
//  held (heldOr), and its commit holds that pin again, so switches chosen from the menu, alone or between switches set
//  off through the config, re-base from the same first pin too. A pin read in one playlist is never held for another
//  (holdCommitted, keepThroughRevert), and an edit to its playlist mid-session moves it with its tracks (movePinThrough).
//
//  Header-only, no SDK and no Foundation. Tested by Tests/StylePreviewTests.mm, which runs the D190 sequence on a view.
//

#pragma once

#include "DisplayStyle.h"
#include "DisplayStyleOptions.h"
#include "ScrollAnchor.h"
#include "SimPlaylistSettings.h"
#include "common/Base.h"

#include <cmath>
#include <cstdint>
#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

// The item a style change keeps in place.
struct StylePin {
    ScrollAnchor anchor;              // as read, in the pin's style: a step into that style applies it exactly
    ScrollAnchor across;              // a step into another style starts from this: the anchor, or for a capture the first
                                      // track at or below the viewport's top
    int64_t style = kDisplayStyleList;   // the display style it was read in
    double headerTop = 0;             // the column header's height above the list then, 0 with none shown
};

// A track where it is on screen, the offset -offsetOfPlaylistIndex:offset: gives: the right-clicked track, or a selected
// track in view. It keeps its screen y, so a step into another style starts from it as it is.
inline StylePin pinOfItem(const ScrollAnchor &item, int64_t style, double headerTop) {
    return StylePin{item, item, style, headerTop};
}

// The viewport's capture, and the offset the track after it reads as if it were the first in view (none for the last
// track): into another style from the first track at or below the top (anchorAtOrBelowTop), as the controller's switch
// has done since Y4.
inline StylePin pinOfCapture(const ScrollAnchor &captured, std::optional<double> nextOffset, int64_t style, double headerTop) {
    return StylePin{captured, anchorAtOrBelowTop(captured, nextOffset), style, headerTop};
}

// What a step to settings of this display style, with this column header height above the list, applies. Into the pin's
// own style, the pin as read; into another, re-based for the header that went or came (D177).
inline ScrollAnchor pinnedAnchor(const StylePin &pin, int64_t style, double headerTop) {
    if (style == pin.style) return pin.anchor;
    return anchorAcrossStyles(pin.across, false, pin.headerTop - headerTop);
}

// What a preview step was, as the probe's style_preview mark says it (Core/OpenPathTimers.h).
enum class StylePreviewKind : int32_t {
    Choice = 1,  // a highlighted option, or the settings as stored for a title or nothing
    Revert = 2,  // the menu closed with nothing chosen, or the welcome sheet's Skip, closing or quit: the settings as
                 // stored, at the pin
    Commit = 3,  // an option chosen: what shows it, before its keys are written; or the welcome sheet's Done (keep): the
                 // settings as stored once its keys are written
    Look = 4,    // the welcome sheet's look (D310), over the settings as stored
};

// Who began a session: the Display Style menu, or the welcome sheet (D310). Only the owner's calls change it.
enum class StylePreviewOwner {
    Menu,
    Welcome,
};

// What the welcome sheet shows over the stored settings (D310): each key Done would write, as the loader reads it back
// (Integration/SimPlaylistSettingsLoader.mm). The row size comes with the row height the loader gives it
// (shared/UIStyles.h's rowHeight, which Core can't include), and the header row's height follows as the loader computes
// it. A key left out stays as stored.
struct PreviewLook {
    std::optional<int64_t> displayStyle;  // display_style
    std::optional<int64_t> displaySize;   // display_size, with rowHeight
    double rowHeight = 0;              // displaySize's row height; 0 without it
    std::optional<int64_t> gridTileSize;  // grid_tile_size

    bool operator==(const PreviewLook &) const = default;
};

// The settings with the look taken, as loadSettings() reads them once its keys are stored: the style accepted, the tile
// size clamped (DisplayStyle.h), the row size as stored with its row height and the header row's height from it.
inline SimPlaylistSettings applyLook(const SimPlaylistSettings &settings, const PreviewLook &look) {
    SimPlaylistSettings next = settings;
    if (look.displayStyle) next.displayStyle = acceptedDisplayStyle(*look.displayStyle);
    if (look.displaySize) {
        next.displaySize = *look.displaySize;
        next.rowHeight = look.rowHeight;
        next.headerHeight = groupHeaderHeight(next.rowHeight, next.headerStyle, next.groupHeaderSpacing);
    }
    if (look.gridTileSize) next.gridTileSize = acceptedGridTileSize(*look.gridTileSize);
    return next;
}

// Where the viewport stands, as far as the switch pin cares (D190): its top, the clip's size, the document's height, and the
// layout's generation, which moves on with every reload of the rows (a push, an edit's refresh, a correction). Anything
// else that moves the viewport moves one of the first four. The switch pin isn't moved through edits, so a reload, which
// every edit brings, lets it go. The welcome sheet's pin is, and goes by PinPlace instead.
struct ViewportMark {
    double top = 0;
    double width = 0;
    double height = 0;
    double documentHeight = 0;
    uint64_t generation = 0;
};

// The same viewport: every field the same, the points within kViewportMarkSlopPt, which is far below a pixel and above
// what a round trip through an offset leaves in a double.
inline constexpr double kViewportMarkSlopPt = 0.01;
inline bool sameViewport(const ViewportMark &a, const ViewportMark &b) {
    return a.generation == b.generation && std::fabs(a.top - b.top) <= kViewportMarkSlopPt &&
           std::fabs(a.width - b.width) <= kViewportMarkSlopPt && std::fabs(a.height - b.height) <= kViewportMarkSlopPt &&
           std::fabs(a.documentHeight - b.documentHeight) <= kViewportMarkSlopPt;
}

// Where the welcome sheet's last step left its pin (D313): the clip's size, and where the pin's tracks are on screen, as
// -offsetOfPlaylistIndex:offset: reads them (none for a track with no row). The pin names tracks and their screen offsets,
// so this is what it goes by. The clip's top in the document, the document's height and the layout's generation don't
// count: a reload that regroups above the view moves the first two with the session holding the viewport's top track to
// the pixel, and one that changes no group moves only the generation, while nothing moves on screen. A regroup between the
// viewport's top and a pinned track does move that track on screen, with no other field of the viewport's mark changed,
// so the tracks' own offsets are compared rather than the mark less its generation.
struct PinPlace {
    double width = 0;
    double height = 0;
    std::optional<double> anchor;  // the pin's anchor track
    std::optional<double> across;  // the track a step into another style starts from (the anchor's for a track's pin)
};

// The same place: the sizes and the offsets within kViewportMarkSlopPt, a track with no row on both sides or neither.
inline bool samePinPlace(const PinPlace &a, const PinPlace &b) {
    auto same = [](const std::optional<double> &x, const std::optional<double> &y) {
        if (x.has_value() != y.has_value()) return false;
        return !x || std::fabs(*x - *y) <= kViewportMarkSlopPt;
    };
    return std::fabs(a.width - b.width) <= kViewportMarkSlopPt && std::fabs(a.height - b.height) <= kViewportMarkSlopPt &&
           same(a.anchor, b.anchor) && same(a.across, b.across);
}

// List's sideways scroll as a preview session holds it (SimPlaylistColumnsController's -holdHorizontalOriginForPreview):
// taken as a session begins in List, put back when a step lands in List again (Rows and Grid take it to 0), let go at the
// session's end. The welcome sheet's steps note where they left it (landed); before its next step, the keep or the revert,
// a sideways scroll in List since then is the user's, and the hold takes it (follow, D313), so neither puts back what the
// user scrolled away from. A menu's session notes nothing, so its hold never moves.
class PreviewOriginHold {
public:
    const std::optional<double> &held() const { return m_held; }
    void hold(double x) {
        m_held = x;
        m_landed.reset();
    }
    void release() {
        m_held.reset();
        m_landed.reset();
    }
    void landed(double x) {
        if (m_held) m_landed = x;
    }
    // Before a welcome step: true when the hold took x, the panel showing List and scrolled sideways since the last step.
    bool follow(double x, bool inList) {
        if (!m_held || !m_landed || !inList || x == *m_landed) return false;
        m_held = x;
        m_landed = x;
        return true;
    }

private:
    std::optional<double> m_held;
    std::optional<double> m_landed;  // where the welcome sheet's last step left it
};

// What a preview step applies: the settings, and where the pinned item lands.
struct StylePreviewStep {
    SimPlaylistSettings settings;
    ScrollAnchor anchor;
};

// The session while the menu is open, or while the welcome sheet is up (D310). headerTop, wherever a step takes it, is a
// callable from settings to the column header's height above the list under them, 0 where it's hidden (the controller's
// showsColumnHeaderFor:). The menu's calls take the default owner; the welcome sheet's pass StylePreviewOwner::Welcome.
class StylePreview {
public:
    bool active() const { return m_active; }
    bool committed() const { return m_committed; }
    StylePreviewOwner owner() const { return m_owner; }
    // The option shown over the stored settings, -1 for none: the stored settings themselves; kStyleChoiceSameAsPlaylists
    // for "Same as Playlists". Always -1 in the welcome sheet's session.
    int64_t choice() const { return m_choice; }
    // The welcome sheet's look shown over the stored settings, none before its first or in the menu's session.
    const std::optional<PreviewLook> &look() const { return m_look; }
    const StylePin &pin() const { return m_pin; }

    // The menu opened, or the welcome sheet's first change came. A session already under way carries on as it is, its
    // owner, its pin and what it shows kept: false then.
    bool begin(const StylePin &pin, StylePreviewOwner owner = StylePreviewOwner::Menu) {
        if (m_active) return false;
        m_active = true;
        m_committed = false;
        m_owner = owner;
        m_choice = -1;
        m_ordinary.reset();
        m_look.reset();
        m_landed.reset();
        m_pin = pin;
        return true;
    }

    // A highlighted option, by its index in kDisplayStyleChoices; -1 (a title, a separator, nothing) or one out of range
    // previews the stored settings. Outside a session, after a commit, or in the welcome sheet's session, nothing
    // changes: what the session shows over the stored settings, at the pin.
    // kStyleChoiceSameAsPlaylists, on a linked or search view panel (display-profiles design A.5, answer 4), shows the
    // stored settings in the ordinary style: ordinary is display_style as stored, which the panel's own stored settings
    // don't carry (they hold the kind's style). Without ordinary it previews the stored settings, as -1 does.
    template <class HeaderTop>
    StylePreviewStep preview(const SimPlaylistSettings &stored, int64_t choice, HeaderTop &&headerTop,
                             std::optional<DisplayStyle> ordinary = std::nullopt) {
        if (m_active && !m_committed && m_owner == StylePreviewOwner::Menu) take(choice, ordinary);
        return stepTo(overlay(stored), headerTop);
    }

    // The welcome sheet's look, over the stored settings, at the pin (D310). Outside a session, after a keep, or in the
    // menu's session, nothing changes.
    template <class HeaderTop>
    StylePreviewStep previewLook(const SimPlaylistSettings &stored, const PreviewLook &look, HeaderTop &&headerTop) {
        if (m_active && !m_committed && m_owner == StylePreviewOwner::Welcome) m_look = look;
        return stepTo(overlay(stored), headerTop);
    }

    // The settings a load shows while a session is under way: the option or the look shown, over the settings as stored.
    // Outside one, as stored. "Same as Playlists" shows them in the ordinary style its preview or commit was given, the
    // options as stored (withLayoutStyle's fold).
    SimPlaylistSettings overlay(const SimPlaylistSettings &stored) const {
        if (!m_active) return stored;
        if (m_owner == StylePreviewOwner::Welcome) return m_look ? applyLook(stored, *m_look) : stored;
        if (m_choice == kStyleChoiceSameAsPlaylists) return withLayoutStyle(stored, m_ordinary);
        if (m_choice < 0) return stored;
        return applyChoice(stored, kDisplayStyleChoices[m_choice]);
    }

    // The menu closed with nothing chosen, or the welcome sheet's Skip, closing or quit: the stored settings at the pin,
    // and the session is over. None after a commit or a keep, with no session, or for another owner's session: the
    // commit's own SettingsChanged has applied what's stored.
    template <class HeaderTop>
    std::optional<StylePreviewStep> revert(const SimPlaylistSettings &stored, HeaderTop &&headerTop,
                                           StylePreviewOwner owner = StylePreviewOwner::Menu) {
        if (!m_active || m_committed || m_owner != owner) return std::nullopt;
        m_choice = -1;
        m_ordinary.reset();
        m_look.reset();
        const StylePreviewStep step = stepTo(stored, headerTop);
        end(owner);
        return step;
    }

    // An option chosen: the step that shows it, at the pin (a panel showing it already finds nothing to apply), then the
    // session is committed. The item's action then stores the choice and posts SettingsChanged; the load that sets off
    // keeps the choice shown (overlay), which is what's now stored, so nothing differs. A revert after it does nothing.
    // None outside a session: the stored choice's SettingsChanged applies it as any settings change, at the capture. None
    // in the welcome sheet's session either, which the choice's SettingsChanged leaves showing its look.
    // "Same as Playlists" commits as preview shows it, with the ordinary style given.
    template <class HeaderTop>
    std::optional<StylePreviewStep> commit(const SimPlaylistSettings &stored, int64_t choice, HeaderTop &&headerTop,
                                           std::optional<DisplayStyle> ordinary = std::nullopt) {
        if (!m_active || m_owner != StylePreviewOwner::Menu) return std::nullopt;
        if (!m_committed) take(choice, ordinary);
        m_committed = true;
        return stepTo(overlay(stored), headerTop);
    }

    // The welcome sheet's Done, once its keys are written (D310): the settings as now stored, at the pin. They hold the
    // look shown, so a panel showing it finds nothing to apply; a key that didn't take shows as stored. The session is
    // committed then: nothing shows over the stored settings, and a revert does nothing. None outside the sheet's session.
    template <class HeaderTop>
    std::optional<StylePreviewStep> keep(const SimPlaylistSettings &stored, HeaderTop &&headerTop) {
        if (!m_active || m_owner != StylePreviewOwner::Welcome) return std::nullopt;
        m_look.reset();
        m_committed = true;
        return stepTo(stored, headerTop);
    }

    // Where the welcome sheet's step left its pin, once it has applied: the clip's size from the viewport's mark, and where
    // the pin's tracks are on screen, offsetOf giving a track's offset (std::optional<double>, none with no row) as
    // -offsetOfPlaylistIndex:offset: reads it. Nothing in the menu's session.
    template <class OffsetOf>
    void landed(const ViewportMark &mark, OffsetOf &&offsetOf) {
        if (m_active && m_owner == StylePreviewOwner::Welcome) m_landed = placeOfPin(mark, offsetOf);
    }

    // The pin still names what the panel shows: in the welcome sheet's session, the playlist on screen is the one it was
    // read in, and its tracks are where the last step left them on screen in a clip of the same size (PinPlace, D313: no
    // scroll, no resize, no regroup that moved them; a reload that moved nothing on screen keeps it, and an edit's moves
    // the pin with its tracks first, movePinThrough). The sheet leaves the panels in use while it is up, where a menu
    // tracks every event while it is open, so the menu's session always holds it, and so does no session.
    template <class OffsetOf>
    bool pinHolds(const ViewportMark &now, bool samePlaylist, OffsetOf &&offsetOf) const {
        if (!m_active || m_owner != StylePreviewOwner::Welcome) return true;
        return samePlaylist && m_landed && samePinPlace(*m_landed, placeOfPin(now, offsetOf));
    }

    // The welcome sheet's pin read again where the panel is now, as the session began, when it no longer holds
    // (pinHolds): its next step, the keep or the revert goes by it, so nothing jumps back to where the session began. The
    // look shown stays. Nothing in the menu's session, after a keep, or with no session.
    void repin(const StylePin &pin) {
        if (!m_active || m_committed || m_owner != StylePreviewOwner::Welcome) return;
        m_pin = pin;
        m_landed.reset();
    }

    // An edit to the playlist the pin was read in, while the session is under way: the pin follows the tracks it names,
    // as the session's held position does (PlaylistViewportSession::holdPositionThrough), translate giving where a track
    // is now (translateIndex through the edit's deltas for that playlist). The offsets stay, as the session keeps the
    // viewport's track where it was on screen. Outside a session, nothing.
    template <class Translate>
    void movePinThrough(Translate &&translate) {
        if (!m_active) return;
        m_pin.anchor.index = translate(m_pin.anchor.index);
        m_pin.across.index = translate(m_pin.across.index);
    }

    // The session is over: after a commit's SettingsChanged, a turn after the menu went away, or after the welcome sheet's
    // keep. Nothing for another owner's session.
    void end(StylePreviewOwner owner = StylePreviewOwner::Menu) {
        if (m_active && m_owner != owner) return;
        m_active = false;
        m_committed = false;
        m_owner = StylePreviewOwner::Menu;
        m_choice = -1;
        m_ordinary.reset();
        m_look.reset();
        m_landed.reset();
    }

private:
    static int64_t validChoice(int64_t choice) {
        return choice >= 0 && choice < (int64_t)kDisplayStyleChoiceCount ? choice : -1;
    }

    // The choice shown from now on: a table option, "Same as Playlists" with the ordinary style it shows, or -1.
    void take(int64_t choice, std::optional<DisplayStyle> ordinary) {
        if (choice == kStyleChoiceSameAsPlaylists && ordinary) {
            m_choice = choice;
            m_ordinary = ordinary;
            return;
        }
        m_choice = validChoice(choice);
        m_ordinary.reset();
    }

    template <class HeaderTop>
    StylePreviewStep stepTo(const SimPlaylistSettings &settings, HeaderTop &&headerTop) const {
        return StylePreviewStep{settings, pinnedAnchor(m_pin, settings.displayStyle, headerTop(settings))};
    }

    template <class OffsetOf>
    PinPlace placeOfPin(const ViewportMark &mark, OffsetOf &&offsetOf) const {
        return PinPlace{mark.width, mark.height, offsetOf(m_pin.anchor.index), offsetOf(m_pin.across.index)};
    }

    bool m_active = false;
    bool m_committed = false;
    StylePreviewOwner m_owner = StylePreviewOwner::Menu;
    int64_t m_choice = -1;
    std::optional<DisplayStyle> m_ordinary;  // what "Same as Playlists" shows, while it is m_choice
    std::optional<PreviewLook> m_look;
    std::optional<PinPlace> m_landed;  // the welcome sheet's: where its last step left the pin
    StylePin m_pin;
};

// A settings change the switch pin goes by: it changes the display style or one of the style options (List's header style,
// Rows' group headers, Grid's tile size), and List isn't on both sides of it. A change within List keeps List's own path,
// the anchor as captured, as before phase 6.
inline bool isStyleSwitch(const SimPlaylistSettings &from, const SimPlaylistSettings &to) {
    if (from.displayStyle == kDisplayStyleList && to.displayStyle == kDisplayStyleList) return false;
    return from.displayStyle != to.displayStyle || from.headerStyle != to.headerStyle ||
           from.rowsGroupHeaders != to.rowsGroupHeaders || from.gridTileSize != to.gridTileSize;
}

// D190's pin, across committed switches.
class StyleSwitchPin {
public:
    // The pin a switch goes by: the one held, while the viewport is where the last switch left it, else fresh, which is
    // held from now on. landed() says where this switch leaves it.
    const StylePin &pinFor(const ViewportMark &now, const StylePin &fresh) {
        if (!holds(now)) m_pin = fresh;
        m_landed.reset();
        return *m_pin;
    }

    // Where a switch left the viewport, once it has applied: the next switch keeps the pin if nothing has moved it since.
    void landed(const ViewportMark &mark) {
        if (m_pin) m_landed = mark;
    }

    // A pin held from now on, where the viewport is: a committed preview's, whose steps went by its own pin.
    void hold(const StylePin &pin, const ViewportMark &mark) {
        m_pin = pin;
        m_landed = mark;
    }

    // A committed preview's pin, held (hold) while the playlist on screen is the one it was read in. After a switch to
    // another while the menu was open, its index names another track there: it goes (drop), so no later menu session or
    // switch applies it.
    void holdCommitted(const StylePin &pin, const ViewportMark &mark, bool samePlaylist) {
        if (samePlaylist) {
            hold(pin, mark);
        } else {
            drop();
        }
    }

    // A reverted preview that began with this pin held: kept where the revert left the viewport if that's where the
    // preview found it, the layout's generation aside (the preview's own applies move it on), and the playlist on screen
    // is still the one it was held in. Otherwise it goes.
    void keepThroughRevert(const ViewportMark &atPreview, const ViewportMark &now, bool samePlaylist) {
        ViewportMark before = atPreview;
        before.generation = now.generation;
        if (samePlaylist && sameViewport(before, now)) {
            landed(now);
        } else {
            drop();
        }
    }

    // Any other change: what it did to the viewport isn't a switch's.
    void drop() {
        m_pin.reset();
        m_landed.reset();
    }

    // A pin is held and the viewport is where it was left.
    bool holds(const ViewportMark &now) const {
        return m_pin && m_landed && sameViewport(*m_landed, now);
    }

    // The pin a Display Style menu's session begins with when its menu names no track in view (the empty-space menu, or
    // the column header menu with no selected track in view): the one held, while the viewport is where the last switch
    // left it, else the capture. A right-clicked or selected track in view is the session's pin as it is (D179).
    StylePin heldOr(const ViewportMark &now, const StylePin &capture) const { return holds(now) ? *m_pin : capture; }

    const std::optional<StylePin> &pin() const { return m_pin; }

private:
    std::optional<StylePin> m_pin;
    std::optional<ViewportMark> m_landed;
};

JL_COMPONENT_END
