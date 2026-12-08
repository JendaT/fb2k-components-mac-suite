//
//  SimPlaylistShellSetConfirmViewTests.mm
//  foo_simplaylist_mac
//
//  Try JL Shell's install confirmation (UI/SimPlaylistShellSetConfirmView.h, P17), offscreen with no window, from
//  Core/ShellDependencyRules.h's rows and note. The table: a row per member and three columns, each cell's text, the
//  version and size in monospaced digits with the size right-aligned, every cell's tooltip its row's detail (R7), a
//  skipped member's row spanning the version and size columns in secondary label colour. The width: the table's
//  fitting width, at least 340 and at most 420. The note: 10 pt under the table, each line at the view's width, the
//  wrapping lines at least as tall as their text needs at that width (R7), the folder line on one line cut in the middle
//  with the whole line as its tooltip, and the view as tall as its last line. Drawn light and dark, with an update row
//  and a skipped row and with the default three installs, alone and in an NSAlert laid out but never shown; the renders
//  go to the test build folder as PNGs, for eyes only (no pixel goldens: system fonts vary). Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistShellSetConfirmView.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/SimPlaylistShellSetConfirmView.h"
#include "../src/Core/ShellDependencyRules.h"
#import "TestHarness.h"

#include <cmath>
#include <string>
#include <vector>

using namespace simplaylist;

namespace {

std::string g_outDir = ".";
const std::string kFolder = "~/Library/foobar2000-v2/user-components";

NSString *ns(const std::string &text) {
    return [NSString stringWithUTF8String:text.c_str()] ?: @"";
}

ShellSetOffer offer(size_t member, bool found, const std::string &version, uint64_t size,
                    const std::string &installed = std::string()) {
    ShellSetOffer o;
    o.member = member;
    o.found = found;
    o.version = version;
    o.tag = std::string(kShellSet[member].tagPrefix) + version;
    o.size = size;
    o.installed = installed;
    return o;
}

// An update, a new install and a member whose release wasn't found; and the default three installs.
const std::vector<ShellSetOffer> kMixed = {offer(0, true, "0.2.0", 838861), offer(1, true, "1.2.0", 880000, "1.0.1"),
                                           offer(2, false, "", 0)};
const std::vector<ShellSetOffer> kDefault = {offer(0, true, "0.2.0", 838861), offer(1, true, "1.2.0", 880000),
                                             offer(2, true, "0.2.0", 1677722)};

size_t foundCount(const std::vector<ShellSetOffer> &offers) {
    size_t n = 0;
    for (const ShellSetOffer &o : offers) n += o.found ? 1 : 0;
    return n;
}

SimPlaylistShellSetConfirmView *viewFor(const std::vector<ShellSetOffer> &offers, const std::string &folder = kFolder) {
    return [SimPlaylistShellSetConfirmView viewWithRows:shellSetConfirmRows(offers)
                                                   note:shellSetConfirmNote(foundCount(offers), kShellRepository, folder)];
}

NSTextField *fieldAt(NSGridView *grid, NSInteger column, NSInteger row) {
    NSView *view = [grid cellAtColumnIndex:column rowIndex:row].contentView;
    return [view isKindOfClass:[NSTextField class]] ? (NSTextField *)view : nil;
}

// A text field's text in the view's coordinates: its alignment rect, which its frame overhangs by its insets.
NSRect textRect(NSView *field, NSView *view) {
    return [field.superview convertRect:[field alignmentRectForFrame:field.frame] toView:view];
}

NSString *withoutJoiners(NSString *text) {
    return [text stringByReplacingOccurrencesOfString:@"\u2060" withString:@""];
}

// The lines `text` breaks into at `width` in the 11 pt system font.
NSArray<NSString *> *linesOf(NSString *text, CGFloat width) {
    NSTextStorage *storage =
        [[NSTextStorage alloc] initWithString:text attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:11]}];
    NSLayoutManager *layout = [[NSLayoutManager alloc] init];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(width, 1e6)];
    container.lineFragmentPadding = 0;
    [layout addTextContainer:container];
    [storage addLayoutManager:layout];
    [layout ensureLayoutForTextContainer:container];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [layout enumerateLineFragmentsForGlyphRange:NSMakeRange(0, layout.numberOfGlyphs)
                                     usingBlock:^(NSRect, NSRect, NSTextContainer *, NSRange glyphs, BOOL *) {
                                         const NSRange chars = [layout characterRangeForGlyphRange:glyphs actualGlyphRange:nil];
                                         [lines addObject:[text substringWithRange:chars]];
                                     }];
    return lines;
}

