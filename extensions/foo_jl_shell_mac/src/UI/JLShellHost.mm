//
//  JLShellHost.mm
//  foo_jl_shell
//

#import "JLShellHost.h"
#import "Bridge.h"

#include "../Integration/ComponentInfo.h"
#include "shell/fb2k/ShellContext.h"
#include "shell/fb2k/ShellGuids.h"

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
                    if (element->get_guid() == jl::shell::kShellElementGuid) {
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

namespace {

/// Diagnostics: the log file, opened with its first line. A shell with
/// meter=1 turns it on.
class FileLog final : public jl::Log {
public:
    void line(std::string_view text) override {
        if (!_opened) open();
        if (!_file) return;
        NSString* line = [NSString stringWithFormat:@"%@ %@\n", [_formatter stringFromDate:[NSDate date]], jl::ns(text)];
        [_file writeData:[line dataUsingEncoding:NSUTF8StringEncoding] error:nil];
    }

private:
    void open() {
        _opened = true;
        NSFileManager* fm = NSFileManager.defaultManager;
        NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/foobar2000"];
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString* path = [dir stringByAppendingPathComponent:@"jl_shell.log"];
        NSDictionary* attributes = [fm attributesOfItemAtPath:path error:nil];
        if (!attributes || attributes.fileSize > 1024 * 1024) {
            [fm createFileAtPath:path contents:nil attributes:nil];  // new or truncated
        }
        _file = [NSFileHandle fileHandleForWritingAtPath:path];
        [_file seekToEndReturningOffset:nil error:nil];
        NSString* header = [NSString stringWithFormat:@"\n==== foobar2000 session, pid %d, JL Shell %s ====\n",
                            NSProcessInfo.processInfo.processIdentifier, SHELL_VERSION];
        [_file writeData:[header dataUsingEncoding:NSUTF8StringEncoding] error:nil];
        _formatter = [[NSDateFormatter alloc] init];
        _formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    }

    bool _opened = false;
    NSFileHandle* _file = nil;
    NSDateFormatter* _formatter = nil;
};

}  // namespace

void JLShellEnableFileLog(void) {
    jl::shell::shellLog().alsoTo(std::make_shared<FileLog>());
}

void JLShellLog(NSString* message) {
    jl::shell::shellLog().line(message.UTF8String ?: "");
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

BOOL JLShellElementResolves(NSString* name) {
    if (name.length == 0) return NO;
    const char* cname = name.UTF8String;
    if (!cname) return NO;
    try {
        for (auto element : ui_element_mac::enumerate()) {
            if (element->match_name(cname) && element->get_guid() != jl::shell::kShellElementGuid) return YES;
        }
    } catch (...) {
    }
    return NO;
}

NSString* JLShellElementIdentity(NSString* name) {
    if (name.length == 0) return nil;
    const char* cname = name.UTF8String;
    if (!cname) return nil;
    try {
        for (auto element : ui_element_mac::enumerate()) {
            if (!element->match_name(cname)) continue;
            const GUID guid = element->get_guid();
            if (guid == jl::shell::kShellElementGuid) continue;
            return [NSString stringWithUTF8String:pfc::print_guid(guid).c_str()];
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
