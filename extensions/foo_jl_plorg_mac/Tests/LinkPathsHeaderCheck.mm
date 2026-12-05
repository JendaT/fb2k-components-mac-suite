//
//  LinkPathsHeaderCheck.mm
//  foo_plorg_mac
//
//  Compile check for shared/jl_link_paths.h, which needs the foobar2000 SDK. Scripts/run_tests.sh compiles this file
//  against the SDK headers into an object that is never linked or run, so the header is checked although plorg doesn't
//  call it yet, and adds nothing to the component. checkLinkPathsHeader uses every function and type of the header, so
//  all of it is compiled; run_tests.sh then checks that every jl_link_paths symbol in the object is hidden (D218).
//  Tests/LinkPathsCoreTests.mm runs the core header's functions.
//

#import <Cocoa/Cocoa.h>
#include "../src/fb2k_sdk.h"  // as plorg's prefix header includes the SDK
#include "../../../shared/jl_link_paths.h"

#include <string>

void checkLinkPathsHeader(void);

void checkLinkPathsHeader(void) {
    using namespace jl_link_paths;
    const char *prefix = "foo_plorg.";
    const bool states[] = {sharedEnabled(), ownEnabled(prefix), ownSync(prefix), isEnabled(prefix), ownSync(nullptr)};
    const std::string folder = sharedFolder();
    setEnabled(prefix, !states[3]);
    setSync(prefix, false);
    setSync(prefix, true);
    const std::string stored = setFolder("~/Music/NAS/music");

    Resolver resolver;
    const Link link = activeLink(prefix);
    const std::string translated = resolver.translate("mac-volume://0000/a.flac", link);
    resolver.request("0000");
    resolver.reset();

    NSString *status = statusText(linkTarget(folder));
    NSLog(@"%d %s %s %s %@ %@ %@ %@ %@ %@ %@ %@ %@ %@ %@", states[0], folder.c_str(), stored.c_str(), translated.c_str(),
          status, kChangedNotification, kCardTitle, kOptionTitle, kOptionHint, kFolderHeading, kFolderPlaceholder,
          kStatusNotSet, kStatusNotALink, kStatusNotOnThisMac, kSyncTitle);
    NSLog(@"%@", kSyncHint);
}
