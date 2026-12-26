//
//  SimPlaylistPlanPainter.h
//  foo_simplaylist_mac
//
//  A list's plan (core/simplaylist/RowPaintPlan.h) painted with AppKit. What the plan names by a track or a group comes from
//  whoever made the plan. Each painter lives for one draw. SDK-free, as the view is.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "AlbumArtPlaceholder.h"
#import "SimPlaylistViewDrawing.h"
#include "Bridge.h"
#include "simplaylist/GridPaintRules.h"
#include "simplaylist/HeadingText.h"
#include "simplaylist/RowPaintPlan.h"
#include "../Core/CoreNames.h"

#include <string>
#include <utility>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

class RowTexts {
public:
    virtual ~RowTexts() = default;
    virtual NSString *shown(int64_t index, int place) = 0;   // without its mark, empty for none
    virtual NSString *glyph(int64_t index) = 0;              // a decoration's, nil for none
};

// Immutable, one each for the process, all cut at the end.
inline NSParagraphStyle *lineStyle(jl::Align align) {
    static NSParagraphStyle *styles[3];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (const jl::Align each : {jl::Align::Left, jl::Align::Centre, jl::Align::Right}) {
            NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
            style.lineBreakMode = NSLineBreakByTruncatingTail;
            style.alignment = drawing::alignmentOf(each);
            styles[(size_t)each] = [style copy];
        }
    });
    return styles[(size_t)align];
}

inline CGFloat textHeightOf(NSFont *font) {
    return cellTextHeight({.ascent = font.ascender, .descent = -font.descender});
}

inline NSString *marked(NSString *text, RowMark mark) {
    return mark == RowMark::None ? text : [jl::ns(markText(mark)) stringByAppendingString:text];
}

class RowPainter {
public:
    RowPainter(NSWindow *_Nullable window, const RowPaintPlan &plan, RowTexts &source)
        : window_(window), plan_(plan), source_(source), fonts_(plan.fonts.size()) {}

    // All but its heading.
    void fills(const PaintRow &row) {
        const NSRect content = jl::cg(row.content);
        if (NSColor *tint = drawing::colorFromRGBA(row.tint)) {
            [tint setFill];
            NSRectFillUsingOperation(content, NSCompositingOperationSourceOver);
        }
        if (row.line) drawing::fillLine(*row.line);
        if (row.match) drawing::fillMark(content, *row.match);
        if (row.selection) drawing::drawSelection(*row.selection, drawing::selectionFill(window_));
        if (row.playing) drawing::fillMark(content, *row.playing);
    }
    void trouble(const PaintRow &row) {
        NSColor *color = row.trouble == PaintRow::Trouble::Unmapped ? NSColor.systemRedColor : NSColor.systemOrangeColor;
        [jl::ns(row.troubleText) drawInRect:jl::cg(row.troubleBox)
                             withAttributes:@{NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9 weight:NSFontWeightRegular],
                                              NSForegroundColorAttributeName: color}];
    }
    void texts(const PaintRow &row) {
        if (row.icon) icon(row);
        for (const PaintText &text : row.texts) draw(text, row);
        if (row.current) {
            [drawing::markColor(MarkColour::Find) setStroke];
            [drawing::pathOf(*row.current) stroke];
        }
    }

