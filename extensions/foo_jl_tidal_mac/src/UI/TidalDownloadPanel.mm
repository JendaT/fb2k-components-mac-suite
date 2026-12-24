//
//  TidalDownloadPanel.mm
//  foo_jl_tidal_mac
//

#import "TidalDownloadPanel.h"

static const CGFloat kPanelInset = 14;
static const CGFloat kContentWidth = 400;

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

    // The session: every batch queued since the window last showed its end
    // state. Main thread only.
    NSUInteger _pendingBatches;
    NSUInteger _total, _done, _saved, _skipped, _failed, _cancelled;
    NSMutableArray<NSString *> *_problems;
    NSString *_destination;
    BOOL _cancelling;
    BOOL _closedByUser;
}

+ (instancetype)shared {
    static JLTidalDownloadPanel *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[JLTidalDownloadPanel alloc] init]; });
    return instance;
}

+ (void)install {
    [[JLTidalLibrarySaver shared] addObserver:[self shared]];
}

- (instancetype)init {
    if ((self = [super init])) {
        _problems = [NSMutableArray array];
    }
    return self;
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
    [label.widthAnchor constraintEqualToConstant:kContentWidth].active = YES;
    return label;
}

- (void)buildPanel {
    if (_panel) return;

    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, kContentWidth + 2 * kPanelInset, 140)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                  NSWindowStyleMaskUtilityWindow |
                                                  NSWindowStyleMaskNonactivatingPanel
                                          backing:NSBackingStoreBuffered
                                            defer:YES];
    _panel.title = @"TIDAL Downloads";
    _panel.floatingPanel = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.becomesKeyOnlyIfNeeded = YES;
    _panel.releasedWhenClosed = NO;
    _panel.delegate = self;

    _destinationLabel = makeLabel(11, [NSColor secondaryLabelColor]);
    _countLabel = makeLabel(13, [NSColor labelColor]);
    _currentLabel = makeLabel(11, [NSColor labelColor]);
    _summaryLabel = makeLabel(13, [NSColor labelColor]);

    _bar = [[NSProgressIndicator alloc] init];
    _bar.style = NSProgressIndicatorStyleBar;
    _bar.indeterminate = NO;
    _bar.minValue = 0;
    _bar.translatesAutoresizingMaskIntoConstraints = NO;
    [_bar.widthAnchor constraintEqualToConstant:kContentWidth].active = YES;

    _cancelButton = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancelClicked:)];
    _progressButtons = [[NSStackView alloc] init];
    _progressButtons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    _progressButtons.translatesAutoresizingMaskIntoConstraints = NO;
    [_progressButtons addView:_cancelButton inGravity:NSStackViewGravityTrailing];
    [_progressButtons.widthAnchor constraintEqualToConstant:kContentWidth].active = YES;

    _listScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kContentWidth, 130)];
    _listScroll.hasVerticalScroller = YES;
    _listScroll.borderType = NSBezelBorder;
    _listScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [_listScroll.widthAnchor constraintEqualToConstant:kContentWidth].active = YES;
    [_listScroll.heightAnchor constraintEqualToConstant:130].active = YES;
    NSSize listSize = _listScroll.contentSize;
    _listView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, listSize.width, listSize.height)];
    _listView.editable = NO;
    _listView.selectable = YES;
    _listView.font = [NSFont systemFontOfSize:11];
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
    [_endButtons.widthAnchor constraintEqualToConstant:kContentWidth].active = YES;

    _stack = [NSStackView stackViewWithViews:@[_destinationLabel, _countLabel, _currentLabel, _bar,
                                               _progressButtons, _summaryLabel, _listScroll, _endButtons]];
    _stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _stack.alignment = NSLayoutAttributeLeading;
    _stack.spacing = 8;
    _stack.edgeInsets = NSEdgeInsetsMake(kPanelInset, kPanelInset, kPanelInset, kPanelInset);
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

- (void)setRunning:(BOOL)running {
    _countLabel.hidden = !running;
    _currentLabel.hidden = !running;
    _bar.hidden = !running;
    _progressButtons.hidden = !running;
    _summaryLabel.hidden = running;
    _listScroll.hidden = running || _problems.count == 0;
    _endButtons.hidden = running;
    [self fitPanelKeepingTop];
}

- (void)refreshProgress {
    _destinationLabel.stringValue = _destination.length > 0
        ? [NSString stringWithFormat:@"To: %@", _destination]
        : @"Waiting to start";
    NSUInteger current = MIN(_done + 1, MAX(_total, (NSUInteger)1));
    _countLabel.stringValue = _cancelling
        ? @"Cancelling..."
        : [NSString stringWithFormat:@"Track %lu of %lu", (unsigned long)current, (unsigned long)_total];
    _bar.maxValue = MAX((double)_total, 1.0);
    _bar.doubleValue = (double)_done;
}

