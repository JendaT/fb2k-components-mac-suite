//
//  JLShellHost.mm
//  foo_jl_shell
//

#import "JLShellHost.h"

#include "../Integration/ComponentInfo.h"
#include "../Integration/ShellGuids.h"

#include <exception>

NSViewController* JLShellInstantiateElement(NSString* name,
                                            NSDictionary<NSString*, NSString*>* params,
                                            NSString** error) {
    NSString* failure = nil;
    NSViewController* result = nil;

    if (name.length == 0) {
        failure = @"no element name";
    } else {
        const char* cname = name.UTF8String;
        @try {
            try {
                bool matched = false;
                for (auto element : ui_element_mac::enumerate()) {
                    if (!element->match_name(cname)) continue;
                    matched = true;
                    if (element->get_guid() == g_guid_jl_shell_element) {
                        failure = @"the shell cannot host itself";
                        break;
                    }
                    service_ptr arg = fb2k::wrapNSObject(params);
                    service_ptr instance = element->instantiate(arg);
                    id object = instance.is_valid() ? fb2k::unwrapNSObject(instance) : nil;
                    if ([object isKindOfClass:[NSViewController class]]) {
                        NSViewController* controller = (NSViewController*)object;
                        // Load the view inside the guards: most components do
                        // their real work in loadView/viewDidLoad, and a throw
                        // there must end as a placeholder, not a crash.
                        (void)controller.view;
                        result = controller;
                    } else {
                        failure = @"the element returned no view controller";
                    }
                    break;
                }
                if (!matched) failure = @"not installed";
            } catch (const std::exception& e) {
                failure = [NSString stringWithFormat:@"the element threw: %s", e.what()];
            }
        } @catch (NSException* exception) {
            failure = [NSString stringWithFormat:@"the element raised %@: %@",
                       exception.name, exception.reason];
        }
    }

    if (!result && error) *error = failure;
    return result;
}

// Spike instrument: the log file, opened once per foobar2000 session.
static NSFileHandle* JLShellLogFile(void) {
    static NSFileHandle* handle = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSFileManager* fm = NSFileManager.defaultManager;
        NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/foobar2000"];
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString* path = [dir stringByAppendingPathComponent:@"jl_shell.log"];
        NSDictionary* attributes = [fm attributesOfItemAtPath:path error:nil];
        if (!attributes || attributes.fileSize > 1024 * 1024) {
            [fm createFileAtPath:path contents:nil attributes:nil];  // new or truncated
        }
        handle = [NSFileHandle fileHandleForWritingAtPath:path];
        [handle seekToEndReturningOffset:nil error:nil];
        NSString* header = [NSString stringWithFormat:@"\n==== foobar2000 session, pid %d, JL Shell %s ====\n",
                            NSProcessInfo.processInfo.processIdentifier, SHELL_VERSION];
        [handle writeData:[header dataUsingEncoding:NSUTF8StringEncoding] error:nil];
    });
    return handle;
}

void JLShellLog(NSString* message) {
    FB2K_console_formatter() << "[JL Shell] " << (message.UTF8String ?: "");

    NSFileHandle* file = JLShellLogFile();
    if (!file) return;
    static NSDateFormatter* formatter = [] {
        NSDateFormatter* f = [[NSDateFormatter alloc] init];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        f.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
        return f;
    }();
    NSString* line = [NSString stringWithFormat:@"%@ %@\n", [formatter stringFromDate:[NSDate date]], message];
    [file writeData:[line dataUsingEncoding:NSUTF8StringEncoding] error:nil];
}

// The element's user-readable name. The SDK marks get_name() "reserved for
// future use", so tolerate implementations that return nothing.
template <typename Element>
static NSString* JLShellElementName(const Element& element) {
    try {
        fb2k::stringRef name = element->get_name();
        if (name.is_valid() && name->c_str()) {
            NSString* text = [NSString stringWithUTF8String:name->c_str()];
            if (text.length) return text;
        }
    } catch (...) {
    }
    return nil;
}

NSString* JLShellElementDisplayName(NSString* name) {
    if (name.length == 0) return nil;
    const char* cname = name.UTF8String;
    try {
        for (auto element : ui_element_mac::enumerate()) {
            if (element->match_name(cname)) return JLShellElementName(element);
        }
    } catch (...) {
    }
    return nil;
}

