//
//  KindStyle.h
//  foo_simplaylist_mac
//
//  Display style by playlist kind (display-profiles design A.2-A.4): a panel's style comes from its layout's jl_style,
//  else from the kind of the playlist it shows, else from display_style.
//
//  Kinds (A.2):
//    Main     every other playlist, Now Playing included          display_style, as before
//    Linked   a playlist jl.playlist.kinds marks linked:*         linked_display_style, default 1 (Rows)
//    Search   a role:browser panel, and, while Browsing is on,    search_display_style, default -1 ("Same as Playlists")
//             the Browser playlist in any panel
//    Radio    the two above while the Browser holds a source's    radio_display_style, default 1 (Rows)
//             radio (S50), and a playlist marked radio:*
//  The router's role wins over a mark: the Browser is Search or Radio, Now Playing is Main. Linked wins over Radio.
//
//  The three kind keys hold -1 ("Same as Playlists": display_style), or 0, 1, 2 (List, Rows, Grid). A missing key, or any
//  other value, reads as the kind's default. Nothing here reads or writes the store: the caller hands in what it read,
//  through callables called only when the answer needs them, so a Main playlist with Browsing off reads no owner key and
//  no kind key (A.8).
//
//  The kind's style is a second pin of jl_style's shape (DisplayStyle.h's withLayoutStyle): the controller's
//  -panelStoredSettings folds it into every load, so a preview or a revert steps to the kind's style, not Main's (C1).
//
//  Editing (A2b, A.5): the Display Style menu on a linked, search view or radio panel stores the style in that kind's key
//  and offers "Same as Playlists" (panelChoiceKeyWrites with a kind); Preferences' three pop-ups (kindPopup*); the option
//  pop-ups enabled over the styles in use (kindStylesInUse, M1); the search strip's icons (searchStripKeyWrite, H6).
//
//  Header-only, no SDK and no Foundation. Tested by Tests/KindStyleTests.cpp.
//

#pragma once

#include "DisplayStyle.h"
#include "DisplayStyleOptions.h"
#include "PlaylistRef.h"
#include "SimPlaylistSettings.h"
#include "../../../../shared/jl_playlist_kinds.h"

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <utility>
#include <vector>

