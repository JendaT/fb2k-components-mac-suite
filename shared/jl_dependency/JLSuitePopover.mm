//
// JLSuitePopover.mm
//
// JLSuiteFlow keeps the list and the installs and outlives the popover;
// JLSuiteViewController draws it, and JLSuiteGuide one component's page. The network is used only once the popover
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

#import "JLSuiteGuide.h"
#include "jl_dependency_restart.h"
#include "jl_suite_core.h"

using namespace jl_dep;

namespace {

NSString *const kSuiteRepository = @"JendaT/fb2k-components-mac-suite";
NSString *const kSuiteWebsite = @"https://jendat.github.io/fb2k-components-mac-suite/";
constexpr NSTimeInterval kListKept = 10 * 60;      // GitHub allows 60 requests an hour without a login

const CGFloat kSuiteWidth = 380;
const CGFloat kSuiteGuideWidth = 500;
const CGFloat kSuiteMargin = 14;
const CGFloat kSuiteRowHeight = 36;
const CGFloat kSuiteListMax = 12.5 * kSuiteRowHeight;   // the half row shows that the list goes on
const CGFloat kSuiteHeader = 40;
const CGFloat kSuiteFooter = 46;

char kSuitePopoverKey, kSuiteButtonKey, kSuiteInfoKey;   // download button -> popover; "?" -> download button; guide button -> "?"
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

std::string suiteOwnComponent() {
    return suiteFileStem(core_api::get_my_file_name());
}

// This component's name, for the others while it installs
NSString *suiteOwnName() {
    const std::string mine = suiteOwnComponent();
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
@property (nonatomic, weak) id owner;                           // whose redraw it is
- (void)opened;
- (void)refresh;
- (void)reload;
- (void)installSelected;
- (void)installOne:(JLSuiteRow *)row;
- (JLSuiteRow *)rowFor:(const std::string &)component;
- (std::vector<SuiteNotes>)notesFor:(JLSuiteRow *)row;
- (JLComponentInstaller *)reader;
- (void)cancel;
- (BOOL)restartPending;
- (std::vector<std::string>)changedNames;
- (void)restart;
@end

@implementation JLSuiteFlow {
    NSString *_folder;
    JLComponentInstaller *_lister;
    JLComponentInstaller *_current;
    NSMutableArray<JLSuiteRow *> *_queue;
    NSDate *_listedAt;
    std::vector<Release> _releases;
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
    _releases = releases;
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

- (JLSuiteRow *)rowFor:(const std::string &)component {
    for (JLSuiteRow *row in _rows) {
        if (row->item.component == component) return row;
    }
    return nil;
}

- (std::vector<SuiteNotes>)notesFor:(JLSuiteRow *)row {
    return suiteNotes(_releases, row->item.component, parseVersion(suiteUtf8(row.diskVersion)));
}

- (JLComponentInstaller *)reader {
    return [self installerFor:SuiteItem{}];
}

- (void)installSelected {
    [self install:[_rows filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(JLSuiteRow *row, id) {
        return row.selected;
    }]]];
}

- (void)installOne:(JLSuiteRow *)row {
    if (row) [self install:@[ row ]];
}

- (void)install:(NSArray<JLSuiteRow *> *)rows {
    if (_working || _listing) return;
    [self readStates];
    if (_lockHolder) {
        [self post];
        return;
    }
    [_queue removeAllObjects];
    for (JLSuiteRow *row in rows) {
        if (!suiteOffers(row->state)) continue;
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

- (std::vector<std::string>)changedNames {
    std::vector<std::string> names;
    for (JLSuiteRow *row in _rows) {
        if (row->state == SuiteState::RestartPending) names.push_back(row->item.displayName);
    }
    return names;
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

// Shows that a row can be clicked
@interface JLSuiteRowButton : NSButton
@end
@implementation JLSuiteRowButton
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
}
@end

@interface JLSuiteViewController : NSViewController <NSPopoverDelegate>
@property (nonatomic, weak) NSPopover *popover;
- (void)openGuideOf:(const std::string &)component;     // as soon as the list has it
@end

@implementation JLSuiteViewController {
    NSTextField *_message;
    NSScrollView *_scroll;
    JLSuiteListView *_list;
    NSButton *_install;
    NSButton *_restart;
    NSButton *_link;
    NSButton *_back;
    NSTextField *_title;
    JLSuiteGuide *_guide;
    std::string _shown;             // the component whose page is open; empty: the list
    std::string _wanted;            // the one to open once the list is there
    NSProgressIndicator *_spinner;
    NSTimer *_poll;
}

- (void)loadView {
    JLSuiteListView *view = [[JLSuiteListView alloc] initWithFrame:NSMakeRect(0, 0, kSuiteWidth, kSuiteHeader + 80 + kSuiteFooter)];
    self.view = view;

    _title = [NSTextField labelWithString:@""];
    _title.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    [view addSubview:_title];
    _back = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:@"Back to the list"]
                               target:self action:@selector(backClicked:)];
    _back.bordered = NO;
    _back.toolTip = @"Back to the list";
    _back.keyEquivalent = @"[";     // Command-[, as in Safari and Finder
    _back.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    _back.frame = NSMakeRect(kSuiteMargin - 6, 10, 24, 24);
    [view addSubview:_back];
    _link = [NSButton buttonWithTitle:@"" target:self action:@selector(linkClicked:)];
    _link.bordered = NO;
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
    [JLSuiteFlow shared].owner = self;
    [[JLSuiteFlow shared] opened];
    [self update];
}

- (void)popoverDidClose:(NSNotification *)note {
    [_guide stop];
    [_poll invalidate];
    _poll = nil;
    // This can come after the next popover has opened
    if ([JLSuiteFlow shared].owner == self) [JLSuiteFlow shared].changed = nil;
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
    const CGFloat right = kSuiteWidth - kSuiteMargin - 12;     // the chevrons come after it
    CGFloat y = 0;
    NSInteger index = 0;
    for (JLSuiteRow *row in flow.rows) {
        const BOOL offered = suiteOffers(row->state) && !flow.lockHolder;
        NSString *name = suiteString(row->item.displayName);
        NSButton *box = [NSButton checkboxWithTitle:@"" target:self action:@selector(boxClicked:)];
        box.accessibilityLabel = name;
        box.tag = index;
        // What is installed shows as ticked and fixed
        const BOOL settled = row->state == SuiteState::Installed || row->state == SuiteState::RestartPending;
        box.state = settled || row.selected ? NSControlStateValueOn : NSControlStateValueOff;
        box.enabled = offered && !flow.working;
        box.frame = NSMakeRect(kSuiteMargin, y + 2, 18, 18);
        box.toolTip = [row explanation];
        [_list addSubview:box];
        // The rest of the row opens the component's page
        JLSuiteRowButton *open = [[JLSuiteRowButton alloc] initWithFrame:NSMakeRect(kSuiteMargin + 20, y, kSuiteWidth - kSuiteMargin - 20, kSuiteRowHeight)];
        open.title = @"";
        open.bordered = NO;
        open.target = self;
        open.action = @selector(rowClicked:);
        open.tag = index++;
        open.toolTip = [row explanation];
        open.accessibilityLabel = [NSString stringWithFormat:@"About %@", name];
        NSTextField *label = [self label:name size:13 color:[NSColor labelColor]
                                   frame:NSMakeRect(kSuiteMargin + 20, y + 2, right - statusWidth - kSuiteMargin - 24, 17)];
        [_list addSubview:label];
        NSTextField *summary = [self label:suiteString(row->item.summary) size:10 color:[NSColor secondaryLabelColor]
                                     frame:NSMakeRect(kSuiteMargin + 20, y + 19, right - kSuiteMargin - 20, 14)];
        [_list addSubview:summary];
        NSColor *color = row.failure ? [NSColor systemRedColor] : [NSColor secondaryLabelColor];
        NSTextField *status = [self label:[row status] size:11 color:color
                                    frame:NSMakeRect(right - statusWidth, y + 4, statusWidth, 15)];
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
        NSImageView *chevron = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"chevron.right" accessibilityDescription:nil]];
        chevron.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:9 weight:NSFontWeightSemibold];
        chevron.contentTintColor = [NSColor tertiaryLabelColor];
        chevron.frame = NSMakeRect(kSuiteWidth - kSuiteMargin - 8, y + 5, 10, 13);
        [_list addSubview:chevron];
        [_list addSubview:open];        // on top, so that the whole row is clickable
        y += kSuiteRowHeight;
    }
    [_list setFrameSize:NSMakeSize(kSuiteWidth, std::max<CGFloat>(y, 1))];
}