- (void)showEndState {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:[NSString stringWithFormat:@"%lu saved", (unsigned long)_saved]];
    [parts addObject:[NSString stringWithFormat:@"%lu skipped", (unsigned long)_skipped]];
    [parts addObject:[NSString stringWithFormat:@"%lu failed", (unsigned long)_failed]];
    if (_cancelled > 0) [parts addObject:[NSString stringWithFormat:@"%lu cancelled", (unsigned long)_cancelled]];
    _summaryLabel.stringValue = [NSString stringWithFormat:@"Done: %@", [parts componentsJoinedByString:@", "]];
    _destinationLabel.stringValue = _destination.length > 0
        ? [NSString stringWithFormat:@"To: %@", _destination]
        : @"Nothing was saved";
    _listView.string = [_problems componentsJoinedByString:@"\n"];
    _finderButton.enabled = _destination.length > 0;
    [self setRunning:NO];
}

- (void)resetSession {
    _total = _done = _saved = _skipped = _failed = _cancelled = 0;
    [_problems removeAllObjects];
    _destination = nil;
    _cancelling = NO;
    _closedByUser = NO;
    _cancelButton.enabled = YES;
}

#pragma mark - Actions

- (void)cancelClicked:(id)sender {
    _cancelling = YES;
    _cancelButton.enabled = NO;
    [[JLTidalLibrarySaver shared] cancelAll];
    [self refreshProgress];
}

- (void)showInFinder:(id)sender {
    if (_destination.length == 0) return;
    [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:_destination isDirectory:YES]];
}

- (void)closeClicked:(id)sender {
    [_panel orderOut:nil];
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
    if (_pendingBatches > 0) _closedByUser = YES;
    [_panel orderOut:nil];
    return NO;
}

#pragma mark - JLTidalSaverObserver

- (void)saverDidQueueBatch:(NSUInteger)batchID trackCount:(NSUInteger)count {
    [self buildPanel];
    // The end state of an earlier session is replaced by the new one.
    if (_pendingBatches == 0) [self resetSession];
    // A batch queued after a Cancel runs normally (the Cancel covered only
    // the batches before it), so Cancel is live again.
    _cancelling = NO;
    _cancelButton.enabled = YES;
    _pendingBatches++;
    _total += count;
    _closedByUser = NO;
    [self refreshProgress];
    [self setRunning:YES];
    [self showPanel];
}

- (void)saverDidStartBatch:(NSUInteger)batchID destination:(NSString *)destination {
    _destination = [destination copy];
    [self refreshProgress];
}

- (void)saverBatch:(NSUInteger)batchID didStartTrack:(NSUInteger)index name:(NSString *)name {
    _currentLabel.stringValue = name;
}

- (void)saverBatch:(NSUInteger)batchID
       didEndTrack:(NSUInteger)index
              name:(NSString *)name
           outcome:(JLTidalSaveOutcome)outcome
            reason:(NSString *)reason {
    _done++;
    switch (outcome) {
        case JLTidalSaveOutcomeSaved:
            _saved++;
            break;
        case JLTidalSaveOutcomeSkipped:
            _skipped++;
            [_problems addObject:[NSString stringWithFormat:@"Skipped: %@ (%@)", name, reason ?: @"skipped"]];
            break;
        case JLTidalSaveOutcomeFailed:
            _failed++;
            [_problems addObject:[NSString stringWithFormat:@"Failed: %@ (%@)", name, reason ?: @"failed"]];
            break;
        case JLTidalSaveOutcomeCancelled:
            _cancelled++;
            break;
    }
    [self refreshProgress];
}

- (void)saverDidEndBatch:(NSUInteger)batchID
             unprocessed:(NSUInteger)unprocessed
                 outcome:(JLTidalSaveOutcome)outcome
                  reason:(NSString *)reason {
    _done += unprocessed;
    if (unprocessed > 0) {
        if (outcome == JLTidalSaveOutcomeFailed) {
            _failed += unprocessed;
            [_problems addObject:[NSString stringWithFormat:@"Failed: %lu track(s) (%@)",
                                  (unsigned long)unprocessed, reason ?: @"failed"]];
        } else {
            _cancelled += unprocessed;
        }
    }
    if (_pendingBatches > 0) _pendingBatches--;
    if (_pendingBatches > 0) {
        [self refreshProgress];
        return;
    }
    [self showEndState];
    if (!_closedByUser) [self showPanel];
}

@end
