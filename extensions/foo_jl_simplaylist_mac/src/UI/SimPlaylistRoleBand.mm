//
//  SimPlaylistRoleBand.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistRoleBand.h.
//

#import "SimPlaylistRoleBand.h"
#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/mac/Services.h"
#include "simplaylist/RoleBandPlan.h"

using jl::cg;

// The column header's background, its top highlight and its bottom line, then the text from the left, up to the button.
void SimPlaylistDrawBand(const jl::simplaylist::RoleBandPlan &plan, NSRect bounds, fb2k_ui::AccentMode accent, BOOL glass) {
    NSColor *background = glass ? fb2k_ui::headerBackgroundColorForGlass(accent) : fb2k_ui::headerBackgroundColor(accent);
    if (background) {
        [background setFill];
        NSRectFill(bounds);
    }
    NSColor *highlight = glass ? fb2k_ui::headerTopHighlightColorForGlass(accent) : fb2k_ui::headerTopHighlightColor(accent);
    if (highlight) {
        [highlight setFill];
        NSRectFill(NSMakeRect(0, 0, NSWidth(bounds), 1));
    }
    [fb2k_ui::headerBottomBorderColor() setFill];
    NSRectFill(cg(plan.bottomLine));

    if (plan.text.empty()) return;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    [jl::ns(plan.text) drawInRect:cg(plan.textBox)
                   withAttributes:@{
                       NSFontAttributeName: jl::font(plan.font),
                       NSForegroundColorAttributeName: fb2k_ui::textColor(),
                       NSParagraphStyleAttributeName: style,
                   }];
}