- (void)update {
    JLSuiteFlow *flow = [JLSuiteFlow shared];
    const NSPoint scrolled = _scroll.contentView.bounds.origin;
    [self fillList:flow];

    // A component that isn't released leaves the list
    if (!_wanted.empty()) {
        JLSuiteRow *wanted = [flow rowFor:_wanted];
        if (wanted || !flow.listing) _wanted.clear();
        if (wanted) [self showPage:wanted];
    }

    // A reload may have dropped the component whose page is open
    JLSuiteRow *shown = _shown.empty() ? nil : [flow rowFor:_shown];
    if (!shown) _shown.clear();
    const CGFloat width = shown ? kSuiteGuideWidth : kSuiteWidth;
    [self updateHeader:shown width:width];

    NSUInteger installs = 0, updates = 0;
    for (JLSuiteRow *row in shown ? @[ shown ] : flow.rows) {
        if (!shown && !row.selected) continue;
        if (row->state == SuiteState::Missing) installs++;
        if (row->state == SuiteState::UpdateAvailable) updates++;
    }
    NSString *message = @"";
    if (flow.listing) message = @"Looking up the releases on GitHub";
    else if (flow.problem) message = flow.problem;
    else if (flow.lockHolder) message = [NSString stringWithFormat:@"%@ is installing a component", flow.lockHolder];
    else if (!flow.working && flow.restartPending) message = suiteString(suiteRestartNote([flow changedNames]));
    else if (shown && !flow.working) message = [shown status];
    else if (flow.incomplete) message = @"The list may be incomplete; see GitHub.";

    if (shown && flow.working) message = [shown status];
    const CGFloat listHeight = shown ? kSuiteListMax
                               : flow.rows.count ? std::min(kSuiteListMax, _list.frame.size.height) : 0;
    const NSSize size = NSMakeSize(width, kSuiteHeader + listHeight + kSuiteFooter);
    _scroll.hidden = shown != nil;
    _guide.view.hidden = !shown;
    _guide.view.frame = NSMakeRect(0, kSuiteHeader, width, listHeight);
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
    _install.hidden = (!flow.working && !flow.rows.count && !flow.problem) || (shown && !flow.working && !suiteOffers(shown->state));
    _restart.hidden = !flow.restartPending;
    _restart.toolTip = suiteString(suiteRestartReason([flow changedNames]));
    _restart.enabled = !flow.working && !flow.lockHolder;
    CGFloat right = width - kSuiteMargin;              // of the bezels, which may sit inside their frames
    const CGFloat top = kSuiteHeader + listHeight + 9;
    for (NSButton *button in @[ _install, _restart ]) {
        if (button.hidden) continue;
        [button sizeToFit];
        const NSEdgeInsets inset = button.alignmentRectInsets;
        const CGFloat x = right + inset.right - button.frame.size.width;
        button.frameOrigin = NSMakePoint(x, top);
        right = x + inset.left - 8;
    }
    const BOOL busy = flow.listing || flow.working || (shown && _guide.loading);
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
    else if (!_shown.empty()) [flow installOne:[flow rowFor:_shown]];
    else [flow installSelected];
}