namespace simplaylist {

enum class PlaylistKind { Main, Linked, Search, Radio };

// For the probe's lines: main, linked, search, radio.
constexpr const char *kindName(PlaylistKind kind) {
    switch (kind) {
        case PlaylistKind::Linked: return "linked";
        case PlaylistKind::Search: return "search";
        case PlaylistKind::Radio: return "radio";
        case PlaylistKind::Main: break;
    }
    return "main";
}

// A panel's role bind, as far as its kind goes (jl_bind=role:browser, role:nowplaying, or neither).
enum class KindRoleBind { None, Browser, NowPlaying };

// The kind keys' "Same as Playlists": the kind follows display_style.
constexpr int64_t kKindStyleSameAsPlaylists = -1;

// A kind key's stored value as this build reads it: -1, 0, 1 or 2 as stored; anything else as fallback, the kind's
// default, which is also what the caller's read gives for a missing key.
constexpr int64_t acceptedKindStyle(int64_t stored, int64_t fallback) {
    return stored >= kKindStyleSameAsPlaylists && stored <= kDisplayStyleGrid ? stored : fallback;
}

// The style an accepted kind value pins: none for "Same as Playlists".
inline std::optional<DisplayStyle> kindStylePin(int64_t accepted) {
    if (accepted == kKindStyleSameAsPlaylists) return std::nullopt;
    return acceptedDisplayStyle(accepted);
}

// The kind of what a panel shows (A.2, I7). The callables are called in this order and only as far as the answer needs:
//   browsingOn()       bool: Browsing is on (the router's cache once it has applied, else the mode as it will read it)
//   browserOwner()     std::optional<PlaylistRef>: jl.browsing.owner.browser; only while Browsing is on
//   browserRadio()     bool: the Browser holds a source's radio (S50); only for the Browser, Browsing on
//   markedKind(ref)    PlaylistKind: what the marks name ref, Linked or Radio, else Main
//   nowPlayingOwner()  std::optional<PlaylistRef>: jl.browsing.owner.nowplaying; only for a marked playlist, Browsing on
// A role:browser panel is Search, or Radio, whatever it shows, and a role:nowplaying panel Main, with no read. With no
// playlist, Main.
template <class BrowsingOn, class BrowserOwner, class BrowserRadio, class MarkedKind, class NowPlayingOwner>
PlaylistKind panelKind(KindRoleBind role, const std::optional<PlaylistRef> &shown, BrowsingOn &&browsingOn,
                       BrowserOwner &&browserOwner, BrowserRadio &&browserRadio, MarkedKind &&markedKind,
                       NowPlayingOwner &&nowPlayingOwner) {
    if (role == KindRoleBind::Browser) return browsingOn() && browserRadio() ? PlaylistKind::Radio : PlaylistKind::Search;
    if (role == KindRoleBind::NowPlaying || !shown) return PlaylistKind::Main;
    const bool on = browsingOn();
    if (on && browserOwner() == shown) return browserRadio() ? PlaylistKind::Radio : PlaylistKind::Search;
    const PlaylistKind marked = markedKind(*shown);
    if (marked == PlaylistKind::Main || (on && nowPlayingOwner() == shown)) return PlaylistKind::Main;
    return marked;
}

// Whether a panel's kind has to be resolved again after a change to what the Browser holds (S50): the Browser's panels
// alone, and only when it came to hold a radio, or holds none any more.
constexpr bool browserKindTurns(PlaylistKind shown, bool radio) {
    return (shown == PlaylistKind::Search && radio) || (shown == PlaylistKind::Radio && !radio);
}

// Where a panel's style pin comes from: none (display_style), the layout's jl_style, or the kind's key.
enum class StylePinFrom { None, Layout, Kind };

constexpr const char *stylePinFromName(StylePinFrom from) {
    switch (from) {
        case StylePinFrom::Layout: return "layout";
        case StylePinFrom::Kind: return "kind";
        case StylePinFrom::None: break;
    }
    return "none";
}

// What a panel resolved for the playlist on screen: its kind, and the style its settings take over display_style.
struct KindPin {
    PlaylistKind kind = PlaylistKind::Main;
    std::optional<DisplayStyle> style;  // none: display_style
    StylePinFrom from = StylePinFrom::None;

