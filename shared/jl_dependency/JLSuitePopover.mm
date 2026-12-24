//
// JLSuitePopover.mm
//
// JLSuiteFlow keeps the list and the installs and outlives the popover;
// JLSuiteViewController draws it. The network is used only once the popover
// is opened. No alerts: they would take the focus and close the popover, so
// errors are shown in the rows and the restart in the footer.
//

#import "JLSuitePopover.h"

#import "JLComponentInstaller.h"

#include <foobar2000/SDK/foobar2000.h>

#import <objc/runtime.h>

#include <sys/stat.h>

#include <algorithm>
#include <cmath>
#include <ctime>
#include <set>

#include "jl_dependency_restart.h"
#include "jl_suite_core.h"

using namespace jl_dep;

namespace {

NSString *const kSuiteRepository = @"JendaT/fb2k-components-mac-suite";
constexpr NSTimeInterval kListKept = 10 * 60;      // GitHub allows 60 requests an hour without a login

const CGFloat kSuiteWidth = 380;
const CGFloat kSuiteMargin = 14;
const CGFloat kSuiteRowHeight = 36;
const CGFloat kSuiteListMax = 12.5 * kSuiteRowHeight;   // the half row shows that the list goes on
const CGFloat kSuiteHeader = 40;
const CGFloat kSuiteFooter = 46;

time_t g_suiteLaunch = 0;                          // when foobar2000 had loaded its components

std::string suiteUtf8(NSString *s) {
    return s ? std::string(s.UTF8String ?: "") : std::string();
}

NSString *suiteString(const std::string &s) {
    return [NSString stringWithUTF8String:s.c_str()] ?: @"";
}

NSString *suiteUserComponents() {
    pfc::string8 native;
    try {
        native = filesystem::g_get_native_path(core_api::pathInProfile("user-components"));
    } catch (...) {
        return nil;
    }
    return native.length() ? [NSString stringWithUTF8String:native.c_str()] : nil;
}

// "/x/foo_jl_bpm.component" -> "foo_jl_bpm"
std::string suiteFileStem(const char *path) {
    std::string name = path ? path : "";
    const size_t slash = name.find_last_of('/');
    if (slash != std::string::npos) name = name.substr(slash + 1);
    return name.substr(0, name.find('.'));
}

std::set<std::string> suiteLoadedComponents() {
    std::set<std::string> out;
    for (auto component : componentversion::enumerate()) {
        try {
            pfc::string8 file;
            component->get_file_name(file);
            out.insert(suiteFileStem(file.c_str()));
        } catch (...) {
        }
    }
    return out;
}

// This component's name, for the others while it installs
NSString *suiteOwnName() {
    const std::string mine = suiteFileStem(core_api::get_my_file_name());
    for (const KnownComponent &k : knownComponents()) {
        if (mine == k.component) return @(k.displayName);
    }
    return mine.empty() ? @"another component" : suiteString(mine);
}

class JLSuiteLaunch : public initquit {
public:
    void on_init() override {
        g_suiteLaunch = std::time(nullptr);
        @autoreleasepool {
            NSString *folder = suiteUserComponents();
            if (folder) [JLComponentInstaller cleanUpSuiteAtLaunch:folder];
        }
    }
};
FB2K_SERVICE_FACTORY(JLSuiteLaunch);

} // namespace

// ---------------------------------------------------------------------------

@interface JLSuiteRow : NSObject {
@public
    SuiteItem item;
    SuiteState state;
}
@property (nonatomic) BOOL selected;
@property (nonatomic) BOOL queued;                 // ticked and waiting its turn, or installing
@property (nonatomic, copy) NSString *step;        // while it installs
@property (nonatomic, copy) NSString *failure;
@property (nonatomic, copy) NSString *diskVersion;
@end

@implementation JLSuiteRow