void JLShellLogElementCensus(void) {
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    try {
        for (auto element : ui_element_mac::enumerate()) [names addObject:JLShellElementName(element) ?: @"(unnamed)"];
    } catch (...) {
    }
    [names sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    JLShellLog([NSString stringWithFormat:@"census: %lu ui_element_mac services: %@",
                (unsigned long)names.count, [names componentsJoinedByString:@", "]]);

    // Names from a real UI-Layout.txt and from the core binary, then guesses
    // at the core visualisers' layout names (their display names are known:
    // Oscilloscope, Peak Meter, VU Meter, Spectrum Analyzer).
    static const char* const probes[] = {
        "splitter", "h-splitter", "tabs", "playlist", "playlist-picker", "playlist-manager",
        "albumlist", "album-list", "library", "albumart", "album-art", "selection-properties",
        "playback-controls", "seekbar", "console", "audiounit", "refacets",
        "oscilloscope", "Oscilloscope", "scope",
        "peakmeter", "peak-meter", "peak_meter", "Peak Meter",
        "vumeter", "vu-meter", "vu_meter", "VU Meter",
        "spectrum-analyzer", "spectrum-analyser", "spectrumanalyzer", "spectrum_analyzer", "Spectrum Analyzer",
        "visualisation", "visualization", "projectM",
    };
    NSMutableArray<NSString*>* hostable = [NSMutableArray array];
    NSMutableArray<NSString*>* internal = [NSMutableArray array];
    for (const char* probe : probes) {
        NSString* owner = nil;
        try {
            for (auto element : ui_element_mac::enumerate()) {
                if (element->match_name(probe)) {
                    owner = JLShellElementName(element) ?: @"(unnamed)";
                    break;
                }
            }
        } catch (...) {
        }
        if (owner) {
            [hostable addObject:[NSString stringWithFormat:@"%s -> %@", probe, owner]];
        } else {
            [internal addObject:@(probe)];
        }
    }
    JLShellLog([NSString stringWithFormat:@"census: hostable by the shell: %@",
                hostable.count ? [hostable componentsJoinedByString:@", "] : @"none"]);
    JLShellLog([NSString stringWithFormat:@"census: no ui_element_mac (core-internal or not installed): %@",
                internal.count ? [internal componentsJoinedByString:@", "] : @"none"]);

    // Playlist identity probe (SimPlaylist v2: PlaylistRef needs GUIDs that
    // survive restarts). The core names its playlist files by GUID and lists
    // them in playlists-v2.0/index.txt, which persists across sessions: if the
    // API's GUIDs match that file, they are the persistent identity.
    try {
        playlist_manager_v5::ptr pm5;
        if (!playlist_manager_v5::tryGet(pm5)) {
            JLShellLog(@"census: playlist_manager_v5 NOT available");
        } else {
            NSString* indexPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/foobar2000-v2/playlists-v2.0/index.txt"];
            NSString* index = [NSString stringWithContentsOfFile:indexPath encoding:NSUTF8StringEncoding error:nil] ?: @"";
            NSCharacterSet* junk = [NSCharacterSet characterSetWithCharactersInString:@"﻿ \t\r"];
            NSMutableSet<NSString*>* onDisk = [NSMutableSet set];
            for (NSString* line in [index componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
                NSString* trimmed = [line stringByTrimmingCharactersInSet:junk];
                if ([trimmed rangeOfString:@":"].location == 36) {
                    [onDisk addObject:[[trimmed substringToIndex:36] uppercaseString]];
                }
            }
            auto pm = playlist_manager::get();
            const t_size count = pm->get_playlist_count();
            size_t matches = 0, roundTrips = 0;
            for (t_size i = 0; i < count; ++i) {
                const GUID g = pm5->playlist_get_guid(i);
                NSString* text = [NSString stringWithFormat:@"%08X-%04X-%04X-%02X%02X-%02X%02X%02X%02X%02X%02X",
                                  (unsigned)g.Data1, g.Data2, g.Data3, g.Data4[0], g.Data4[1],
                                  g.Data4[2], g.Data4[3], g.Data4[4], g.Data4[5], g.Data4[6], g.Data4[7]];
                if ([onDisk containsObject:text]) ++matches;
                if (pm5->find_playlist_by_guid(g) == i) ++roundTrips;
            }
            JLShellLog([NSString stringWithFormat:@"census: playlist_manager_v5 available; %zu playlists, %zu GUIDs match playlists-v2.0/index.txt (%lu entries), %zu find_playlist_by_guid round-trips",
                        (size_t)count, matches, (unsigned long)onDisk.count, roundTrips]);
        }
    } catch (...) {
        JLShellLog(@"census: playlist GUID probe threw");
    }
}

void JLShellMakeFlexible(NSView* view) {
    [view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [view setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
}

void JLShellPinEdges(NSView* view, NSView* target) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    NSArray<NSLayoutConstraint*>* edges = @[
        [view.leadingAnchor constraintEqualToAnchor:target.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:target.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:target.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:target.bottomAnchor],
    ];
    for (NSLayoutConstraint* constraint in edges) constraint.priority = 999;
    [NSLayoutConstraint activateConstraints:edges];
}

void JLShellPinView(NSView* view, NSView* container) {
    if (view.superview != container) [container addSubview:view];
    JLShellPinEdges(view, container);
}
