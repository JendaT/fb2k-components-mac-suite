//
//  JLShellHost.mm
//  foo_jl_shell
//

#import "JLShellHost.h"
#import "Bridge.h"

#include "../Integration/ComponentInfo.h"
#include "shell/HostElements.h"
#include "shell/fb2k/ShellContext.h"
#include "shell/fb2k/ShellGuids.h"

namespace {

/// A registered ui_element_mac.
class MacElement final : public jl::shell::HostElement {
public:
    explicit MacElement(ui_element_mac::ptr element) : _element(std::move(element)) {}
    const ui_element_mac::ptr& element() const { return _element; }

    bool answersTo(const std::string& name) override { return _element->match_name(name.c_str()); }
    bool isShell() override { return _element->get_guid() == jl::shell::kShellElementGuid; }
    std::string identity() override { return pfc::print_guid(_element->get_guid()).c_str(); }
    /// The SDK marks get_name() "reserved for future use", so tolerate
    /// implementations that return nothing, or text that isn't UTF-8.
    std::string displayName() override {
        fb2k::stringRef name = _element->get_name();
        return name.is_valid() && name->c_str() && jl::nsOrNil(name->c_str()) ? name->c_str() : "";
    }

private:
    ui_element_mac::ptr _element;
};

class MacElements final : public jl::shell::HostElements {
public:
    void each(const std::function<bool(jl::shell::HostElement&)>& visit) override {
        for (auto element : ui_element_mac::enumerate()) {
            MacElement entry(element);
            if (!visit(entry)) return;
        }
    }
};

MacElements g_elements;

}  // namespace

NSViewController* JLShellInstantiateElement(NSString* name,
                                            NSDictionary<NSString*, NSString*>* params,
                                            NSString** error) {
    NSString* failure = nil;
    NSViewController* result = nil;
    @try {
        const std::string reason = jl::shell::hostElement(g_elements, name.UTF8String ?: "", [&](jl::shell::HostElement& found) {
            service_ptr arg = fb2k::wrapNSObject(params);
            service_ptr instance = static_cast<MacElement&>(found).element()->instantiate(arg);
            id object = instance.is_valid() ? fb2k::unwrapNSObject(instance) : nil;
            if (![object isKindOfClass:[NSViewController class]]) return false;
            NSViewController* controller = (NSViewController*)object;
            // Load the view inside the guards: most components do their real
            // work in loadView/viewDidLoad, and a throw there must end as a
            // placeholder, not a crash.
            (void)controller.view;
            result = controller;
            return true;
        });
        // An exception's text need not be UTF-8.
        failure = jl::nsOrNil(reason) ?: [NSString stringWithFormat:@"%s", reason.c_str()];
    } @catch (NSException* exception) {
        failure = [NSString stringWithFormat:@"the element raised %@: %@",
                   exception.name, exception.reason];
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

BOOL JLShellElementResolves(NSString* name) {
    return jl::shell::elementResolves(g_elements, name.UTF8String ?: "");
}

NSString* JLShellElementIdentity(NSString* name) {
    const std::string identity = jl::shell::elementIdentity(g_elements, name.UTF8String ?: "");
    return identity.empty() ? nil : jl::ns(identity);
}

NSString* JLShellElementDisplayName(NSString* name) {
    const std::string text = jl::shell::elementDisplayName(g_elements, name.UTF8String ?: "");
    return text.empty() ? nil : jl::ns(text);
}

void JLShellLogElementCensus(void) {
    const auto sort = [](std::vector<std::string>& names) {
        names = jl::strs([jl::ns(names) sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]);
    };
    for (const std::string& line : jl::shell::elementCensus(g_elements, sort)) jl::shell::shellLog().line(line);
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