- (NSString *)status {
    if (_failure) return _failure;
    if (_step) return _step;
    if (_queued) return @"Waiting";
    NSString *released = suiteString(toString(item.version));
    switch (state) {
        case SuiteState::Missing:
            return [NSString stringWithFormat:@"%@, %.1f MB", released, item.package.size / (1024.0 * 1024.0)];
        case SuiteState::UpdateAvailable:
            return [NSString stringWithFormat:@"%@ \u2192 %@", _diskVersion, released];
        case SuiteState::Installed: return [NSString stringWithFormat:@"%@ installed", _diskVersion ?: @""];
        case SuiteState::RestartPending: return @"Loads after a restart";
        case SuiteState::NotLoaded: return @"Installed, but not loaded";
        case SuiteState::Elsewhere: return @"Installed elsewhere";
        case SuiteState::Conflict: return @"Two copies found";
    }
    return @"";
}

- (NSString *)explanation {
    if (_failure) return _failure;
    switch (state) {
        case SuiteState::NotLoaded:
            return @"The component is in foobar2000's components folder, but foobar2000 did not load it at launch.";
        case SuiteState::Elsewhere:
            return @"foobar2000 loaded this component from another place. Installing it here would load it twice.";
        case SuiteState::Conflict:
            return [NSString stringWithFormat:@"%@.component lies directly in user-components. Remove that copy first; "
                                              @"installing would load the component twice.", suiteString(item.component)];
        default: return suiteString(item.summary);
    }
}

@end

// ---------------------------------------------------------------------------

@interface JLSuiteFlow : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSArray<JLSuiteRow *> *rows;
@property (nonatomic, readonly) BOOL listing;
@property (nonatomic, readonly) BOOL working;
@property (nonatomic, readonly) BOOL incomplete;
@property (nonatomic, readonly, copy) NSString *problem;
@property (nonatomic, readonly, copy) NSString *lockHolder;    // another component's install
@property (nonatomic, copy) void (^changed)(void);              // the open popover's redraw
- (void)opened;
- (void)refresh;
- (void)reload;
- (void)installSelected;
- (void)cancel;
- (BOOL)restartPending;
- (void)restart;
@end

@implementation JLSuiteFlow {
    NSString *_folder;
    JLComponentInstaller *_lister;
    JLComponentInstaller *_current;
    NSMutableArray<JLSuiteRow *> *_queue;
    NSDate *_listedAt;
}

+ (instancetype)shared {
    static JLSuiteFlow *flow;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ flow = [[JLSuiteFlow alloc] init]; });
    return flow;
}

- (instancetype)init {
    if ((self = [super init])) {
        _rows = @[];
        _queue = [NSMutableArray array];
    }
    return self;
}

- (JLComponentInstaller *)installerFor:(const SuiteItem &)item {
    JLDependencyDescriptor *d = [[JLDependencyDescriptor alloc] init];
    d.component = suiteString(item.component);
    d.displayName = suiteString(item.displayName);
    d.tagPrefix = @"";
    d.assetName = suiteString(item.package.name);
    d.minVersion = suiteString(toString(item.version));
    d.repository = kSuiteRepository;
    d.dependentName = suiteOwnName();
    return [[JLComponentInstaller alloc] initWithDescriptor:d userComponents:_folder];
}

- (void)post {
    if (_changed) _changed();
}

- (void)opened {
    if (!_folder) {
        _folder = [suiteUserComponents() stringByResolvingSymlinksInPath];
        if (!_folder) {
            _problem = @"foobar2000's components folder could not be found.";
            [self post];
            return;
        }
        _lister = [self installerFor:SuiteItem{}];
    }
    if (_working || _listing) return;
    if (_listedAt && -_listedAt.timeIntervalSinceNow < kListKept) {
        for (JLSuiteRow *row in _rows) row.failure = nil;
        [self refresh];
        return;
    }
    [self reload];
}

- (void)reload {
    if (_working || _listing || !_lister) return;
    _listing = YES;
    _problem = nil;
    [self post];
    __weak JLSuiteFlow *weakSelf = self;
    [_lister listReleases:^(std::vector<Release> releases, BOOL complete, NSString *error) {
        [weakSelf listed:releases complete:complete error:error];
    }];
}

