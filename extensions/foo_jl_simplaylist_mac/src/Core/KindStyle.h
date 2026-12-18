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
//  The router's role wins over a linked mark: the Browser is Search, Now Playing is Main.
//
//  The two kind keys hold -1 ("Same as Playlists": display_style), or 0, 1, 2 (List, Rows, Grid). A missing key, or any
//  other value, reads as the kind's default. Nothing here reads or writes the store: the caller hands in what it read,
//  through callables called only when the answer needs them, so a Main playlist with Browsing off reads no owner key and
//  no kind key (A.8).
//
//  The kind's style is a second pin of jl_style's shape (DisplayStyle.h's withLayoutStyle): the controller's
//  -panelStoredSettings folds it into every load, so a preview or a revert steps to the kind's style, not Main's (C1).
//
//  Header-only, no SDK and no Foundation. Tested by Tests/KindStyleTests.cpp.
//

#pragma once

#include "DisplayStyle.h"
#include "PlaylistRef.h"
#include "SimPlaylistSettings.h"
#include "../../../../shared/jl_playlist_kinds.h"

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_set>

namespace simplaylist {

enum class PlaylistKind { Main, Linked, Search };

// For the probe's lines: main, linked, search.
constexpr const char *kindName(PlaylistKind kind) {
    switch (kind) {
        case PlaylistKind::Linked: return "linked";
        case PlaylistKind::Search: return "search";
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
//   isLinked(ref)      bool: the marks name ref linked:*
//   nowPlayingOwner()  std::optional<PlaylistRef>: jl.browsing.owner.nowplaying; only for a linked playlist, Browsing on
// A role:browser panel is Search whatever it shows, and a role:nowplaying panel Main, with no read. With no playlist, Main.
template <class BrowsingOn, class BrowserOwner, class IsLinked, class NowPlayingOwner>
PlaylistKind panelKind(KindRoleBind role, const std::optional<PlaylistRef> &shown, BrowsingOn &&browsingOn,
                       BrowserOwner &&browserOwner, IsLinked &&isLinked, NowPlayingOwner &&nowPlayingOwner) {
    if (role == KindRoleBind::Browser) return PlaylistKind::Search;
    if (role == KindRoleBind::NowPlaying || !shown) return PlaylistKind::Main;
    const bool on = browsingOn();
    if (on && browserOwner() == shown) return PlaylistKind::Search;
    if (!isLinked(*shown)) return PlaylistKind::Main;
    if (on && nowPlayingOwner() == shown) return PlaylistKind::Main;
    return PlaylistKind::Linked;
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
// else none. readKindStyle(kind) gives the kind key's accepted value (acceptedKindStyle) and is called only for Linked or
// Search with no jl_style, so a Main playlist reads no kind key.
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

// The playlists the kinds key marks linked:* (A.6's reader rules): every mark whose family is "linked", whatever its
// detail; other families ignored. jl_kinds::parse has dropped malformed lines, comments and duplicates already.
inline std::unordered_set<PlaylistRef, PlaylistRefHash> linkedPlaylists(std::string_view text) {
    std::unordered_set<PlaylistRef, PlaylistRefHash> linked;
    for (const jl_kinds::Mark &mark : jl_kinds::parse(text)) {
        if (jl_kinds::family(mark.kind) != jl_kinds::kLinkedFamily) continue;
        if (const std::optional<PlaylistRef> ref = PlaylistRef::parse(mark.guid)) linked.insert(*ref);
    }
    return linked;
}

// The reader's map (A.6): the key's text as last read and the linked playlists it gives. A text equal to the last is not
// parsed again; another text is, and says whether the linked set changed, which is when panels have to re-resolve.
class KindsMap {
public:
    enum class Take {
        First,      // the first read: nothing resolved before it, so nothing to tell
        Same,       // the text as last read, not parsed
        Unchanged,  // another text, the same linked playlists
        Changed,    // the linked playlists changed
    };

    Take take(std::string_view text) {
        if (m_read && text == m_text) return Take::Same;
        std::unordered_set<PlaylistRef, PlaylistRefHash> linked = linkedPlaylists(text);
        const bool first = !m_read;
        const bool changed = linked != m_linked;
        m_read = true;
        m_text.assign(text);
        m_linked = std::move(linked);
        if (first) return Take::First;
        return changed ? Take::Changed : Take::Unchanged;
    }

    bool read() const { return m_read; }
    bool isLinked(const PlaylistRef &ref) const { return m_linked.count(ref) != 0; }
    size_t linkedCount() const { return m_linked.size(); }

private:
    bool m_read = false;
    std::string m_text;
    std::unordered_set<PlaylistRef, PlaylistRefHash> m_linked;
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
