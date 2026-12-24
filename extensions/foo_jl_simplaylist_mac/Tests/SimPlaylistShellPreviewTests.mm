//
//  SimPlaylistShellPreviewTests.mm
//  foo_simplaylist_mac
//
//  Try JL Shell's drawing of JL Shell's default layout (UI/SimPlaylistShellPreview.h, P16), offscreen with no window.
//  The card's button: no title, no border, its tooltip and accessibility label, its action its own toggle, which with no
//  window shows nothing; its popover made once, transient, holding the labelled drawing 600 x 375 and under it the
//  caption, whole, R2's line when a panel is dashed and the layout alone when none is; closing a popover that doesn't
//  show does nothing. The enlarged drawing's accessibility description names the panels. Drawn small (the button, 176 x
//  110) and large (labelled, 600 x 375), light and dark, with every panel installed and with none of the three: a
//  dashed panel's inside is the window's canvas and an installed one's isn't, the seekbar's middle row is even when it is
//  dashed and broken by the waveform's bars when it isn't, dark's canvas darker than light's, the labelled drawing
//  differs from the unlabelled one in the playlist's middle, and a pressed button draws darker. The renders go to the
//  test build folder as PNGs, for eyes only (no pixel goldens: system fonts and the accent colour vary). Run by
//  Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistShellPreview.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistShellPreview.h"
#include "simplaylist/PrefsText.h"
#include "simplaylist/ShellPreviewLayout.h"
#include "../src/Core/CoreNames.h"
#import "TestHarness.h"

#include <cmath>
#include <string>

namespace sp = simplaylist::shell_preview;
namespace prefs_text = simplaylist::prefs_text;

namespace {

std::string g_outDir = ".";

NSString *ns(const char *text) {
    return [NSString stringWithUTF8String:text] ?: @"";
}

// The view drawn as a window would show it, on the window's background, under an appearance.
NSBitmapImageRep *render(NSView *view, NSAppearanceName name) {
    view.appearance = [NSAppearance appearanceNamed:name];
    const NSRect bounds = view.bounds;
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:bounds];
    NSGraphicsContext *context = rep ? [NSGraphicsContext graphicsContextWithBitmapImageRep:rep] : nil;
    if (!context) return nil;
    [view.appearance performAsCurrentDrawingAppearance:^{
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = context;
        [[NSColor windowBackgroundColor] setFill];
        NSRectFill(bounds);
        [NSGraphicsContext restoreGraphicsState];
        [view displayRectIgnoringOpacity:bounds inContext:context];
    }];
    return rep;
}

bool writePNG(NSBitmapImageRep *rep, const std::string &name) {
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    const std::string path = g_outDir + "/" + name;
    return png.length > 0 && [png writeToFile:@(path.c_str()) atomically:YES];
}

struct RGB {
    double r = 0, g = 0, b = 0;
};