- (void)listed:(const std::vector<Release> &)releases complete:(BOOL)complete error:(NSString *)error {
    _listing = NO;
    if (error) {
        _problem = error;
        [self post];
        return;
    }
    NSMutableArray<JLSuiteRow *> *rows = [NSMutableArray array];
    for (const SuiteItem &item : suiteItems(releases, suiteUtf8(kSuiteRepository))) {
        JLSuiteRow *row = [[JLSuiteRow alloc] init];
        row->item = item;
        [rows addObject:row];
    }
    _rows = rows;
    _incomplete = !complete;
    _listedAt = [NSDate date];
    [self readStates];
    // Updates come ticked, new components do not; nothing starts without the button
    for (JLSuiteRow *row in _rows) row.selected = row->state == SuiteState::UpdateAvailable;
    [self post];
}

- (void)readStates {
    const std::set<std::string> loaded = suiteLoadedComponents();
    NSFileManager *fm = [NSFileManager defaultManager];
    for (JLSuiteRow *row in _rows) {
        NSString *component = suiteString(row->item.component);
        NSString *bundle = [component stringByAppendingPathExtension:@"component"];
        NSString *path = [[_folder stringByAppendingPathComponent:component] stringByAppendingPathComponent:bundle];
        SuiteFacts facts;
        facts.loaded = loaded.count(row->item.component) > 0;
        facts.flatCopy = [fm fileExistsAtPath:[_folder stringByAppendingPathComponent:bundle]];
        struct stat st;
        if (stat(path.fileSystemRepresentation, &st) == 0) {
            facts.onDisk = true;
            // Moving a bundle into place, like copying it, sets its change time
            facts.changedSinceLaunch = g_suiteLaunch > 0 && st.st_ctimespec.tv_sec >= g_suiteLaunch;
            row.diskVersion = [JLComponentInstaller versionOfBundleAt:path];
            facts.diskVersion = parseVersion(suiteUtf8(row.diskVersion));
        } else {
            row.diskVersion = nil;
        }
        row->state = suiteState(facts, row->item.version);
        if (!suiteOffers(row->state)) row.selected = NO;
    }
    _lockHolder = _working ? nil : [_lister lockHolder];
}

- (void)refresh {
    if (_folder) [self readStates];
    [self post];
}

- (void)installSelected {
    if (_working || _listing) return;
    [self readStates];
    if (_lockHolder) {
        [self post];
        return;
    }
    [_queue removeAllObjects];
    for (JLSuiteRow *row in _rows) {
        if (!row.selected || !suiteOffers(row->state)) continue;
        row.failure = nil;
        row.queued = YES;
        [_queue addObject:row];
    }
    _working = _queue.count > 0;
    [self next];
}

- (void)next {
    JLSuiteRow *row = _queue.firstObject;
    if (!row) {
        _working = NO;
        _current = nil;
        [self refresh];
        return;
    }
    [_queue removeObjectAtIndex:0];
    JLReleaseInfo *release = [[JLReleaseInfo alloc] init];
    release.version = suiteString(toString(row->item.version));
    release.tag = suiteString(row->item.tag);
    release.packageURL = suiteString(row->item.package.url);
    release.packageSize = row->item.package.size;
    release.sha256 = suiteString(row->item.sha256);
    row.step = @"Starting";
    _current = [self installerFor:row->item];
    [self post];
    __weak JLSuiteFlow *weakSelf = self;
    [_current install:release
        progress:^(NSString *step, double fraction) {
            row.step = fraction >= 0 ? [NSString stringWithFormat:@"Downloading %.0f%%", 100 * fraction] : step;
            [weakSelf post];
        }
        done:^(NSString *error, BOOL cancelled) {
            row.step = nil;
            row.queued = NO;
            row.failure = error;
            if (!error && !cancelled) row.selected = NO;
            JLSuiteFlow *me = weakSelf;
            [me readStates];
            [me next];
        }];
}

- (void)cancel {
    for (JLSuiteRow *row in _queue) row.queued = NO;
    [_queue removeAllObjects];
    [_current cancel];
    [self post];
}

- (BOOL)restartPending {
    for (JLSuiteRow *row in _rows) {
        if (row->state == SuiteState::RestartPending) return YES;
    }
    return NO;
}

