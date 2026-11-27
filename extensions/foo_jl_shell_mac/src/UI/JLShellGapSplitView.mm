//
//  JLShellGapSplitView.mm
//  foo_jl_shell
//

#import "JLShellGapSplitView.h"
#import "JLShellMenu.h"

#include "../Core/ShellGeometry.h"

@implementation JLShellGapSplitView

- (CGFloat)dividerThickness {
    return jlshell::kGap;
}

- (void)drawDividerInRect:(NSRect)rect {
    // A gap: whatever is behind the shell shows through.
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
    return JLShellMenuFor(self) ?: [super menuForEvent:event];
}

@end

@implementation JLShellGapSplitViewController

- (instancetype)initWithVertical:(BOOL)vertical {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        JLShellGapSplitView* splitView = [[JLShellGapSplitView alloc] initWithFrame:NSZeroRect];
        splitView.vertical = vertical;
        self.splitView = splitView;  // before the view loads
    }
    return self;
}

/// True when `index` names a divider that exists: one between two items.
- (BOOL)hasDividerAtIndex:(NSInteger)index {
    return index >= 0 && index + 1 < (NSInteger)self.splitViewItems.count;
}

- (BOOL)splitView:(NSSplitView*)splitView shouldHideDividerAtIndex:(NSInteger)dividerIndex {
    if (![self hasDividerAtIndex:dividerIndex]) return YES;
    // Called as the header requires; its answer for a split view it didn't
    // create never hides an edge divider (see the header), so it isn't used.
    (void)[super splitView:splitView shouldHideDividerAtIndex:dividerIndex];
    NSArray<NSSplitViewItem*>* items = self.splitViewItems;
    return items[(NSUInteger)dividerIndex].collapsed || items[(NSUInteger)dividerIndex + 1].collapsed;
}

- (NSRect)splitView:(NSSplitView*)splitView
         effectiveRect:(NSRect)proposedEffectiveRect
          forDrawnRect:(NSRect)drawnRect
      ofDividerAtIndex:(NSInteger)dividerIndex {
    if (![self hasDividerAtIndex:dividerIndex]) return NSZeroRect;
    return [super splitView:splitView effectiveRect:proposedEffectiveRect forDrawnRect:drawnRect ofDividerAtIndex:dividerIndex];
}

- (NSRect)splitView:(NSSplitView*)splitView additionalEffectiveRectOfDividerAtIndex:(NSInteger)dividerIndex {
    if (![self hasDividerAtIndex:dividerIndex]) return NSZeroRect;
    return [super splitView:splitView additionalEffectiveRectOfDividerAtIndex:dividerIndex];
}

@end