    bool operator==(const KindPin &) const = default;
};

// A.3's order: the layout's jl_style; else the kind's style, unless the kind is Main or its key says "Same as Playlists";
// else none. readKindStyle(kind) gives the kind key's accepted value (acceptedKindStyle) and is called only for Linked,
// Search or Radio with no jl_style, so a Main playlist reads no kind key.
template <class ReadKindStyle>
KindPin resolveKindPin(std::optional<DisplayStyle> layout, PlaylistKind kind, ReadKindStyle &&readKindStyle) {
    KindPin pin;
    pin.kind = kind;
    if (layout) {
        pin.style = layout;
        pin.from = StylePinFrom::Layout;
        return pin;
    }
    if (kind == PlaylistKind::Main) return pin;
    pin.style = kindStylePin(readKindStyle(kind));
    if (pin.style) pin.from = StylePinFrom::Kind;
    return pin;
}

// The welcome sheet's rule (A.5, I2): a panel whose style isn't Main's, by jl_style or by a kind style other than "Same
// as Playlists", isn't previewed, and an open that switches a panel to such a playlist ends its session.
constexpr bool pinnedAwayFromMain(const KindPin &pin) {
    return pin.style.has_value();
}

// The welcome sheet's Begin rule, widened (A.5): a panel is left alone, as a jl_style one always was (W8), when its
// layout fixes its style or its pin takes it off Main's. The controller's -welcomePreviewPanel sets
// WelcomePreviewPanel.layoutStyle (Core/WelcomeSheetPolicy.h) from this.
constexpr bool welcomeLeavesPanel(bool layoutStyle, const KindPin &pin) {
    return layoutStyle || pinnedAwayFromMain(pin);
}

// A welcome session under way on a panel whose pin was just resolved again (I2): it ends, with no step, when the pin
// takes the panel off Main's style. An open's switch to such a playlist (the adopt, A.4 case b), and a change of the
// playlist's own kind while it is on screen (case a: Browsing turned on with the Browser shown, a mark, a kind style
// chosen): the sheet's look is Main's and doesn't belong over a kind's style.
constexpr bool welcomeLookEnds(const KindPin &pin, bool welcomePreviewing) {
    return welcomePreviewing && pinnedAwayFromMain(pin);
}

// --- Editing (A2b, A.5): the Display Style menu, Preferences' three pop-ups, the search strip's icons ---

// A kind's name in the menu's first line and as Preferences' heading: "Linked playlists", "Search view", "Radios"; none for
// Main.
constexpr const char *kindTitle(PlaylistKind kind) {
    switch (kind) {
        case PlaylistKind::Linked: return "Linked playlists";
        case PlaylistKind::Search: return "Search view";
        case PlaylistKind::Radio: return "Radios";
        case PlaylistKind::Main: break;
    }
    return nullptr;
}

// The menu item and the pop-ups' first item that make a kind follow display_style (answer 4).
inline constexpr const char *kSameAsPlaylistsTitle = "Same as Playlists";

// The key a kind's style is stored in: none for Main, whose style is display_style.
constexpr std::optional<DisplayStyleKey> kindStyleKey(PlaylistKind kind) {
    switch (kind) {
        case PlaylistKind::Linked: return DisplayStyleKey::LinkedDisplayStyle;
        case PlaylistKind::Search: return DisplayStyleKey::SearchDisplayStyle;
        case PlaylistKind::Radio: return DisplayStyleKey::RadioDisplayStyle;
        case PlaylistKind::Main: break;
    }
    return std::nullopt;
}

// Whose style the panel's Display Style menu sets (A.5): the kind's own on a linked, search view or radio panel, unless the
// layout fixes the style (jl_style keeps today's menu). The menu's disabled first line names it, and it offers "Same as
// Playlists" above the sections. Main: display_style, as before.
constexpr bool menuSetsKindStyle(const KindPin &pin) {
    return pin.kind != PlaylistKind::Main && pin.from != StylePinFrom::Layout;
}

// The menu's check mark on "Same as Playlists": a kind panel whose kind key is -1, so its pin pins nothing.
constexpr bool menuFollowsPlaylists(const KindPin &pin) {
    return menuSetsKindStyle(pin) && pin.from == StylePinFrom::None;
}

// What a menu choice stores from a panel (A.5), choice an index in kDisplayStyleChoices or kStyleChoiceSameAsPlaylists:
// - with jl_style, DisplayStyleOptions.h's rule: that style's option alone, another style's nothing;
// - on a linked, search view or radio panel, the style to that kind's key and the option to its global key, as before, so the
//   other kinds and Main keep their styles and every panel shows the option; "Same as Playlists" -1 to the kind's key
//   alone;
// - on Main, both of choiceKeyWrites, as before.
// "Same as Playlists" stores nothing on Main or with jl_style, whose menus don't offer it; nor does an index past it.
inline std::vector<DisplayStyleKeyWrite> panelChoiceKeyWrites(long choice, std::optional<DisplayStyle> layoutStyle,
                                                              PlaylistKind kind) {
    const std::optional<DisplayStyleKey> kindKey = layoutStyle ? std::nullopt : kindStyleKey(kind);
    if (choice == kStyleChoiceSameAsPlaylists) {
        if (!kindKey) return {};
        return {{*kindKey, kKindStyleSameAsPlaylists}};
    }
    if (choice < 0 || choice >= (long)kDisplayStyleChoiceCount) return {};
    std::vector<DisplayStyleKeyWrite> writes = panelChoiceKeyWrites(kDisplayStyleChoices[choice], layoutStyle);
    if (kindKey && !writes.empty() && writes.front().key == DisplayStyleKey::DisplayStyle) writes.front().key = *kindKey;
    return writes;
}

// Preferences' three pop-ups (A.5, S50): "Same as Playlists", then the Style pop-up's three styles with its titles. Item i
// stores i - 1: -1, 0, 1, 2.
inline constexpr std::size_t kKindPopupItemCount = 1 + kDisplayStylePrefsStyleCount;

// An item's title; null outside the items.
constexpr const char *kindPopupItemTitle(long item) {
    if (item == 0) return kSameAsPlaylistsTitle;
    if (item < 0 || item >= (long)kKindPopupItemCount) return nullptr;
    return displayStyleSectionTitle(kDisplayStylePrefsStyles[item - 1]);
}

// The item a kind key's accepted value (acceptedKindStyle) selects: -1 for a value no item has, which acceptedKindStyle
// never gives.
constexpr long kindPopupItemOf(int64_t accepted) {
    if (accepted == kKindStyleSameAsPlaylists) return 0;
    for (std::size_t item = 0; item < kDisplayStylePrefsStyleCount; item++) {
        if (accepted == kDisplayStylePrefsStyles[item]) return (long)item + 1;
    }
    return -1;
}

// The value an item stores; none outside the items.
constexpr std::optional<int64_t> kindPopupItemValue(long item) {
    if (item == 0) return kKindStyleSameAsPlaylists;
    if (item < 0 || item >= (long)kKindPopupItemCount) return std::nullopt;
    return (int64_t)kDisplayStylePrefsStyles[item - 1];
}

// What choosing an item stores: one write to the kind's key. None for Main or outside the items.
constexpr std::optional<DisplayStyleKeyWrite> kindPopupKeyWrite(PlaylistKind kind, long item) {
    const std::optional<DisplayStyleKey> key = kindStyleKey(kind);
    const std::optional<int64_t> value = kindPopupItemValue(item);
    if (!key || !value) return std::nullopt;
    return DisplayStyleKeyWrite{*key, (long)*value};
}

// The style a kind's accepted value shows: its own, or Main's for "Same as Playlists".
constexpr long kindShownStyle(int64_t accepted, long mainStyle) {
    return accepted == kKindStyleSameAsPlaylists ? mainStyle : (long)accepted;
}

// The styles panels can show (M1), for the option pop-ups' enabled state: Main's, the linked playlists', the search
// view's and the radios', each kind at "Same as Playlists" as Main's. The values are acceptedKindStyle's.
constexpr StylesInUse kindStylesInUse(long mainStyle, int64_t linkedAccepted, int64_t searchAccepted, int64_t radioAccepted) {
    StylesInUse styles = StylesInUse::only(mainStyle);
    styles.add(kindShownStyle(linkedAccepted, mainStyle));
    styles.add(kindShownStyle(searchAccepted, mainStyle));
    styles.add(kindShownStyle(radioAccepted, mainStyle));
    return styles;
}

// The search strip's icons (H6, A.5): List, Rows, Grid, the one lit being the style of what the Browser
// shows (kindShownStyle(accepted, mainStyle)): kind is Search, or Radio while it holds one (S50), accepted that kind's. A
// click on another stores that style in the kind's key; a click on the lit one stores nothing, as it would change nothing
// on screen, and so leaves "Same as Playlists" as it is.
constexpr std::optional<DisplayStyleKeyWrite> searchStripKeyWrite(PlaylistKind kind, long clicked, int64_t accepted,
                                                                  long mainStyle) {
    if (clicked < kDisplayStyleList || clicked > kDisplayStyleGrid) return std::nullopt;
    const std::optional<DisplayStyleKey> key = kindStyleKey(kind);
    if (!key || clicked == kindShownStyle(accepted, mainStyle)) return std::nullopt;
    return DisplayStyleKeyWrite{*key, clicked};
}

// The playlists the kinds key marks, by family (A.6's reader rules): linked:* and radio:* (S50), whatever the detail;
// other families ignored. jl_kinds::parse has dropped malformed lines, comments and duplicates already.
struct MarkedPlaylists {
    std::unordered_set<PlaylistRef, PlaylistRefHash> linked;
    std::unordered_set<PlaylistRef, PlaylistRefHash> radio;

