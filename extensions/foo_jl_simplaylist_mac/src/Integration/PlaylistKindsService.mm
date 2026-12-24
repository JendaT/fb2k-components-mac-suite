//
//  PlaylistKindsService.mm
//  foo_simplaylist_mac
//
//  The jl.playlist.kinds reader and a panel's kind reads (display-profiles design A.2, A.6). See PlaylistKindsService.h.
//

#include "PlaylistKindsService.h"

#include "../../../../shared/JLPlayRouterCore.h"
#include "../../../../shared/jl_playlist_kinds.h"
#include "../Core/ConfigHelper.h"
#import "../Core/SimPlaylistNotifications.h"
#include "PlayRouterService.h"
#include "SimPlaylistSettingsLoader.h"

#import <Foundation/Foundation.h>

#include <exception>
#include <optional>
#include <string>

namespace {

simplaylist::KindsMap g_map;
fb2k::objRef g_notify;
bool g_started = false;
bool g_stopped = false;
bool g_readThisTurn = false;  // refreshPlaylistKinds has read in this main-queue turn
bool g_rereadPending = false; // playlistKindsChanged's hop is queued
bool g_postPending = false;   // the SettingsChanged hop is queued
bool g_browserKindPending = false;  // noteBrowserContent's hop is queued
std::optional<simplaylist::PlaylistKind> g_browserKind;  // as that hop last read it; none before, or once Browsing was off

#if SIMPLAYLIST_PROBE
simplaylist::PlaylistKindsCounts g_counts;
#endif

// SettingsChanged one hop later, once however many changes came before it: every panel re-resolves its pin (A.4 case a).
void postSoon() {
    if (g_postPending) return;
    g_postPending = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        g_postPending = false;
        if (g_stopped) return;
#if SIMPLAYLIST_PROBE
        g_counts.posts++;
#endif
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    });
}

void readKey() {
#if SIMPLAYLIST_PROBE
    g_counts.keyReads++;
#endif
    const std::string text = simplaylist_config::getSharedConfigString(jl_kinds::kKindsKey, "");
    const simplaylist::KindsMap::Take take = g_map.take(text);
#if SIMPLAYLIST_PROBE
    g_counts.linked = g_map.linkedCount();
    if (g_counts.linked > g_counts.linkedMost) g_counts.linkedMost = g_counts.linked;
#endif
    if (take == simplaylist::KindsMap::Take::Changed) postSoon();
}

void ensureRead() {
    if (!g_map.read()) readKey();
}

bool browsingOnNow() {
    const bool on = simplaylist::routerApplied() ? simplaylist::browsingOn() : simplaylist::browsingModeRead() == 1;
#if SIMPLAYLIST_PROBE
    if (on) g_counts.browsingSeen = true;
#endif
    return on;
}

std::optional<simplaylist::PlaylistRef> ownerRead(const char *key) {
#if SIMPLAYLIST_PROBE
    g_counts.ownerReads++;
#endif
    const std::optional<GUID> guid = simplaylist_config::getSharedConfigGuid(key);
    if (!guid) return std::nullopt;
    return simplaylist::PlaylistRef::fromGuid(*guid);
}

int64_t kindStyleRead(simplaylist::PlaylistKind kind) {
#if SIMPLAYLIST_PROBE
    g_counts.styleReads++;
#endif
    return simplaylist::loadKindStyle(kind);
}

}  // namespace

namespace simplaylist {

void startPlaylistKinds() {
    if (g_started) return;
    g_started = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_stopped) return;
        FB2K_console_formatter() << "[SimPlaylist] " << jl_kinds::versionName().c_str();
        try {
            auto store = fb2k::configStore::get();
            if (store.is_valid()) g_notify = store->addNotify(jl_kinds::kKindsKey, [] { playlistKindsChanged(); });
        } catch (const std::exception &e) {
            FB2K_console_formatter() << "[SimPlaylist] Playlist kinds: no change notify: " << e.what();
        } catch (...) {
            FB2K_console_formatter() << "[SimPlaylist] Playlist kinds: no change notify";
        }
        readKey();
    });
}

void stopPlaylistKinds() {
    g_stopped = true;
    g_notify.release();
}

void playlistKindsChanged() {
    if (g_stopped || g_rereadPending) return;
    g_rereadPending = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        g_rereadPending = false;
        if (g_stopped) return;
        readKey();
    });
}

void refreshPlaylistKinds() {
    if (g_stopped || g_readThisTurn) return;
    g_readThisTurn = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        g_readThisTurn = false;
    });
    readKey();
}

KindPin resolvePanelKindPin(KindRoleBind role, const std::optional<PlaylistRef> &shown, std::optional<DisplayStyle> layout) {
    if (!g_stopped) ensureRead();
    const PlaylistKind kind = panelKind(
        role, shown, [] { return browsingOnNow(); }, [] { return ownerRead(jl_router::kOwnerBrowserKey); },
        [] { return browserHoldsRadio(); }, [](const PlaylistRef &ref) { return g_map.kindOf(ref); },
        [] { return ownerRead(jl_router::kOwnerNowPlayingKey); });
#if SIMPLAYLIST_PROBE
    if (kind == PlaylistKind::Search) g_counts.searchResolved++;
    if (kind == PlaylistKind::Linked) g_counts.linkedResolved++;
#endif
    return resolveKindPin(layout, kind, [](PlaylistKind of) { return kindStyleRead(of); });
}

void markSavedRadio(const PlaylistRef &saved, std::string_view kind) {
    if (g_stopped) return;
    const std::string text = simplaylist_config::getSharedConfigString(jl_kinds::kKindsKey, "");
    const std::string marked = withRadioMark(text, saved, kind);
    if (marked == text) return;
    simplaylist_config::setSharedConfigString(jl_kinds::kKindsKey, marked.c_str());
    playlistKindsChanged();  // a probe's overlay write sets off no notify
}

PlaylistKind browserKind() {
    return browsingOn() && browserHoldsRadio() ? PlaylistKind::Radio : PlaylistKind::Search;
}

void noteBrowserContent() {
    if (!browsingOn()) {
        g_browserKind.reset();  // the events since aren't followed
        return;
    }
    if (g_stopped || g_browserKindPending) return;
    g_browserKindPending = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        g_browserKindPending = false;
        if (g_stopped || !browsingOn()) return;
        const PlaylistKind kind = browserKind();
        if (g_browserKind == kind) return;
        g_browserKind = kind;
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistBrowserKindChangedNotification object:nil];
    });
}

#if SIMPLAYLIST_PROBE
PlaylistKindsCounts playlistKindsCounts() {
    return g_counts;
}

void notePlaylistKindsAdopt(bool applied) {
    g_counts.adopts++;
    if (applied) g_counts.adoptsApplied++;
}

void notePlaylistKindsOwnerRead() {
    g_counts.ownerReads++;
}
#endif

}  // namespace simplaylist