private:
    NSFont *font(size_t number) {
        if (!fonts_[number]) fonts_[number] = jl::font(plan_.fonts[number]);
        return fonts_[number];
    }
    NSColor *colour(const Ink &ink) {
        for (const auto &made : colours_) {
            if (made.first == ink) return made.second;
        }
        colours_.push_back({ink, drawing::inkColor(ink, window_)});
        return colours_.back().second;
    }

    void icon(const PaintRow &row) {
        NSString *glyph = source_.glyph(row.index);
        NSDictionary *attrs = @{NSFontAttributeName: font(row.icon->font), NSForegroundColorAttributeName: colour(row.icon->ink)};
        const NSSize size = [glyph sizeWithAttributes:attrs];
        const double height = row.icon->lineHeight > 0 ? row.icon->lineHeight : size.height;
        [glyph drawAtPoint:jl::cg(iconPoint(size.width, height, row.icon->slot)) withAttributes:attrs];
    }

    void draw(const PaintText &text, const PaintRow &row) {
        NSString *value = source_.shown(row.index, text.place);
        NSString *mark = text.mark == RowMark::None ? nil : jl::ns(markText(text.mark));
        if (mark) value = [mark stringByAppendingString:value];
        const NSRect line = jl::cg(text.line);
        // One genre of several (S48).
        const bool part = text.hovered && plan_.hoverPart;
        NSMutableAttributedString *runs = nil;
        if (text.brackets) {
            runs = drawing::dimmedBrackets(value, font(text.font), colour(text.ink), colour(*text.brackets), lineStyle(text.align));
        }
        if (!runs && !part) {
            [value drawInRect:line withAttributes:attributes(text, row.struck)];
            return;
        }
        if (!runs) {
            runs = [[NSMutableAttributedString alloc] initWithString:value attributes:attributes(text, row.struck)];
        } else {
            const NSRange all = NSMakeRange(0, runs.length);
            if (row.struck) [runs addAttribute:NSStrikethroughStyleAttributeName value:@(NSUnderlineStyleSingle) range:all];
            if (text.hovered && !part) [runs addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) range:all];
        }
        if (part) {
            NSRange range = jl::utf16Range(jl::str(source_.shown(row.index, text.place)), *plan_.hoverPart);
            range.location += mark.length;
            [drawing::underlined(runs, range) drawInRect:line];
        } else {
            [runs drawInRect:line];
        }
    }

    // Underlined as a whole, or not.
    NSDictionary *attributes(const PaintText &text, bool struck) {
        NSDictionary *attrs = nil;
        for (const Attributes &made : attributes_) {
            if (made.font == text.font && made.align == text.align && made.struck == struck && made.ink == text.ink) attrs = made.attrs;
        }
        if (!attrs) {
            NSMutableDictionary *made = [@{NSFontAttributeName: font(text.font), NSForegroundColorAttributeName: colour(text.ink),
                                           NSParagraphStyleAttributeName: lineStyle(text.align)} mutableCopy];
            if (struck) made[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
            attrs = made;
            attributes_.push_back({text.font, text.align, struck, text.ink, attrs});
        }
        return text.hovered && !plan_.hoverPart ? drawing::underlined(attrs) : attrs;
    }

    struct Attributes {
        size_t font;
        jl::Align align;
        bool struck;
        Ink ink;
        NSDictionary *attrs;
    };

    NSWindow *window_;
    const RowPaintPlan &plan_;
    RowTexts &source_;
    std::vector<NSFont *> fonts_;
    std::vector<std::pair<Ink, NSColor *>> colours_;
    std::vector<Attributes> attributes_;
};

// What the rest of a plan needs.
class PlanTexts : public RowTexts {
public:
    virtual NSImage *_Nullable cover(int64_t start) = 0;     // nil: the placeholder
    virtual std::vector<HeadingRun> heading(int64_t group, int64_t subgroup, bool caption) = 0;
    virtual void painted(int64_t group, NSRect box, NSImage *_Nullable cover) {}
};

// Every part of a plan, in its order.
class PlanPainter {
public:
    PlanPainter(NSWindow *_Nullable window, double scale, const RowPaintPlan &plan, PlanTexts &texts)
        : window_(window), scale_(scale), plan_(plan), texts_(texts), rows_(window, plan, texts) {}

    // visible: what is seen of the list.
    void paint(NSRect visible, NSRect dirty) {
        if (plan_.noTracks) {
            drawing::drawEmptyList(visible);
            return;
        }
        if (!plan_.columnFills.empty()) [fb2k_ui::backgroundColor() setFill];
        for (const jl::Rect &fill : plan_.columnFills) NSRectFill(jl::cg(fill));
        for (const PaintWash &each : plan_.washes) wash(each, dirty);
        for (const GridTile &tile : plan_.tiles) {
            if (tile.drawsCover) tileCover(tile);
        }
        for (const GridTile &tile : plan_.tiles) tileMarks(tile);
        if (plan_.block) openAlbum(dirty);
        for (const PaintRow &row : plan_.rows) paint(row);
        for (const PaintCover &each : plan_.covers) paint(each);
        if (plan_.focus) {
            [drawing::inkColor(plan_.focusInk, window_) setStroke];
            [drawing::pathOf(*plan_.focus) stroke];
        }
        for (const PaintNote &note : plan_.notesOver) drawing::drawNote(note, scale_, window_);
        if (plan_.dropMark) drawing::fillMark(jl::cg(*plan_.dropMark), dropFill());
    }

private:
    // Each cover is asked for once a draw.
    NSImage *coverOf(int64_t start) {
        for (size_t i = covers_.size(); i-- > 0;) {
            if (covers_[i].first == start) return covers_[i].second;
        }
        covers_.push_back({start, texts_.cover(start)});
        return covers_.back().second;
    }

