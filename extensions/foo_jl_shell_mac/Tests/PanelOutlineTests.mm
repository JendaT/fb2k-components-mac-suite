//
//  PanelOutlineTests.mm
//  foo_jl_shell
//
//  The two shape layers of a notched panel, compared segment by segment
//  with core/shell/tests/fixtures/outlines.txt.
//
//  With SHELL_TRACES set to a folder, outlines.txt is written there.
//

#import "../src/UI/JLShellPanel.h"

#import <QuartzCore/QuartzCore.h>

#include "../../../core/shell/tests/OutlineCases.h"

#include <cstdlib>

using namespace jl;
using shelltest::OutlineCase;

@interface ShellTestScaleWindow : NSWindow
@property (nonatomic) CGFloat scale;
@end
@implementation ShellTestScaleWindow
- (CGFloat)backingScaleFactor { return self.scale > 0 ? self.scale : super.backingScaleFactor; }
@end

@interface ShellTestFlippedPanel : JLShellPanelView
@end
@implementation ShellTestFlippedPanel
- (BOOL)isFlipped { return YES; }
@end

namespace {

std::vector<OutlineCase> cases() {
    return shelltest::outlineCases(JL_FIXTURES "/../../../../core/shell/tests/fixtures/outlines.txt");
}

Path segments(CGPathRef path) {
    __block Path out;
    if (!path) return out;
    CGPathApplyWithBlock(path, ^(const CGPathElement* e) {
        const auto at = [&](int i) { return jl::Point{e->points[i].x, e->points[i].y}; };
        using enum PathSegment::Kind;
        switch (e->type) {
            case kCGPathElementMoveToPoint: out.push_back({Move, at(0), {}, {}}); break;
            case kCGPathElementAddLineToPoint: out.push_back({Line, at(0), {}, {}}); break;
            case kCGPathElementAddCurveToPoint: out.push_back({Cubic, at(0), at(1), at(2)}); break;
            case kCGPathElementCloseSubpath: out.push_back({Close, {}, {}, {}}); break;
            default: CHECK(false);
        }
    });
    return out;
}

/// A panel as the case says, drawn, and its shape layers: the fill, then the hairline.
struct Drawn {
    JLShellPanelView* panel;
    CAShapeLayer *fill = nil, *hairline = nil;

    Drawn(const OutlineCase& c, Class kind) {
        ShellTestScaleWindow* window = [[ShellTestScaleWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                                              styleMask:NSWindowStyleMaskBorderless
                                                                                backing:NSBackingStoreBuffered
                                                                                  defer:YES];
        window.releasedWhenClosed = NO;
        window.scale = c.scale;
        panel = [(JLShellPanelView*)[kind alloc] initWithFrame:NSMakeRect(0, 0, c.size.w, c.size.h)];
        [window.contentView addSubview:panel];
        shell::EffectiveLook look;
        look.radius = c.radius;
        panel.look = look;
        [panel setLeadingNotch:NSMakeSize(c.leading.width, c.leading.depth)
                 trailingNotch:NSMakeSize(c.trailing.width, c.trailing.depth)];
        [panel updateLayer];
        takeLayers();
        [panel removeFromSuperview];
    }
    void takeLayers() {
        fill = hairline = nil;
        for (CALayer* layer in panel.layer.sublayers) {
            if (![layer isKindOfClass:CAShapeLayer.class]) continue;
            (layer.zPosition < 0 ? fill : hairline) = (CAShapeLayer*)layer;
        }
    }
};

}  // namespace

TEST(everyRecordedPanel) {
    std::string trace;
    const std::vector<OutlineCase> all = cases();
    CHECK_EQ(all.size(), 12);
    for (const OutlineCase& c : all) {
        @autoreleasepool {
            const Drawn drawn(c, JLShellPanelView.class);
            CHECK(drawn.fill && drawn.hairline);
            const Path fill = segments(drawn.fill.path), hairline = segments(drawn.hairline.path);
            shelltest::checkPath(fill, c.fill, c.text + ", fill");
            shelltest::checkPath(hairline, c.hairline, c.text + ", hairline");
            CHECK_EQ(drawn.hairline.lineWidth, 1 / c.scale);
            CHECK(drawn.hairline.fillColor == nil);
            trace += c.text + "\nfill\n" + shelltest::pathText(fill) + "hairline\n" + shelltest::pathText(hairline);
        }
    }
    if (const char* folder = std::getenv("SHELL_TRACES")) std::ofstream(std::string(folder) + "/outlines.txt", std::ios::binary) << trace;
}

TEST(aFlippedPanelHasThemFromTheTop) {
    for (const OutlineCase& c : cases()) {
        @autoreleasepool {
            const Drawn drawn(c, ShellTestFlippedPanel.class);
            shelltest::checkPath(segments(drawn.fill.path), shelltest::mirrored(c.fill, c.size.h), c.text + ", flipped fill");
            shelltest::checkPath(segments(drawn.hairline.path), shelltest::mirrored(c.hairline, c.size.h), c.text + ", flipped hairline");
        }
    }
}

TEST(theShapesFollowTheSizeAndGoWithTheNotch) {
    const std::vector<OutlineCase> all = cases();
    @autoreleasepool {
        Drawn drawn(all[0], JLShellPanelView.class);
        CHECK_EQ(drawn.panel.layer.borderWidth, 0.0);
        CHECK(drawn.panel.layer.backgroundColor == nil);
        [drawn.panel setFrameSize:NSMakeSize(500, 280)];
        [drawn.panel updateLayer];
        CHECK(CGRectEqualToRect(CGPathGetBoundingBox(drawn.fill.path), CGRectMake(0, 0, 500, 280)));
        [drawn.panel setLeadingNotch:NSZeroSize trailingNotch:NSZeroSize];
        [drawn.panel updateLayer];
        drawn.takeLayers();
        CHECK(!drawn.fill && !drawn.hairline);
        CHECK_EQ(drawn.panel.layer.borderWidth, 0.5);
        CHECK(drawn.panel.layer.backgroundColor != nil);
    }
}