bool sameColor(NSColor *a, NSColor *b) {
    return a == b || [a isEqual:b];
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
    if (!rep) return false;
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    const std::string path = g_outDir + "/" + name;
    return png && [png writeToFile:ns(path) atomically:YES];
}

// Whether a render holds more than the background: some pixel far from its top-left corner's colour.
bool drawsSomething(NSBitmapImageRep *rep) {
    if (!rep) return false;
    NSColor *corner = [[rep colorAtX:0 y:0] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    for (NSInteger y = 0; y < rep.pixelsHigh; y += 2) {
        for (NSInteger x = 0; x < rep.pixelsWide; x += 2) {
            NSColor *c = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            const double d = std::fabs(c.redComponent - corner.redComponent) +
                             std::fabs(c.greenComponent - corner.greenComponent) +
                             std::fabs(c.blueComponent - corner.blueComponent);
            if (d > 0.6) return true;
        }
    }
    return false;
}

void checkTable() {
    g_context = "the table";
    SimPlaylistShellSetConfirmView *view = viewFor(kMixed);
    NSGridView *grid = view.grid;
    CHECK(grid != nil && grid.superview == view, "the grid is in the view");
    CHECK(grid.numberOfRows == 3 && grid.numberOfColumns == 3, "a row per member, three columns");
    const std::vector<ShellSetConfirmRow> rows = shellSetConfirmRows(kMixed);
    for (NSInteger r = 0; r < 3; r++) {
        NSTextField *name = fieldAt(grid, 0, r);
        CHECK(name && [name.stringValue isEqualToString:ns(rows[r].name)], "the name in the first column");
    }
    CHECK([fieldAt(grid, 1, 0).stringValue isEqualToString:@"0.2.0"] &&
              [fieldAt(grid, 2, 0).stringValue isEqualToString:@"0.8 MB"],
          "a new install: its version and size");
    CHECK([fieldAt(grid, 1, 1).stringValue isEqualToString:@"1.0.1 → 1.2.0"] &&
              [fieldAt(grid, 2, 1).stringValue isEqualToString:@"0.8 MB"],
          "an update: what it replaces, an arrow, the new version");
    CHECK(fieldAt(grid, 1, 0).font.pointSize == 13 && fieldAt(grid, 0, 0).font.pointSize == 13,
          "13 pt name and version");
    CHECK(fieldAt(grid, 2, 0).alignment == NSTextAlignmentRight &&
              [grid columnAtIndex:2].xPlacement == NSGridCellPlacementTrailing,
          "the size right-aligned");
    CHECK(sameColor(fieldAt(grid, 2, 0).textColor, [NSColor secondaryLabelColor]) &&
              sameColor(fieldAt(grid, 0, 0).textColor, [NSColor labelColor]),
          "the size secondary, the name in label colour");
    NSFont *digits = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    CHECK([fieldAt(grid, 1, 1).font isEqual:digits] && [fieldAt(grid, 2, 1).font isEqual:digits],
          "version and size in monospaced digits");
    CHECK(grid.columnSpacing == 16, "columns 16 pt apart");

    g_context = "the tooltips (R7)";
    for (NSInteger r = 0; r < 2; r++) {
        for (NSInteger c = 0; c < 3; c++) {
            CHECK([fieldAt(grid, c, r).toolTip isEqualToString:ns(rows[r].detail)], "every cell's tooltip is the detail");
        }
    }
    CHECK([fieldAt(grid, 0, 0).toolTip isEqualToString:@"foo_jl_shell.fb2k-component from release shell-v0.2.0"],
          "the asset and the release's tag");

    g_context = "a skipped member";
    NSGridCell *head = [grid cellAtColumnIndex:1 rowIndex:2];
    CHECK([grid cellAtColumnIndex:2 rowIndex:2] == head && [grid cellAtColumnIndex:2 rowIndex:1] != [grid cellAtColumnIndex:1 rowIndex:1],
          "spans the version and size columns (one merged cell), where a found member's row has two");
    CHECK([fieldAt(grid, 1, 2).stringValue isEqualToString:@"not found or not reachable; skipped"] &&
              sameColor(fieldAt(grid, 1, 2).textColor, [NSColor secondaryLabelColor]),
          "says it is skipped, in secondary label colour");
    CHECK(fieldAt(grid, 0, 2).toolTip == nil, "no tooltip: there is no release to name");
    CHECK(NSMaxX(textRect(fieldAt(grid, 1, 2), view)) <= NSWidth(view.frame) + 0.5, "the skipped text fits the view");
    CHECK(NSMinX(textRect(fieldAt(grid, 1, 0), view)) >= NSMaxX(textRect(fieldAt(grid, 0, 2), view)) + 15.5,
          "the version column starts 16 pt after the longest name");
    CHECK(std::fabs(NSMinX(textRect(fieldAt(grid, 0, 0), view))) < 0.5 &&
              std::fabs(NSMaxX(textRect(fieldAt(grid, 2, 0), view)) - NSWidth(grid.frame)) < 0.5,
          "the table's text from the view's left edge to the grid's right one");
}

void checkWidthAndNote() {
    g_context = "the width";
    SimPlaylistShellSetConfirmView *mixed = viewFor(kMixed);
    SimPlaylistShellSetConfirmView *plain = viewFor(kDefault);
    CHECK(NSWidth(mixed.frame) >= 340 && NSWidth(mixed.frame) <= 420, "between 340 and 420");
    CHECK(NSWidth(plain.frame) == 340, "a narrow table: 340");
    CHECK(std::fabs(NSWidth(mixed.grid.frame) - std::ceil(mixed.grid.fittingSize.width)) < 0.5 ||
              NSWidth(mixed.frame) == 340,
          "the table at its fitting width");
    std::vector<ShellSetConfirmRow> wide = shellSetConfirmRows(kDefault);
    wide[1].version = std::string(80, '8');
    SimPlaylistShellSetConfirmView *capped =
        [SimPlaylistShellSetConfirmView viewWithRows:wide note:shellSetConfirmNote(3, kShellRepository, kFolder)];
    CHECK(NSWidth(capped.frame) == 420 && NSWidth(capped.grid.frame) <= 420, "a wide table: 420 at most");

    g_context = "the note";
    for (SimPlaylistShellSetConfirmView *view : {mixed, plain, capped}) {
        const CGFloat width = NSWidth(view.frame);
        CHECK(NSMinY(view.sourceField.frame) >= NSMaxY(view.grid.frame) + 10 - 0.5, "10 pt under the table");
        CHECK(NSMinY(view.folderField.frame) >= NSMaxY(view.sourceField.frame) &&
                  NSMinY(view.restartField.frame) >= NSMaxY(view.folderField.frame),
              "where from, where to, the restart, in that order");
        for (NSTextField *field : @[ view.sourceField, view.folderField, view.restartField ]) {
            const NSRect text = textRect(field, view);
            CHECK(std::fabs(NSMinX(text)) < 0.5 && std::fabs(NSWidth(text) - width) < 0.5 && field.font.pointSize == 11 &&
                      sameColor(field.textColor, [NSColor secondaryLabelColor]),
                  "11 pt, secondary, its text at the view's width from its left edge, level with the table's");
            const CGFloat needed =
                [field.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(field.frame), CGFLOAT_MAX)].height;
            CHECK(NSHeight(field.frame) >= needed - 0.5, "as tall as its text needs at that width (R7)");
            CHECK(!field.selectable, "not selectable: no word joiner reaches the clipboard");
        }
        CHECK(view.sourceField.preferredMaxLayoutWidth == width, "the wrapping line measured at the final width (R7)");
        CHECK(NSHeight(view.sourceField.frame) > NSHeight(view.folderField.frame) * 1.5, "the source line wraps");
        CHECK(std::fabs(NSHeight(view.frame) - NSMaxY(view.restartField.frame)) < 1, "as tall as its last line");
    }
    CHECK([withoutJoiners(plain.sourceField.stringValue)
              isEqualToString:ns(shellSetConfirmNote(3, kShellRepository, kFolder).source)] &&
              [withoutJoiners(plain.restartField.stringValue)
                  isEqualToString:@"foobar2000 then needs a restart to load them."] &&
              [plain.folderField.stringValue isEqualToString:ns("Installs to " + kFolder + ".")],
          "the note's texts");

    g_context = "no break after a hyphen or a slash";
    CHECK([plain.sourceField.stringValue containsString:@"JendaT/\u2060fb2k-\u2060components-\u2060mac-\u2060suite"] &&
              [plain.sourceField.stringValue containsString:@"SHA-\u2060256"],
          "a word joiner after each hyphen and slash in the wrapping lines");
    for (const std::string &source : {shellSetConfirmNote(1, kShellRepository, kFolder).source,
                                      shellSetConfirmNote(3, kShellRepository, kFolder).source}) {
        NSString *plainText = ns(source);
        bool brokenBefore = false;
        for (CGFloat width = 200; width <= 420; width += 4) {
            for (NSString *line in linesOf(plainText, width)) {
                brokenBefore = brokenBefore || [line hasSuffix:@"-"] || [line hasSuffix:@"/"];
            }
            for (NSString *line in linesOf(SimPlaylistShellSetConfirmUnbroken(plainText), width)) {
                NSString *shown = withoutJoiners(line);
                CHECK(![shown hasSuffix:@"-"] && ![shown hasSuffix:@"/"], "no line ends at a hyphen or a slash");
            }
        }
        CHECK(brokenBefore, "control: without the joiners some width breaks there");
    }

    g_context = "the folder line (R7)";
    const std::string longFolder = "/Volumes/Some-Long-Volume-Name/Users/someone/Library/Application-Support/"
                                   "foobar2000-v2-portable-profile/user-components";
    SimPlaylistShellSetConfirmView *longPath = viewFor(kDefault, longFolder);
    NSTextField *folder = longPath.folderField;
    CHECK(folder.lineBreakMode == NSLineBreakByTruncatingMiddle && folder.usesSingleLineMode, "one line, cut in the middle");
    CHECK([folder.toolTip isEqualToString:ns("Installs to " + longFolder + ".")], "the whole line as its tooltip");
    CHECK(NSHeight(folder.frame) < 20, "a long path stays on one line");
}

