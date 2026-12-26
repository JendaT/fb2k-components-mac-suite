//
//  TidalDownloadPanel.mm
//  foo_jl_tidal_mac
//

#import "TidalDownloadPanel.h"
#import "../../../../shared/mac/Bridge.h"
#include "tidal/fb2k/TidalSaver.h"

using jl::ns;

static constexpr auto kMetrics = jl::tidal::kDownloadWindow;

@implementation JLTidalDownloadPanel {
    NSPanel *_panel;
    NSStackView *_stack;
    NSTextField *_destinationLabel;
    NSTextField *_countLabel;
    NSTextField *_currentLabel;
    NSProgressIndicator *_bar;
    NSStackView *_progressButtons;
    NSButton *_cancelButton;
    NSTextField *_summaryLabel;
    NSScrollView *_listScroll;
    NSTextView *_listView;
    NSStackView *_endButtons;
    NSButton *_finderButton;

    jl::tidal::DownloadSession _session;
    jl::ObserverList<const jl::tidal::SaveEvent &>::Token _events;
}

+ (void)install {
    // As long as the program.
    static JLTidalDownloadPanel *const panel = [[JLTidalDownloadPanel alloc] init];
    panel.cancelAll = ^{ jl::tidal::librarySaver().cancelAll(); };
    panel->_events = jl::tidal::librarySaver().events.add([](const jl::tidal::SaveEvent &event) { [panel follow:event]; });
}

#pragma mark - Window

static NSTextField *makeLabel(CGFloat size, NSColor *color) {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:size];
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label.widthAnchor constraintEqualToConstant:kMetrics.contentWidth].active = YES;
    return label;
}