- (void)restartClicked:(id)sender {
    [[JLSuiteFlow shared] restart];
}

- (void)updateHeader:(JLSuiteRow *)shown width:(CGFloat)width {
    NSString *title = @"Components in this suite", *link = @"GitHub", *tip = @"Open the suite's releases on GitHub";
    if (shown) {
        const KnownComponent *known = knownComponent(shown->item.component);
        title = suiteString(shown->item.displayName);
        link = known && *known->page ? @"Website" : nil;
        tip = @"Open its page on the suite's website";
    }
    _back.hidden = !shown;
    _title.stringValue = title;
    _title.frame = NSMakeRect(shown ? kSuiteMargin + 20 : kSuiteMargin, 13, width - 2 * kSuiteMargin - 90, 18);
    _link.hidden = !link;
    _link.toolTip = tip;
    _link.attributedTitle = [[NSAttributedString alloc] initWithString:link ?: @"" attributes:@{
        NSForegroundColorAttributeName: [NSColor linkColor], NSFontAttributeName: [NSFont systemFontOfSize:11] }];
    [_link sizeToFit];
    _link.frameOrigin = NSMakePoint(width - kSuiteMargin - _link.frame.size.width, 13);
}

- (void)rowClicked:(NSButton *)sender {
    JLSuiteFlow *flow = [JLSuiteFlow shared];
    if (sender.tag < 0 || static_cast<NSUInteger>(sender.tag) >= flow.rows.count) return;
    // After the click is done: update replaces the button being clicked. Before the focus of showPage.
    dispatch_async(dispatch_get_main_queue(), ^{ [self update]; });
    [self showPage:flow.rows[sender.tag]];
}

