//
//  LayoutCache.mm
//  foo_simplaylist_mac
//
//  See LayoutCache.h.
//

#include "LayoutCache.h"

#include "../fb2k_sdk.h"
#include "fb2k/SdkServices.h"
#include "BackgroundLayoutBuilder.h"
#include "Services.h"
#import "../Core/AlbumArtCache.h"
#import "../Core/ArtStorePlatform.h"
#include "../Core/ShutdownGate.h"

namespace simplaylist {

ProfileLayouts &profileLayouts() {
    static auto *layouts = new ProfileLayouts({hostQuitGate(), jl::makeFiles(), jl::makeExecutor(), jl::makeClock(),
                                               backgroundBuilderNoteEdited, [] { [AlbumArtCache sweepArtStore]; }});
    return *layouts;
}

art::ArtStore &artStore() {
    static auto *store = new art::ArtStore(ProfileLayouts::artDirectory(), art::ArtStore::Limits{}, hostQuitGate(),
                                           art::artStorePlatform(jl::fb2kx::makeConsoleLog("[SimPlaylist]")));
    return *store;
}

}  // namespace simplaylist