- (void)restart {
    // Not while any component's install may be moving a bundle
    [self readStates];
    if (_working || _lockHolder) {
        [self post];
        return;
    }
    if (JLRestartFoobar()) return;
    _problem = @"foobar2000 could not restart itself; quit and open it again.";
    [self post];
}

@end

// ---------------------------------------------------------------------------

@interface JLSuiteListView : NSView
@end
@implementation JLSuiteListView
- (BOOL)isFlipped { return YES; }
@end

@interface JLSuiteViewController : NSViewController <NSPopoverDelegate>
@property (nonatomic, weak) NSPopover *popover;
@end

@implementation JLSuiteViewController {
    NSTextField *_message;
    NSScrollView *_scroll;
    JLSuiteListView *_list;
    NSButton *_install;
    NSButton *_restart;
    NSButton *_link;
    NSProgressIndicator *_spinner;
    NSTimer *_poll;
}

- (void)loadView {
    JLSuiteListView *view = [[JLSuiteListView alloc] initWithFrame:NSMakeRect(0, 0, kSuiteWidth, kSuiteHeader + 80 + kSuiteFooter)];
    self.view = view;

    NSTextField *title = [NSTextField labelWithString:@"Components in this suite"];
    title.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    title.frame = NSMakeRect(kSuiteMargin, 13, 240, 18);
    [view addSubview:title];
    _link = [NSButton buttonWithTitle:@"GitHub" target:self action:@selector(openReleases:)];
    _link.bordered = NO;
    _link.toolTip = @"Open the suite's releases on GitHub";
    _link.attributedTitle = [[NSAttributedString alloc] initWithString:@"GitHub" attributes:@{
        NSForegroundColorAttributeName: [NSColor linkColor], NSFontAttributeName: [NSFont systemFontOfSize:11] }];
    [_link sizeToFit];
    _link.frameOrigin = NSMakePoint(kSuiteWidth - kSuiteMargin - _link.frame.size.width, 13);
    [view addSubview:_link];

    _list = [[JLSuiteListView alloc] initWithFrame:NSMakeRect(0, 0, kSuiteWidth, 10)];
    _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, kSuiteHeader, kSuiteWidth, 80)];
    _scroll.drawsBackground = NO;
    _scroll.hasVerticalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.scrollerStyle = NSScrollerStyleOverlay;
    _scroll.documentView = _list;
    [view addSubview:_scroll];

    _message = [NSTextField wrappingLabelWithString:@""];
    _message.font = [NSFont systemFontOfSize:11];
    _message.textColor = [NSColor secondaryLabelColor];
    _message.selectable = NO;
    [view addSubview:_message];
    _spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _spinner.displayedWhenStopped = NO;
    [view addSubview:_spinner];
    _restart = [NSButton buttonWithTitle:@"Restart foobar2000" target:self action:@selector(restartClicked:)];
    _install = [NSButton buttonWithTitle:@"Install" target:self action:@selector(installClicked:)];
    [view addSubview:_restart];
    [view addSubview:_install];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    __weak JLSuiteViewController *weakSelf = self;
    [JLSuiteFlow shared].changed = ^{ [weakSelf update]; };
    [[JLSuiteFlow shared] opened];
    [self update];
}

- (void)popoverDidClose:(NSNotification *)note {
    [_poll invalidate];
    _poll = nil;
    [JLSuiteFlow shared].changed = nil;
}

- (NSTextField *)label:(NSString *)text size:(CGFloat)size color:(NSColor *)color frame:(NSRect)frame {
    NSTextField *label = [NSTextField labelWithString:text ?: @""];
    label.font = [NSFont systemFontOfSize:size];
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.frame = frame;
    return label;
}