    bool operator==(const MarkedPlaylists &) const = default;
};
inline MarkedPlaylists markedPlaylists(std::string_view text) {
    MarkedPlaylists marked;
    for (const jl_kinds::Mark &mark : jl_kinds::parse(text)) {
        const std::string family = jl_kinds::family(mark.kind);
        if (family != jl_kinds::kLinkedFamily && family != jl_kinds::kRadioFamily) continue;
        const std::optional<PlaylistRef> ref = PlaylistRef::parse(mark.guid);
        if (ref) (family == jl_kinds::kLinkedFamily ? marked.linked : marked.radio).insert(*ref);
    }
    return marked;
}

// The key's text once saved is marked kind, of the radio family (S50): SimPlaylist is that family's one writer. Its other
// radios keep their marks, a playlist's that is gone too, as the host may bring it back (R12); the
// other families' are kept by replaceFamily.
inline std::string withRadioMark(std::string_view text, const PlaylistRef &saved, std::string_view kind) {
    std::vector<jl_kinds::Mark> radios;
    for (jl_kinds::Mark &mark : jl_kinds::parse(text)) {
        if (jl_kinds::family(mark.kind) == jl_kinds::kRadioFamily) radios.push_back(std::move(mark));
    }
    radios.push_back({saved.toString(), std::string(kind)});
    return jl_kinds::replaceFamily(text, jl_kinds::kRadioFamily, radios);
}

// The reader's map (A.6): the key's text as last read and the marked playlists it gives. A text equal to the last is not
// parsed again; another text is, and says whether a set changed, which is when panels have to re-resolve.
class KindsMap {
public:
    enum class Take {
        First,      // the first read: nothing resolved before it, so nothing to tell
        Same,       // the text as last read, not parsed
        Unchanged,  // another text, the same marked playlists
        Changed,    // the marked playlists changed
    };