// The pixel at a point of the view's flipped coordinates (the bitmap's rows run from the top too).
RGB pixel(NSBitmapImageRep *rep, CGFloat viewWidth, double x, double y) {
    const double scale = (double)rep.pixelsWide / viewWidth;
    NSColor *color = [[rep colorAtX:(NSInteger)std::floor(x * scale) y:(NSInteger)std::floor(y * scale)]
        colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return {color.redComponent, color.greenComponent, color.blueComponent};
}

double distance(const RGB &a, const RGB &b) {
    return std::fabs(a.r - b.r) + std::fabs(a.g - b.g) + std::fabs(a.b - b.b);
}

double luminance(const RGB &c) {
    return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;
}

// How often the colour changes along the seekbar's middle row, a few points in from its ends.
int changesAcrossSeekbar(NSBitmapImageRep *rep, CGFloat viewWidth, const sp::Layout &l) {
    int changes = 0;
    RGB last = pixel(rep, viewWidth, l.seekbar.x + 4, l.seekbar.midY());
    for (double x = l.seekbar.x + 4.25; x < l.seekbar.maxX() - 4; x += 0.25) {
        const RGB here = pixel(rep, viewWidth, x, l.seekbar.midY());
        if (distance(here, last) > 0.06) changes++;
        last = here;
    }
    return changes;
}

const sp::Installed kAll{true, true, true};
const sp::Installed kNone{false, false, false};

void checkButton() {
    g_context = "the card's button";
    SimPlaylistShellPreviewButton *button =
        [[SimPlaylistShellPreviewButton alloc] initWithFrame:NSMakeRect(0, 0, 176, 110) installed:kNone];
    CHECK(button.title.length == 0 && !button.bordered && button.isFlipped, "no title, no border, flipped");
    CHECK(button.installed == kNone, "what it was given");
    CHECK([button.toolTip isEqualToString:ns(prefs_text::kShellPreviewTooltip)] &&
              [button.accessibilityLabel isEqualToString:@"JL Shell's default layout. Click to enlarge."],
          "its tooltip and accessibility label");
    CHECK(button.target == button && button.action == @selector(togglePopover:), "its action its own toggle");
    CHECK([NSApp sendAction:button.action to:button.target from:button] && !button.popover.shown,
          "a click with no window shows nothing");
    [button closePopover];
    CHECK(!button.popover.shown, "closing a popover that doesn't show does nothing");

    g_context = "its popover";
    NSPopover *popover = button.popover;
    CHECK(popover == button.popover, "made once");
    CHECK(popover.behavior == NSPopoverBehaviorTransient, "transient");
    NSView *content = popover.contentViewController.view;
    SimPlaylistShellPreviewView *drawing = nil;
    NSTextField *caption = nil;
    for (NSView *sub in content.subviews) {
        if ([sub isKindOfClass:[SimPlaylistShellPreviewView class]]) drawing = (SimPlaylistShellPreviewView *)sub;
        if ([sub isKindOfClass:[NSTextField class]]) caption = (NSTextField *)sub;
    }
    CHECK(drawing != nil && caption != nil && content.subviews.count == 2, "the drawing and the caption");
    const CGFloat inset = SimPlaylistShellPreviewInset;
    CHECK(NSEqualSizes(drawing.frame.size, NSMakeSize(600, 375)) && drawing.labelled && drawing.installed == kNone,
          "the drawing 600 x 375, labelled, marking the same panels");
    CHECK(NSMinX(drawing.frame) == inset && NSMinX(caption.frame) == inset && NSWidth(caption.frame) == 600 &&
              NSMinY(caption.frame) == inset && NSMinY(drawing.frame) > NSMaxY(caption.frame) &&
              NSMaxY(drawing.frame) + inset == NSHeight(content.frame) && NSWidth(content.frame) == 600 + 2 * inset,
          "the caption under it, both inset 14");
    CHECK([caption.stringValue isEqualToString:@"JL Shell's default layout. Dashed panels belong to components that "
                                               @"aren't installed; the shell leaves them out."],
          "R2's line while panels are dashed");
    const CGFloat whole = [caption.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(caption.frame), 10000)].height;
    CHECK(whole <= NSHeight(caption.frame) + 0.5, "shown whole");
    CHECK([drawing.accessibilityLabel isEqualToString:ns(sp::description(kNone).c_str())] &&
              [drawing.accessibilityLabel containsString:@"Playlist Organizer (not installed)"] &&
              drawing.isAccessibilityElement && [drawing.accessibilityRole isEqualToString:NSAccessibilityImageRole],
          "the drawing described, panel by panel");

    SimPlaylistShellPreviewButton *installed =
        [[SimPlaylistShellPreviewButton alloc] initWithFrame:NSMakeRect(0, 0, 176, 110) installed:kAll];
    NSTextField *plain = nil;
    for (NSView *sub in installed.popover.contentViewController.view.subviews) {
        if ([sub isKindOfClass:[NSTextField class]]) plain = (NSTextField *)sub;
    }
    CHECK([plain.stringValue isEqualToString:@"JL Shell's default layout."], "the layout alone when nothing is dashed");
}