- (void)fillList:(JLSuiteFlow *)flow {
    for (NSView *v in _list.subviews.copy) [v removeFromSuperview];
    const CGFloat statusWidth = 140;
    CGFloat y = 0;
    NSInteger index = 0;
    for (JLSuiteRow *row in flow.rows) {
        const BOOL offered = suiteOffers(row->state) && !flow.lockHolder;
        NSString *name = suiteString(row->item.displayName);
        NSButton *box = [NSButton checkboxWithTitle:name target:self action:@selector(boxClicked:)];
        box.tag = index++;
        // What is installed shows as ticked and fixed
        const BOOL settled = row->state == SuiteState::Installed || row->state == SuiteState::RestartPending;
        box.state = settled || row.selected ? NSControlStateValueOn : NSControlStateValueOff;
        box.enabled = offered && !flow.working;
        box.frame = NSMakeRect(kSuiteMargin, y + 2, kSuiteWidth - 2 * kSuiteMargin - statusWidth - 6, 18);
        box.toolTip = [row explanation];
        [_list addSubview:box];
        NSTextField *summary = [self label:suiteString(row->item.summary) size:10 color:[NSColor secondaryLabelColor]
                                     frame:NSMakeRect(kSuiteMargin + 20, y + 19, kSuiteWidth - 2 * kSuiteMargin - 20, 14)];
        [_list addSubview:summary];
        NSColor *color = row.failure ? [NSColor systemRedColor] : [NSColor secondaryLabelColor];
        NSTextField *status = [self label:[row status] size:11 color:color
                                    frame:NSMakeRect(kSuiteWidth - kSuiteMargin - statusWidth, y + 4, statusWidth, 15)];
        status.alignment = NSTextAlignmentRight;
        status.toolTip = [row explanation];
        if (row.failure) {
            // Errors are sentences: the whole second line, in place of the summary
            status.stringValue = @"Failed";
            summary.stringValue = row.failure;
            summary.textColor = color;
            summary.toolTip = row.failure;
        }
        [_list addSubview:status];
        y += kSuiteRowHeight;
    }
    [_list setFrameSize:NSMakeSize(kSuiteWidth, std::max<CGFloat>(y, 1))];
}

- (void)update {
    JLSuiteFlow *flow = [JLSuiteFlow shared];
    const NSPoint scrolled = _scroll.contentView.bounds.origin;
    [self fillList:flow];

    NSUInteger installs = 0, updates = 0;
    for (JLSuiteRow *row in flow.rows) {
        if (!row.selected) continue;
        if (row->state == SuiteState::Missing) installs++;
        if (row->state == SuiteState::UpdateAvailable) updates++;
    }
    NSString *message = @"";
    if (flow.listing) message = @"Looking up the releases on GitHub";
    else if (flow.problem) message = flow.problem;
    else if (flow.lockHolder) message = [NSString stringWithFormat:@"%@ is installing a component", flow.lockHolder];
    else if (!flow.working && flow.restartPending) message = @"Restart to load what was installed.";
    else if (flow.incomplete) message = @"The list may be incomplete; see GitHub.";

    const CGFloat listHeight = flow.rows.count ? std::min(kSuiteListMax, _list.frame.size.height) : 0;
    const NSSize size = NSMakeSize(kSuiteWidth, kSuiteHeader + listHeight + kSuiteFooter);
    _scroll.frame = NSMakeRect(0, kSuiteHeader, kSuiteWidth, listHeight);
    [_scroll.contentView scrollToPoint:scrolled];
    [_scroll reflectScrolledClipView:_scroll.contentView];

    // Footer, from the right: the main button, then the restart
    if (flow.working) _install.title = @"Cancel";
    else if (flow.problem && !flow.rows.count) _install.title = @"Try Again";
    else if (installs && updates) _install.title = @"Install and Update";
    else _install.title = updates ? @"Update" : @"Install";
    _install.enabled = flow.working || (flow.problem && !flow.rows.count) ||
                       (!flow.listing && !flow.lockHolder && installs + updates > 0);
    _install.hidden = !flow.working && !flow.rows.count && !flow.problem;
    _restart.hidden = !flow.restartPending;
    _restart.enabled = !flow.working && !flow.lockHolder;
    CGFloat right = kSuiteWidth - kSuiteMargin;        // of the bezels, which may sit inside their frames
    const CGFloat top = kSuiteHeader + listHeight + 9;
    for (NSButton *button in @[ _install, _restart ]) {
        if (button.hidden) continue;
        [button sizeToFit];
        const NSEdgeInsets inset = button.alignmentRectInsets;
        const CGFloat x = right + inset.right - button.frame.size.width;
        button.frameOrigin = NSMakePoint(x, top);
        right = x + inset.left - 8;
    }
    const BOOL busy = flow.listing || flow.working;
    if (busy) [_spinner startAnimation:nil];
    else [_spinner stopAnimation:nil];
    _spinner.frameOrigin = NSMakePoint(kSuiteMargin, top + 7);
    const CGFloat textX = kSuiteMargin + (busy ? 22 : 0);
    _message.stringValue = message;
    _message.frame = NSMakeRect(textX, top + 1, std::max<CGFloat>(0, right - textX), 30);
    if ([_message.cell cellSizeForBounds:NSMakeRect(0, 0, _message.frame.size.width, 100)].height < 20) {
        _message.frame = NSMakeRect(textX, top + 8, _message.frame.size.width, 15);
    }

    if (!NSEqualSizes(size, self.view.frame.size)) {
        self.popover.contentSize = size;
        [self.view setFrameSize:size];
    }

    // Another component's install ends without telling this one: look again
    if (flow.lockHolder && !_poll && self.popover.shown) {
        _poll = [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *) { [[JLSuiteFlow shared] refresh]; }];
    } else if (!flow.lockHolder) {
        [_poll invalidate];
        _poll = nil;
    }
}