void checkRenders() {
    g_context = "renders";
    struct Case {
        const std::vector<ShellSetOffer> *offers;
        const char *name;
    } cases[] = {{&kMixed, "update-skipped"}, {&kDefault, "default"}};
    const struct {
        NSAppearanceName appearance;
        const char *name;
    } looks[] = {{NSAppearanceNameAqua, "light"}, {NSAppearanceNameDarkAqua, "dark"}};
    for (const Case &c : cases) {
        for (const auto &look : looks) {
            SimPlaylistShellSetConfirmView *view = viewFor(*c.offers);
            NSBitmapImageRep *rep = render(view, look.appearance);
            CHECK(drawsSomething(rep), "the view draws its text");
            CHECK(writePNG(rep, std::string("shell-set-confirm-") + c.name + "-" + look.name + ".png"), "written for eyes");

            // The whole sheet as NSAlert lays it out, never shown.
            NSAlert *alert = [[NSAlert alloc] init];
            alert.window.appearance = [NSAppearance appearanceNamed:look.appearance];
            alert.messageText = ns(shellSetConfirmTitle(*c.offers));
            alert.informativeText = @"";
            alert.accessoryView = viewFor(*c.offers);
            [alert addButtonWithTitle:ns(shellSetConfirmButton(*c.offers))];
            [alert addButtonWithTitle:@"Cancel"];
            [alert layout];
            NSView *content = alert.window.contentView;
            CHECK(NSWidth(content.frame) >= NSWidth(alert.accessoryView.frame), "the alert holds the view");
            NSBitmapImageRep *sheet = render(content, look.appearance);
            CHECK(writePNG(sheet, std::string("shell-set-confirm-") + c.name + "-alert-" + look.name + ".png"),
                  "the alert written for eyes");
        }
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
        checkTable();
        checkWidthAndNote();
        checkRenders();
        printf("    renders in %s/shell-set-confirm-*.png\n", g_outDir.c_str());
    }
    TEST_MAIN_END();
}
