//
//  SimPlaylistShellSetConfirmView.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistShellSetConfirmView.h.
//

#import "SimPlaylistShellSetConfirmView.h"

#include <algorithm>
#include <cmath>
#include <string>

const CGFloat SimPlaylistShellSetConfirmMinWidth = 340;
const CGFloat SimPlaylistShellSetConfirmMaxWidth = 420;

namespace {

constexpr CGFloat kTableFontSize = 13;
constexpr CGFloat kNoteFontSize = 11;
constexpr CGFloat kColumnSpacing = 16;
constexpr CGFloat kRowSpacing = 4;
constexpr CGFloat kNoteGap = 10;      // between the table and the note
constexpr CGFloat kNoteLineGap = 2;   // between the note's lines

NSString *ns(const std::string &text) {
    return [NSString stringWithUTF8String:text.c_str()] ?: @"";
}

// One cell of the table: a label on one line, cut at its end should the width ever run out.
NSTextField *tableCell(const std::string &text, NSFont *font, NSColor *color, NSTextAlignment alignment,
                       const std::string &tooltip) {
    NSTextField *field = [NSTextField labelWithString:ns(text)];
    field.font = font;
    field.textColor = color;
    field.alignment = alignment;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.toolTip = tooltip.empty() ? nil : ns(tooltip);
    return field;
}

}  // namespace

NSString *SimPlaylistShellSetConfirmUnbroken(NSString *text) {
    return [[text stringByReplacingOccurrencesOfString:@"-" withString:@"-\u2060"]
        stringByReplacingOccurrencesOfString:@"/"
                                  withString:@"/\u2060"];
}

namespace {

// A line of the note, wrapping to `width` but never after a hyphen or a slash, or on one line cut in the middle with the
// whole line as its tooltip. Its text, not its frame, is `width` wide and starts at 0, level with the table's.
NSTextField *noteField(const std::string &text, CGFloat width, bool oneLine) {
    NSTextField *field = oneLine ? [NSTextField labelWithString:ns(text)]
                                 : [NSTextField wrappingLabelWithString:SimPlaylistShellSetConfirmUnbroken(ns(text))];
    field.font = [NSFont systemFontOfSize:kNoteFontSize];
    field.textColor = [NSColor secondaryLabelColor];
    field.selectable = NO;  // the word joiners stay out of the clipboard
    if (oneLine) {
        field.lineBreakMode = NSLineBreakByTruncatingMiddle;
        field.usesSingleLineMode = YES;
        field.toolTip = ns(text);
    } else {
        field.preferredMaxLayoutWidth = width;
    }
    NSRect frame = [field frameForAlignmentRect:NSMakeRect(0, 0, width, 100)];
    const CGFloat height = [field.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(frame), CGFLOAT_MAX)].height;
    field.frame = NSMakeRect(NSMinX(frame), 0, NSWidth(frame), std::ceil(height));
    return field;
}

}  // namespace

@implementation SimPlaylistShellSetConfirmView

- (BOOL)isFlipped {
    return YES;
}

+ (instancetype)viewWithRows:(const std::vector<simplaylist::ShellSetConfirmRow> &)rows
                        note:(const simplaylist::ShellSetConfirmNote &)note {
    return [[self alloc] initWithRows:rows note:note];
}

- (instancetype)initWithRows:(const std::vector<simplaylist::ShellSetConfirmRow> &)rows
                        note:(const simplaylist::ShellSetConfirmNote &)note {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    NSFont *text = [NSFont systemFontOfSize:kTableFontSize];
    NSFont *digits = [NSFont monospacedDigitSystemFontOfSize:kTableFontSize weight:NSFontWeightRegular];
    NSColor *primary = [NSColor labelColor];
    NSColor *secondary = [NSColor secondaryLabelColor];

    NSMutableArray<NSArray<NSView *> *> *cells = [NSMutableArray array];
    for (const simplaylist::ShellSetConfirmRow &row : rows) {
        NSTextField *name = tableCell(row.name, text, primary, NSTextAlignmentLeft, row.detail);
        if (row.skipped) {
            NSTextField *skipped = tableCell(row.version, text, secondary, NSTextAlignmentLeft, row.detail);
            [cells addObject:@[ name, skipped, NSGridCell.emptyContentView ]];
        } else {
            NSTextField *version = tableCell(row.version, digits, primary, NSTextAlignmentLeft, row.detail);
            NSTextField *size = tableCell(row.size, digits, secondary, NSTextAlignmentRight, row.detail);
            [cells addObject:@[ name, version, size ]];
        }
    }
    NSGridView *grid = [NSGridView gridViewWithViews:cells];
    grid.translatesAutoresizingMaskIntoConstraints = YES;
    grid.columnSpacing = kColumnSpacing;
    grid.rowSpacing = kRowSpacing;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    if (grid.numberOfColumns == 3) [grid columnAtIndex:2].xPlacement = NSGridCellPlacementTrailing;
    for (size_t i = 0; i < rows.size() && i < (size_t)grid.numberOfRows; i++) {
        if (!rows[i].skipped) continue;
        [[grid rowAtIndex:(NSInteger)i] mergeCellsInRange:NSMakeRange(1, 2)];
        [grid cellAtColumnIndex:1 rowIndex:(NSInteger)i].xPlacement = NSGridCellPlacementLeading;
    }

    const NSSize fitting = grid.fittingSize;
    const CGFloat width =
        std::clamp(std::ceil(fitting.width), SimPlaylistShellSetConfirmMinWidth, SimPlaylistShellSetConfirmMaxWidth);
    grid.frame = NSMakeRect(0, 0, std::min(std::ceil(fitting.width), width), std::ceil(fitting.height));
    [self addSubview:grid];
    [grid layoutSubtreeIfNeeded];
    _grid = grid;

    CGFloat y = NSMaxY(grid.frame) + kNoteGap;
    _sourceField = noteField(note.source, width, false);
    _folderField = noteField(note.folder, width, true);
    _restartField = noteField(note.restart, width, false);
    for (NSTextField *field in @[ _sourceField, _folderField, _restartField ]) {
        if (field != _sourceField) y += kNoteLineGap;
        field.frameOrigin = NSMakePoint(NSMinX(field.frame), y);
        [self addSubview:field];
        y += NSHeight(field.frame);
    }
    self.frame = NSMakeRect(0, 0, width, std::ceil(y));
    return self;
}

@end
