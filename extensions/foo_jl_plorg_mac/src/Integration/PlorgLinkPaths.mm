//
//  PlorgLinkPaths.mm
//  foo_plorg_mac
//

#include "../fb2k_sdk.h"
#import <AppKit/AppKit.h>
#include "../../../../shared/jl_link_paths.h"
#import "PlorgLinkPaths.h"

#include <string>

const char *const PlorgLinkPathsPrefix = "foo_plorg.";

namespace {

// plorg's resolver, made on first use and kept for the process (never destroyed, so no exit-time ordering). Every
// mount and unmount, and every change to the link settings, starts it over: a volume id can mean another folder
// after a remount, and a new link folder has other roots.
jl_link_paths::Resolver &resolver() {
    static jl_link_paths::Resolver *instance = nullptr;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = new jl_link_paths::Resolver();
        jl_link_paths::Resolver *r = instance;
        void (^reset)(NSNotification *) = ^(NSNotification *) { r->reset(); };
        NSNotificationCenter *workspace = [NSWorkspace sharedWorkspace].notificationCenter;
        [workspace addObserverForName:NSWorkspaceDidMountNotification object:nil queue:nil usingBlock:reset];
        [workspace addObserverForName:NSWorkspaceDidUnmountNotification object:nil queue:nil usingBlock:reset];
        [[NSNotificationCenter defaultCenter] addObserverForName:jl_link_paths::kChangedNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:reset];
    });
    return *instance;
}

} // namespace

NSArray<NSString *> *PlorgLinkPathsTranslate(NSArray<NSString *> *paths) {
    if (paths.count == 0) return paths;
    const jl_link_paths::Link link = jl_link_paths::activeLink(PlorgLinkPathsPrefix);
    if (!link.usable()) return paths;

    jl_link_paths::Resolver &r = resolver();
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:paths.count];
    NSUInteger changed = 0;
    for (NSString *path in paths) {
        const char *utf8 = path.UTF8String;
        if (!utf8) {
            [out addObject:path];
            continue;
        }
        const std::string location(utf8);
        const std::string translated = r.translate(location, link);
        NSString *result = translated == location ? nil : [NSString stringWithUTF8String:translated.c_str()];
        if (result) changed++;
        [out addObject:result ?: path];
    }
    if (changed > 0) {
        FB2K_console_formatter() << "[Plorg] Stored " << (unsigned)changed << " of " << (unsigned)paths.count
                                 << " added paths through the link " << link.folder.c_str();
    }
    return out;
}