- (void)openGuideOf:(const std::string &)component {
    _wanted = component;
}

- (void)showPage:(JLSuiteRow *)row {
    if (!_guide) {
        _guide = [[JLSuiteGuide alloc] initWithWidth:kSuiteGuideWidth];
        __weak JLSuiteViewController *weakSelf = self;
        _guide.changed = ^{ [weakSelf update]; };
        [self.view addSubview:_guide.view];
    }
    _shown = row->item.component;
    [_guide show:row->item notes:[[JLSuiteFlow shared] notesFor:row] update:row->state == SuiteState::UpdateAvailable
          reader:[[JLSuiteFlow shared] reader] repository:kSuiteRepository];
    // Else the focus lands on the link, with a ring; here the arrow keys scroll
    dispatch_async(dispatch_get_main_queue(), ^{ [self.view.window makeFirstResponder:self->_guide.text]; });
}

- (void)backClicked:(id)sender {
    [_guide stop];
    _shown.clear();
    [self update];
    [self.view.window makeFirstResponder:nil];
}

- (void)linkClicked:(id)sender {
    const KnownComponent *known = _shown.empty() ? nullptr : knownComponent(_shown);
    NSString *url = known ? [NSString stringWithFormat:@"%@#%s", kSuiteWebsite, known->page]
                          : [NSString stringWithFormat:@"https://github.com/%@/releases", kSuiteRepository];
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:url]];
}

// The page's button: a second click closes the popover
+ (void)toggle:(NSButton *)sender {
    NSPopover *shown = objc_getAssociatedObject(sender, &kSuitePopoverKey);
    if (shown.shown) [shown performClose:nil];
    else [self openFrom:sender guideOf:""];
}

+ (void)openFrom:(NSButton *)button guideOf:(const std::string &)component {
    JLSuiteViewController *controller = [[JLSuiteViewController alloc] init];
    [controller openGuideOf:component];
    NSPopover *popover = [[NSPopover alloc] init];
    popover.behavior = NSPopoverBehaviorTransient;
    popover.contentViewController = controller;
    popover.delegate = controller;
    controller.popover = popover;
    objc_setAssociatedObject(button, &kSuitePopoverKey, popover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [popover showRelativeToRect:button.bounds ofView:button preferredEdge:NSRectEdgeMaxY];
}

// In the "?" popover
+ (void)guideClicked:(NSButton *)sender {
    NSButton *info = objc_getAssociatedObject(sender, &kSuiteInfoKey);
    [info performClick:nil];        // a second click closes it
    NSButton *button = objc_getAssociatedObject(info, &kSuiteButtonKey);
    if (button.window) [self openFrom:button guideOf:suiteOwnComponent()];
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
    objc_setAssociatedObject(infoButton, &kSuiteButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

NSButton *JLSuiteGuideButton(NSButton *infoButton) {
    NSButton *button = [NSButton buttonWithTitle:@"Open Guide" target:[JLSuiteViewController class] action:@selector(guideClicked:)];
    button.controlSize = NSControlSizeSmall;
    button.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
    objc_setAssociatedObject(button, &kSuiteInfoKey, infoButton, OBJC_ASSOCIATION_ASSIGN);      // the popover hangs on it
    return button;
}