- (void)boxClicked:(NSButton *)sender {
    NSArray<JLSuiteRow *> *rows = [JLSuiteFlow shared].rows;
    if (sender.tag < 0 || static_cast<NSUInteger>(sender.tag) >= rows.count) return;
    rows[sender.tag].selected = sender.state == NSControlStateValueOn;
    // After the click is done: update replaces the box being clicked
    dispatch_async(dispatch_get_main_queue(), ^{ [self update]; });
}

- (void)installClicked:(id)sender {
    JLSuiteFlow *flow = [JLSuiteFlow shared];
    if (flow.working) [flow cancel];
    else if (flow.problem && !flow.rows.count) [flow reload];
    else [flow installSelected];
}

- (void)restartClicked:(id)sender {
    [[JLSuiteFlow shared] restart];
}

- (void)openReleases:(id)sender {
    NSString *url = [NSString stringWithFormat:@"https://github.com/%@/releases", kSuiteRepository];
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:url]];
}

// The page's button: a second click closes the popover
+ (void)toggle:(NSButton *)sender {
    static char popoverKey;
    NSPopover *shown = objc_getAssociatedObject(sender, &popoverKey);
    if (shown.shown) {
        [shown performClose:nil];
        return;
    }
    JLSuiteViewController *controller = [[JLSuiteViewController alloc] init];
    NSPopover *popover = [[NSPopover alloc] init];
    popover.behavior = NSPopoverBehaviorTransient;
    popover.contentViewController = controller;
    popover.delegate = controller;
    controller.popover = popover;
    objc_setAssociatedObject(sender, &popoverKey, popover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [popover showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMaxY];
}

@end

// ---------------------------------------------------------------------------

void JLSuiteAddButton(NSView *container, NSButton *infoButton) {
    NSImageSymbolConfiguration *look = [[NSImageSymbolConfiguration configurationWithPointSize:16 weight:NSFontWeightRegular]
        configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[
            [NSColor labelColor], [NSColor tertiaryLabelColor] ]]];
    NSImage *image = [[NSImage imageWithSystemSymbolName:@"arrow.down.circle.fill"
                                accessibilityDescription:@"Get the suite's other components"] imageWithSymbolConfiguration:look];
    NSButton *button = [NSButton buttonWithImage:image target:[JLSuiteViewController class] action:@selector(toggle:)];
    button.bordered = NO;
    button.toolTip = @"Get or update the suite's components";
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [button.trailingAnchor constraintEqualToAnchor:infoButton.leadingAnchor constant:-6],
        [button.centerYAnchor constraintEqualToAnchor:infoButton.centerYAnchor],
    ]];
}