// The renders, and what they must show.
void checkRenders() {
    struct Shown {
        sp::Installed installed;
        const char *name;
    };
    const Shown cases[] = {{kAll, "installed"}, {kNone, "missing"}};
    RGB canvas[2] = {};  // light, dark
    for (const char *size : {"small", "large"}) {
        const bool large = std::string(size) == "large";
        const NSRect frame = large ? NSMakeRect(0, 0, 600, 375) : NSMakeRect(0, 0, 176, 110);
        const sp::Layout l = sp::shellPreviewLayout(NSWidth(frame), NSHeight(frame));
        for (int a = 0; a < 2; a++) {
            NSAppearanceName appearance = a == 0 ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua;
            for (const Shown &shown : cases) {
                g_context = std::string("rendered ") + size + (a == 0 ? ", light, " : ", dark, ") + shown.name;
                NSView *view = large ? (NSView *)[[SimPlaylistShellPreviewView alloc] initWithFrame:frame
                                                                                         installed:shown.installed
                                                                                          labelled:YES]
                                     : (NSView *)[[SimPlaylistShellPreviewButton alloc] initWithFrame:frame
                                                                                            installed:shown.installed];
                NSBitmapImageRep *rep = render(view, appearance);
                CHECK(rep != nil, "rendered");
                if (!rep) continue;
                const std::string file = std::string("shell-preview-") + size + (a == 0 ? "-light-" : "-dark-") +
                                         shown.name + ".png";
                CHECK(writePNG(rep, file), "written for eyes");

                const RGB here = pixel(rep, NSWidth(frame), NSWidth(frame) * 0.6, l.titlebar.midY());
                canvas[a] = here;
                const double margin = std::max(4.0, l.sidebar.height * 0.06);
                const RGB sidebar = pixel(rep, NSWidth(frame), l.sidebar.midX(), l.sidebar.maxY() - margin);
                const RGB inspector = pixel(rep, NSWidth(frame), l.inspector.midX(), l.inspector.maxY() - margin);
                const bool dashed = !shown.installed.sidebar;
                CHECK((distance(sidebar, here) < 0.02) == dashed, "the sidebar's inside the canvas only when dashed");
                CHECK((distance(inspector, here) < 0.02) == dashed, "the inspector's the same");
                if (!large) {
                    const int changes = changesAcrossSeekbar(rep, NSWidth(frame), l);
                    CHECK(dashed ? changes == 0 : changes > 10, "the seekbar's middle row: even when dashed, waves otherwise");
                }
            }
        }
    }
    g_context = "light and dark";
    CHECK(luminance(canvas[0]) > luminance(canvas[1]) + 0.3, "dark's canvas darker than light's");

    g_context = "labelled";
    {
        const NSRect frame = NSMakeRect(0, 0, 600, 375);
        const sp::Layout l = sp::shellPreviewLayout(600, 375);
        SimPlaylistShellPreviewView *labelled = [[SimPlaylistShellPreviewView alloc] initWithFrame:frame installed:kAll labelled:YES];
        SimPlaylistShellPreviewView *bare = [[SimPlaylistShellPreviewView alloc] initWithFrame:frame installed:kAll labelled:NO];
        NSBitmapImageRep *a = render(labelled, NSAppearanceNameAqua), *b = render(bare, NSAppearanceNameAqua);
        int differ = 0;
        for (double y = l.body.midY() - 12; y < l.body.midY() + 12; y += 1) {
            for (double x = l.body.midX() - 40; x < l.body.midX() + 40; x += 1) {
                if (distance(pixel(a, 600, x, y), pixel(b, 600, x, y)) > 0.3) differ++;
            }
        }
        CHECK(differ > 50, "the names drawn in the playlist's middle");
        CHECK(bare.accessibilityLabel.length > 0 && [bare.accessibilityLabel isEqualToString:ns(prefs_text::kShellPreviewCaption)],
              "unlabelled, described as the layout");
        CHECK(writePNG(b, "shell-preview-large-light-unlabelled.png"), "written for eyes");
    }

    g_context = "pressed";
    {
        SimPlaylistShellPreviewButton *button =
            [[SimPlaylistShellPreviewButton alloc] initWithFrame:NSMakeRect(0, 0, 176, 110) installed:kAll];
        const sp::Layout l = sp::shellPreviewLayout(176, 110);
        const RGB before = pixel(render(button, NSAppearanceNameAqua), 176, 105, l.titlebar.midY());
        button.cell.highlighted = YES;
        const RGB after = pixel(render(button, NSAppearanceNameAqua), 176, 105, l.titlebar.midY());
        CHECK(luminance(after) < luminance(before) - 0.02, "a pressed button draws darker");
    }
}

}  // namespace

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        if (argc > 0) {
            const std::string self = argv[0];
            const size_t slash = self.rfind('/');
            if (slash != std::string::npos) g_outDir = self.substr(0, slash);
        }
        checkButton();
        checkRenders();
        printf("    renders in %s/shell-preview-*.png\n", g_outDir.c_str());
    }
    TEST_MAIN_END();
}
