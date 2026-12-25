//
//  ScrobbleHost.mm
//  foo_jl_scrobble_mac
//
//  Makes the scrobbler with what the Mac has for it
//

#import <AppKit/AppKit.h>

#import "ScrobbleEvents.h"
#import "../Core/SystemCalendar.h"
#import "../LastFm/LastFmCredentials.h"
#import "../Services/ScrobbleQueueFile.h"

#include "Services.h"

using namespace jl::scrobble;

static Scrobbler *makeScrobbler() {
    jl::ServiceOptions options;
    options.logPrefix = "[Scrobble]";
    options.http = jl::HttpClientOptions{.userAgent = {}, .cookies = true, .diskCache = true};
    options.secretService = "com.foobar2000.foo_scrobble_mac";      // the releases' Keychain items
    const std::shared_ptr<jl::Services> services = jl::makeServices(options);
    services->calendar = std::make_shared<ScrobbleSystemCalendar>();

    AuthFlow::Host host;
    host.openUrl = [](const std::string &url) { [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:jl::ns(url)]]; };
    host.isPicture = [](const jl::Bytes &data) {
        return [[NSImage alloc] initWithData:[NSData dataWithBytes:data.data() length:data.size()]] != nil;
    };
    auto *scrobbler = new Scrobbler(*services, std::make_shared<ScrobbleQueueFile>(ScrobbleQueueFile::defaultPath()),
                                    ApiKeys{LastFm::kApiKey, LastFm::kApiSecret}, std::move(host));
    static const std::shared_ptr<void> events = ScrobblePostEvents(*scrobbler);
    return scrobbler;
}

// Never deleted: timers and replies may still come while the process ends
Scrobbler &jl::scrobble::scrobbler() {
    static Scrobbler *const one = makeScrobbler();
    return *one;
}
