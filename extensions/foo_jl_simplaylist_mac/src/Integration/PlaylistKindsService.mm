//
//  PlaylistKindsService.mm
//  foo_simplaylist_mac
//
//  The jl.playlist.kinds reader and a panel's kind reads (display-profiles design A.2, A.6). See PlaylistKindsService.h.
//

#include "PlaylistKindsService.h"

#include "../../../../shared/jl_playlist_kinds.h"
#include "simplaylist/fb2k/SdkKindsHost.h"
#import "../Core/SimPlaylistNotifications.h"
#include "HostServices.h"
#include "PlayRouterService.h"

#import <Foundation/Foundation.h>

namespace {

#if SIMPLAYLIST_PROBE
simplaylist::PlaylistKindsCounts g_counts;
#endif

class KindsHost final : public SdkKindsHost {
public:
    KindsHost() : SdkKindsHost(simplaylist::browsingVerbs(), simplaylist::hostSettings(), jl_kinds::versionName()) {}

    void marksChanged() override {
#if SIMPLAYLIST_PROBE
        g_counts.posts++;
#endif
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    }
    void browserKindChanged() override {
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistBrowserKindChangedNotification object:nil];
    }

#if SIMPLAYLIST_PROBE
    void noteRead(size_t linked) override {
        g_counts.keyReads++;
        g_counts.linked = linked;
        if (linked > g_counts.linkedMost) g_counts.linkedMost = linked;
    }
    bool browsingOnNow() override {
        const bool on = SdkKindsHost::browsingOnNow();
        if (on) g_counts.browsingSeen = true;
        return on;
    }
    int64_t kindStyle(PlaylistKind kind) override {
        g_counts.styleReads++;
        return SdkKindsHost::kindStyle(kind);
    }
#endif
};

// Never destroyed: a hop can still ask after on_quit.
PlaylistKindsReader &reader() {
    static PlaylistKindsReader *held = new PlaylistKindsReader(simplaylist::hostExecutor(), *new KindsHost());
    return *held;
}

}  // namespace

namespace simplaylist {

PlaylistKindsReader &playlistKindsReader() { return reader(); }

void startPlaylistKinds() { reader().start(); }
void stopPlaylistKinds() { reader().stop(); }
void playlistKindsChanged() { reader().changed(); }
void refreshPlaylistKinds() { reader().refresh(); }

KindPin resolvePanelKindPin(KindRoleBind role, const std::optional<PlaylistRef> &shown, std::optional<DisplayStyle> layout) {
    const KindPin pin = reader().resolve(role, shown, layout);
#if SIMPLAYLIST_PROBE
    if (pin.kind == PlaylistKind::Search) g_counts.searchResolved++;
    if (pin.kind == PlaylistKind::Linked) g_counts.linkedResolved++;
#endif
    return pin;
}

void markSavedRadio(const PlaylistRef &saved, std::string_view kind) { reader().markSavedRadio(saved, kind); }
PlaylistKind browserKind() { return reader().browserKind(); }
void noteBrowserContent() { reader().browserMayHaveChanged(); }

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