    Take take(std::string_view text) {
        if (m_read && text == m_text) return Take::Same;
        MarkedPlaylists marked = markedPlaylists(text);
        const bool first = !m_read;
        const bool changed = !(marked == m_marked);
        m_read = true;
        m_text.assign(text);
        m_marked = std::move(marked);
        if (first) return Take::First;
        return changed ? Take::Changed : Take::Unchanged;
    }

    bool read() const { return m_read; }
    // Linked, Radio, or Main for neither; Linked for both.
    PlaylistKind kindOf(const PlaylistRef &ref) const {
        if (m_marked.linked.count(ref) != 0) return PlaylistKind::Linked;
        return m_marked.radio.count(ref) != 0 ? PlaylistKind::Radio : PlaylistKind::Main;
    }
    size_t linkedCount() const { return m_marked.linked.size(); }

private:
    bool m_read = false;
    std::string m_text;
    MarkedPlaylists m_marked;
};

// An open's adopt (A.4 case b): the settings the panel shows now, current, with the incoming playlist's display style
// from folded (-handleSettingsChanged:'s fold for it). Only the style: any other stored change reaches the panel through
// its own SettingsChanged, which then still finds it different. endedLook: the adopt ended a welcome session, which Skip
// then finds no more, so the look's other keys (row size and its heights, tile size) go back to folded's too, as the
// revert would have put them. None when nothing differs.
inline std::optional<SimPlaylistSettings> adoptedSettings(const SimPlaylistSettings &current, const SimPlaylistSettings &folded,
                                                          bool endedLook) {
    SimPlaylistSettings next = current;
    next.displayStyle = folded.displayStyle;
    if (endedLook) {
        next.displaySize = folded.displaySize;
        next.rowHeight = folded.rowHeight;
        next.headerHeight = folded.headerHeight;
        next.gridTileSize = folded.gridTileSize;
    }
    const bool same = next.displayStyle == current.displayStyle && next.displaySize == current.displaySize &&
                      next.rowHeight == current.rowHeight && next.headerHeight == current.headerHeight &&
                      next.gridTileSize == current.gridTileSize;
    if (same) return std::nullopt;
    return next;
}

}  // namespace simplaylist