- (void)buildPanel {
    if (_panel) return;

    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, kMetrics.contentWidth + 2 * kMetrics.inset, 140)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                  NSWindowStyleMaskUtilityWindow |
                                                  NSWindowStyleMaskNonactivatingPanel
                                          backing:NSBackingStoreBuffered
                                            defer:YES];
    _panel.title = @(jl::tidal::kDownloadWindowTitle);
    _panel.floatingPanel = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.becomesKeyOnlyIfNeeded = YES;
    _panel.releasedWhenClosed = NO;
    _panel.delegate = self;

    _destinationLabel = makeLabel(kMetrics.smallText, [NSColor secondaryLabelColor]);
    _countLabel = makeLabel(kMetrics.text, [NSColor labelColor]);
    _currentLabel = makeLabel(kMetrics.smallText, [NSColor labelColor]);
    _summaryLabel = makeLabel(kMetrics.text, [NSColor labelColor]);

    _bar = [[NSProgressIndicator alloc] init];
    _bar.style = NSProgressIndicatorStyleBar;
    _bar.indeterminate = NO;
    _bar.minValue = 0;
    _bar.translatesAutoresizingMaskIntoConstraints = NO;
    [_bar.widthAnchor constraintEqualToConstant:kMetrics.contentWidth].active = YES;

    _cancelButton = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancelClicked:)];
    _progressButtons = [[NSStackView alloc] init];
    _progressButtons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    _progressButtons.translatesAutoresizingMaskIntoConstraints = NO;
    [_progressButtons addView:_cancelButton inGravity:NSStackViewGravityTrailing];
    [_progressButtons.widthAnchor constraintEqualToConstant:kMetrics.contentWidth].active = YES;

    _listScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kMetrics.contentWidth, kMetrics.listHeight)];
    _listScroll.hasVerticalScroller = YES;
    _listScroll.borderType = NSBezelBorder;
    _listScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [_listScroll.widthAnchor constraintEqualToConstant:kMetrics.contentWidth].active = YES;
    [_listScroll.heightAnchor constraintEqualToConstant:kMetrics.listHeight].active = YES;
    NSSize listSize = _listScroll.contentSize;
    _listView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, listSize.width, listSize.height)];
    _listView.editable = NO;
    _listView.selectable = YES;
    _listView.font = [NSFont systemFontOfSize:kMetrics.smallText];
    _listView.textContainerInset = NSMakeSize(4, 4);
    _listView.minSize = NSMakeSize(0, listSize.height);
    _listView.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    _listView.verticallyResizable = YES;
    _listView.horizontallyResizable = NO;
    _listView.autoresizingMask = NSViewWidthSizable;
    _listView.textContainer.widthTracksTextView = YES;
    _listScroll.documentView = _listView;

    _finderButton = [NSButton buttonWithTitle:@"Show in Finder" target:self action:@selector(showInFinder:)];
    NSButton *closeButton = [NSButton buttonWithTitle:@"Close" target:self action:@selector(closeClicked:)];
    _endButtons = [[NSStackView alloc] init];
    _endButtons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    _endButtons.translatesAutoresizingMaskIntoConstraints = NO;
    [_endButtons addView:_finderButton inGravity:NSStackViewGravityTrailing];
    [_endButtons addView:closeButton inGravity:NSStackViewGravityTrailing];
    [_endButtons.widthAnchor constraintEqualToConstant:kMetrics.contentWidth].active = YES;

    _stack = [NSStackView stackViewWithViews:@[_destinationLabel, _countLabel, _currentLabel, _bar,
                                               _progressButtons, _summaryLabel, _listScroll, _endButtons]];
    _stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _stack.alignment = NSLayoutAttributeLeading;
    _stack.spacing = kMetrics.spacing;
    _stack.edgeInsets = NSEdgeInsetsMake(kMetrics.inset, kMetrics.inset, kMetrics.inset, kMetrics.inset);
    _stack.detachesHiddenViews = YES;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *content = _panel.contentView;
    [content addSubview:_stack];
    [NSLayoutConstraint activateConstraints:@[
        [_stack.topAnchor constraintEqualToAnchor:content.topAnchor],
        [_stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [_stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [_stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
    ]];
    [_panel center];
}

// Shows the window without making foobar2000 active or taking focus.
- (void)showPanel {
    [self buildPanel];
    if (!_panel.visible) [_panel orderFront:nil];
}

- (void)fitPanelKeepingTop {
    [_stack layoutSubtreeIfNeeded];
    NSSize size = _stack.fittingSize;
    NSRect frame = _panel.frame;
    NSRect content = [_panel contentRectForFrameRect:frame];
    CGFloat top = NSMaxY(frame);
    content.size = size;
    NSRect fitted = [_panel frameRectForContentRect:content];
    fitted.origin.x = frame.origin.x;
    fitted.origin.y = top - fitted.size.height;
    [_panel setFrame:fitted display:YES];
}

- (void)showView {
    const jl::tidal::DownloadView &view = _session.view();
    const BOOL running = view.isRunning;
    _destinationLabel.stringValue = ns(view.destination);
    _countLabel.stringValue = ns(view.count);
    _currentLabel.stringValue = ns(view.current);
    _bar.maxValue = static_cast<double>(view.total);
    _bar.doubleValue = static_cast<double>(view.done);
    _cancelButton.enabled = view.canCancel;
    if (!running) {
        _summaryLabel.stringValue = ns(view.summary);
        _listView.string = [ns(view.problems) componentsJoinedByString:@"\n"];
        _finderButton.enabled = view.canShowFolder;
    }

    // Only when the parts change: the window keeps its size between tracks.
    const BOOL hidesList = running || view.problems.empty();
    if (_countLabel.hidden == !running && _summaryLabel.hidden == running && _listScroll.hidden == hidesList) return;
    for (NSView *part in @[_countLabel, _currentLabel, _bar, _progressButtons]) part.hidden = !running;
    _summaryLabel.hidden = running;
    _listScroll.hidden = hidesList;
    _endButtons.hidden = running;
    [self fitPanelKeepingTop];
}

- (void)follow:(const jl::tidal::SaveEvent &)event {
    [self buildPanel];
    const bool isWanted = _session.follow(event);
    [self showView];
    if (isWanted) [self showPanel];
}

#pragma mark - Actions

- (void)cancelClicked:(id)sender {
    if (self.cancelAll) self.cancelAll();
    _session.cancel();
    [self showView];
}

- (void)showInFinder:(id)sender {
    if (_session.folder().empty()) return;
    [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:ns(_session.folder()) isDirectory:YES]];
}

- (void)closeClicked:(id)sender {
    [_panel orderOut:nil];
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
    _session.closeWindow();
    [_panel orderOut:nil];
    return NO;
}

@end
