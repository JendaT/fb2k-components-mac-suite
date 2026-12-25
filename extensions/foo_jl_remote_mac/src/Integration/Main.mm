//
//  Main.mm
//  foo_jl_remote_mac
//
//  Component registration, and what the server needs of the Mac.
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "../../../../shared/version.h"

#import "../UI/RemotePreferences.h"
#include "MacNetwork.h"
#include "Services.h"
#include "remote/fb2k/RemoteService.h"

JL_COMPONENT_ABOUT_BY(
    "LAN Remote",
    REMOTE_VERSION,
    "Scannou",
    "Control foobar2000 from a phone on your local network\n\n"
    "Preferences: Tools > LAN Remote\n\n"
    "Features:\n"
    "- Off until enabled; phones pair by scanning the QR code\n"
    "- Web remote: open the address from Preferences > Tools > LAN Remote\n"
    "  in the phone's browser, or scan the QR code\n"
    "- Play, pause, stop, previous, next and seek\n"
    "- Fine volume control in dB with a configurable low-volume range\n"
    "- Playlist browser and the playing playlist: tap a track to play it\n"
    "- Local network only: outside addresses are refused"
);

VALIDATE_COMPONENT_FILENAME("foo_jl_remote.component");

JL_COMPONENT_BEGIN(remote)

RemotePlatform makeRemotePlatform() {
    return {makeExecutor(), makeMacNetwork(), []() -> std::optional<std::string> {
        NSBundle* bundle = [NSBundle bundleForClass:[RemotePreferences class]];
        NSString* path = [bundle pathForResource:@"index" ofType:@"html" inDirectory:@"web"];
        NSData* data = path ? [NSData dataWithContentsOfFile:path] : nil;
        if (!data) return std::nullopt;
        return std::string((const char*)data.bytes, data.length);
    }};
}

JL_COMPONENT_END
