//
//  ScrobbleHost.mm
//  foo_jl_scrobble_mac
//
//  Makes the scrobbler with what the Mac has for it
//

#import <AppKit/AppKit.h>

#import "../LastFm/LastFmCredentials.h"
#import "../Services/ScrobbleQueueFile.h"

#include "../../../../shared/version.h"

#include "Bridge.h"
#include "Services.h"
#include "scrobble/Scrobbler.h"

using namespace jl::scrobble;

static Scrobbler *makeScrobbler() {
    jl::ServiceOptions options;
    options.logPrefix = "[Scrobble]";
    options.http = Scrobbler::httpOptions();
    options.secretService = "com.foobar2000.foo_scrobble_mac";      // the releases' Keychain items
    options.prompts.place = jl::PromptOptions::Place::Modal;
    const std::shared_ptr<jl::Services> services = jl::makeServices(options);

    AuthFlow::Host host;
    host.openUrl = [](const std::string &url) { [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:jl::ns(url)]]; };
    host.isPicture = [](const jl::Bytes &data) {
        return [[NSImage alloc] initWithData:[NSData dataWithBytes:data.data() length:data.size()]] != nil;
    };

    Scrobbler::Parts parts;
    parts.serviceHttp = jl::makeHttpClient(ServiceHttp::httpOptions());
    parts.queueFile = [](const std::string &name) { return std::make_shared<ScrobbleQueueFile>(ScrobbleQueueFile::pathOf(jl::ns(name))); };
    parts.keys = {LastFm::kApiKey, LastFm::kApiSecret};
    parts.host = std::move(host);
    parts.client = {SCROBBLE_VERSION, "foobar2000 for Mac", "macOS"};
    return new Scrobbler(*services, parts);
}

// Never deleted: timers and replies may still come while the process ends
Scrobbler &jl::scrobble::scrobbler() {
    static Scrobbler *const one = makeScrobbler();
    return *one;
}
