//
//  SimPlaylistHeaderBar.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistHeaderBar.h"

#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/mac/Services.h"
#include "simplaylist/HeaderBarModel.h"
#include "../Core/CoreNames.h"

using jl::cg, jl::ns;

static const CGFloat kChevronPointSize = 8;

// chevron.up or chevron.down at kChevronPointSize, a template image: tinted at draw time, so an appearance change needs no
// rebuild. Nil if the system has no such symbol.
NSImage *SimPlaylistSortChevron(BOOL descending) {
    static NSImage *made[2];
    NSImage *__strong &image = made[descending ? 1 : 0];
    if (!image) {
        NSImage *symbol = [NSImage imageWithSystemSymbolName:(descending ? @"chevron.down" : @"chevron.up")
                                    accessibilityDescription:(descending ? @"Sorted descending" : @"Sorted ascending")];
        NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:kChevronPointSize
                                                                                             weight:NSFontWeightSemibold];
        image = [symbol imageWithSymbolConfiguration:config];
    }
    return image;
}

namespace {

void drawDivider(NSRect divider) {
    [fb2k_ui::headerDividerColor() setFill];
    NSRectFillUsingOperation(divider, NSCompositingOperationSourceOver);
}

void drawChevron(BOOL descending, NSRect target) {
    NSImage *chevron = SimPlaylistSortChevron(descending);
    // The symbol's own pixels as a mask for the colour: what a template image draws as.
    NSImage *tinted = [NSImage imageWithSize:target.size
                                     flipped:NO
                              drawingHandler:^BOOL(NSRect bounds) {
                                  [chevron drawInRect:bounds];
                                  [[NSColor secondaryLabelColor] set];
                                  NSRectFillUsingOperation(bounds, NSCompositingOperationSourceAtop);
                                  return YES;
                              }];
    [tinted drawInRect:target fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0
        respectFlipped:YES hints:nil];
}

// One set for each header size, for good: a draw asks once per column, on a live resize too. The colour is dynamic.
NSDictionary *cellAttributes(fb2k_ui::SizeVariant size) {
    static NSMutableDictionary<NSNumber *, NSDictionary *> *made = [NSMutableDictionary dictionary];
    NSDictionary *attrs = made[@((int)size)];
    if (!attrs) {
        NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
        style.lineBreakMode = NSLineBreakByTruncatingTail;
        attrs = @{NSFontAttributeName: fb2k_ui::headerFont(size), NSForegroundColorAttributeName: fb2k_ui::headerTextColor(),
                  NSParagraphStyleAttributeName: style};
        made[@((int)size)] = attrs;
    }
    return attrs;
}

void drawCell(const HeaderCell &cell, fb2k_ui::SizeVariant size) {
    if (cell.highlighted) {
        [[fb2k_ui::textColor() colorWithAlphaComponent:0.06] setFill];
        NSRectFillUsingOperation(cg(cell.box), NSCompositingOperationSourceOver);
    }
    if (cell.chevron) drawChevron(cell.chevronDown, cg(*cell.chevron));
    if (!cell.title.empty()) [ns(cell.title) drawInRect:cg(cell.titleBox) withAttributes:cellAttributes(size)];
}

}  // namespace

void SimPlaylistDrawHeader(const HeaderPlan &plan, NSRect bounds, fb2k_ui::SizeVariant size, fb2k_ui::AccentMode accent,
                           BOOL glass, BOOL finish) {
    // Background - use glass-aware colors (returns nil for full transparency, semi-opaque for accessibility)
    NSColor *bgColor = glass
        ? fb2k_ui::headerBackgroundColorForGlass(accent)
        : fb2k_ui::headerBackgroundColor(accent);
    if (bgColor) {
        [bgColor setFill];
        NSRectFill(bounds);
    }

    // Top highlight line (subtle lighter edge like native headers)
    NSColor *highlight = glass
        ? fb2k_ui::headerTopHighlightColorForGlass(accent)
        : fb2k_ui::headerTopHighlightColor(accent);
    if (highlight) {
        [highlight setFill];
        NSRectFillUsingOperation(NSMakeRect(0, 0, NSWidth(bounds), 1), NSCompositingOperationSourceOver);
    }

    if (finish) {
        static NSGradient *shine;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            shine = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithWhite:1 alpha:0.09]
                                                 endingColor:[NSColor colorWithWhite:1 alpha:0]];
        });
        [shine drawInRect:bounds angle:90];
    }

    if (plan.groupDivider) drawDivider(cg(*plan.groupDivider));
    // Column by column: at a width that isn't whole a cell's fill meets the divider before it.
    auto cell = plan.cells.begin();
    int column = plan.firstDivider;
    for (const jl::Rect &divider : plan.dividers) {
        if (cell != plan.cells.end() && cell->column == column) drawCell(*cell++, size);
        drawDivider(cg(divider));
        column++;
    }

    // Drop indicator during drag
    if (plan.dropMark) {
        [fb2k_ui::focusRingColor() setFill];
        NSRectFill(cg(*plan.dropMark));
    }
    if (plan.dragged) {
        [[fb2k_ui::headerBackgroundColor(accent) colorWithAlphaComponent:plan.draggedAlpha] setFill];
        NSRectFill(cg(plan.dragged->box));
        drawCell(*plan.dragged, size);
        [fb2k_ui::focusRingColor() setStroke];
        [[NSBezierPath bezierPathWithRect:cg(plan.draggedBorder)] stroke];
    }

    // Bottom border (darker separator line)
    [fb2k_ui::headerBottomBorderColor() setFill];
    NSRectFillUsingOperation(cg(plan.bottomLine), NSCompositingOperationSourceOver);
}