    void wash(const PaintWash &wash, NSRect dirty) {
        drawing::fillWash(coverOf(wash.start), jl::cg(wash.band), jl::cg(wash.cover), dirty, drawing::drawsDark());
    }

    void cover(int64_t group, int64_t start, const jl::Rect &box, bool sheen) {
        NSImage *image = coverOf(start);
        texts_.painted(group, jl::cg(box), image);
        drawing::drawCover(image ?: AlbumArtPlaceholder.placeholderImage, jl::cg(box), scale_, image && sheen);
    }

    void paint(const PaintCover &place) {
        cover(place.group, place.start, place.box, place.sheen);
        if (!place.caption.empty()) wrapped(heading(place.group, -1, true, wrappedStyle(NSTextAlignmentCenter), place.hovered), place.caption);
    }

    void paint(const PaintRow &row) {
        if (row.trouble != PaintRow::Trouble::Unmapped) rows_.fills(row);
        if (row.heading) paint(*row.heading);
        if (row.note) drawing::drawNote(*row.note, scale_, window_);
        if (row.trouble != PaintRow::Trouble::None) rows_.trouble(row);
        rows_.texts(row);
    }

    void paint(const PaintHeading &place) {
        if (place.left) {
            drawing::drawHeading(heading(place.group, place.subgroup, false, nil, place.hovered), jl::cg(place.row), *place.left, place.rule, scale_);
        } else {
            [heading(place.group, place.subgroup, false, lineStyle(jl::Align::Left), place.hovered) drawInRect:jl::cg(place.row)];
        }
    }

    NSAttributedString *heading(int64_t group, int64_t subgroup, bool caption, NSParagraphStyle *_Nullable style, bool hovered) {
        NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
        for (const HeadingRun &run : texts_.heading(group, subgroup, caption)) {
            NSMutableDictionary *attrs = [@{NSFontAttributeName: jl::font(run.font),
                                            NSForegroundColorAttributeName: drawing::inkColor(run.ink, window_)} mutableCopy];
            attrs[NSParagraphStyleAttributeName] = style;
            [text appendAttributedString:[[NSAttributedString alloc] initWithString:jl::ns(run.text) attributes:attrs]];
        }
        return hovered ? drawing::underlined(text) : text;
    }

    static NSParagraphStyle *wrappedStyle(NSTextAlignment alignment) {
        if (alignment == NSTextAlignmentLeft) return drawing::captionParagraphStyle();
        NSMutableParagraphStyle *style = [drawing::captionParagraphStyle() mutableCopy];
        style.alignment = alignment;
        return style;
    }

    static void wrapped(NSAttributedString *text, const jl::Rect &box) {
        [text drawWithRect:jl::cg(box) options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine context:nil];
    }

    // MARK: Grid

    void tileCover(const GridTile &tile) {
        if (!tile.estimated) {
            cover(tile.group, tile.start, tile.cover, plan_.tileSheen);
            return;
        }
        [fb2k_ui::separatorColor() setStroke];
        [drawing::pathOf(gridTileOutline(tile.cover)) stroke];
    }

    void tileMarks(const GridTile &tile) {
        if (tile.selection) {
            [fb2k_ui::accentColor() setStroke];
            [drawing::pathOf(*tile.selection) stroke];
        }
        if (tile.match) drawing::ringFindMatch(jl::cg(tile.cover), tile.currentMatch);
        if (tile.badge == GridTile::Badge::Playing) drawing::drawPlayBadge(gridBadge(tile.cover));
        if (tile.badge == GridTile::Badge::Echo) drawing::drawEchoBadge(gridBadge(tile.cover));
        if (tile.caption) wrapped(heading(tile.group, -1, true, wrappedStyle(NSTextAlignmentLeft), false), *tile.caption);
    }

    void openAlbum(NSRect dirty) {
        if (plan_.blockFill) {
            [fb2k_ui::alternateRowColor() setFill];
            NSRectFill(jl::cg(plan_.block->fill));
        }
        if (plan_.blockWash) wash(*plan_.blockWash, dirty);
        if (plan_.block->pointer) {
            [fb2k_ui::accentColor() setFill];
            [drawing::polygon(*plan_.block->pointer) fill];
        }
        if (plan_.blockHeading) paint(*plan_.blockHeading);
    }

    NSWindow *window_;
    const double scale_;
    const RowPaintPlan &plan_;
    PlanTexts &texts_;
    RowPainter rows_;
    std::vector<std::pair<int64_t, NSImage *>> covers_;
};

}  // namespace simplaylist

NS_ASSUME_NONNULL_END
