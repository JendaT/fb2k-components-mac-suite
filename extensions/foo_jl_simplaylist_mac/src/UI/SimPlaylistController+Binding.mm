//
//  SimPlaylistController+Binding.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+Binding.h.
//

#import "SimPlaylistController+Binding.h"
#import "SimPlaylistController+Private.h"
#import "SimPlaylistRoleBand.h"
#include "../fb2k_sdk.h"
#include "../Core/PlaylistViewportSession.h"
#include "../Core/RoleBandText.h"
#include "../Integration/SdkPlaylistHost.h"

#include <optional>
#include <string>

@implementation SimPlaylistController (Binding)

- (void)refreshBand {
    if (!_band) return;
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    std::optional<std::string> name;
    if (current) {
        const t_size index = _host->indexOf(*current);
        pfc::string8 read;
        if (index != SIZE_MAX && playlist_manager::get()->playlist_get_name(index, read)) name = std::string(read.c_str());
    }
    _bandState = name ? simplaylist::RoleBandState::Name : simplaylist::RoleBandState::NotFound;
    const simplaylist::RoleBandText said = simplaylist::roleBandText(_bandState, name ? *name : std::string());
    // A name that isn't UTF-8 would give nil: the band then reads empty rather than keep another playlist's name.
    _band.text = [NSString stringWithUTF8String:said.text.c_str()] ?: @"";
}

- (void)handlePlaylistRenamed:(const simplaylist::PlaylistRef &)ref {
    if (!_band || _session->current() != ref) return;
    [self refreshBand];
}

@end
