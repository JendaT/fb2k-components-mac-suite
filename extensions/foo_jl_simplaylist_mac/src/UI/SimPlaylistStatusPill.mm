//
//  SimPlaylistStatusPill.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistStatusPill.h.
//

#import "SimPlaylistStatusPill.h"

#import "../../../../shared/UIStyles.h"
#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/mac/Services.h"

using jl::cg, jl::ns;
using simplaylist::status::PillPlan;
using simplaylist::status::Tint;

namespace {

NSParagraphStyle *truncatingStyle() {
    static NSParagraphStyle *style = [] {
        NSMutableParagraphStyle *s = [[NSMutableParagraphStyle alloc] init];
        s.lineBreakMode = NSLineBreakByTruncatingTail;
        return (NSParagraphStyle *)[s copy];
    }();
    return style;
}

}  // namespace

NSColor *SimPlaylistStatusColor(Tint tint) {
    switch (tint) {
        case Tint::Text: return fb2k_ui::textColor();
        case Tint::SecondaryText: return fb2k_ui::secondaryTextColor();
        case Tint::Accent: return fb2k_ui::accentColor();
        case Tint::Good: return [NSColor systemGreenColor];
        case Tint::Bad: return [NSColor systemRedColor];
    }
    return fb2k_ui::textColor();
}

void SimPlaylistStatusDrawBar(const simplaylist::status::BarPiece &bar) {
    [fb2k_ui::separatorColor() setFill];
    [[NSBezierPath bezierPathWithRect:cg(bar.track)] fill];
    if (bar.done.w <= 0) return;
    [SimPlaylistStatusColor(bar.tint) setFill];
    [[NSBezierPath bezierPathWithRect:cg(bar.done)] fill];
}

void SimPlaylistStatusDrawPill(const PillPlan &plan, NSRect bounds) {
    [[fb2k_ui::headerBackgroundColor(fb2k_ui::AccentMode::None) colorWithAlphaComponent:PillPlan::kFillAlpha] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:plan.radius yRadius:plan.radius] fill];
    NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:cg(plan.border)
                                                           xRadius:plan.borderRadius
                                                           yRadius:plan.borderRadius];
    border.lineWidth = 1;
    [fb2k_ui::separatorColor() setStroke];
    [border stroke];

    if (plan.glyph) {
        [ns(plan.glyph->text) drawAtPoint:cg(plan.glyph->box).origin
                           withAttributes:@{
                               NSFontAttributeName: jl::font(plan.glyph->font),
                               NSForegroundColorAttributeName: SimPlaylistStatusColor(plan.glyph->tint),
                           }];
    }
    if (plan.text) {
        [ns(plan.text->text) drawInRect:cg(plan.text->box)
                         withAttributes:@{
                             NSFontAttributeName: jl::font(plan.text->font),
                             NSForegroundColorAttributeName: SimPlaylistStatusColor(plan.text->tint),
                             NSParagraphStyleAttributeName: truncatingStyle(),
                         }];
    }
    if (plan.bar) SimPlaylistStatusDrawBar(*plan.bar);
}
