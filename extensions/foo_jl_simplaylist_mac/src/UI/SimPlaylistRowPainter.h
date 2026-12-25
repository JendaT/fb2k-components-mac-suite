//
//  SimPlaylistRowPainter.h
//  foo_simplaylist_mac
//
//  A row's plan (core/simplaylist/RowPaintPlan.h) painted with AppKit, and the view as the plan's source: the texts and
//  the decorations of its data source, each asked for once a draw. Both live for one draw. SDK-free, as the view is.
//

#pragma once

#import "IconGlyphs.h"
#import "SimPlaylistView.h"
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistView+Styles.h"
#import "SimPlaylistViewDrawing.h"
#import "../Core/DecorationStore.h"
#include "Bridge.h"
#include "simplaylist/RowPaintPlan.h"
#include "../Core/CoreNames.h"

#include <string_view>
#include <vector>

namespace simplaylist {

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

class ViewPaintSource final : public PaintSource {
public:
    explicit ViewPaintSource(SimPlaylistView *view)
        : view_(view), data_(view.dataSource), inRows_(view.displayStyle == kDisplayStyleRows) {}

    void prepareRows(RowSpan rows) override {
        [data_ playlistView:view_
            prepareDecorationsForRowRange:NSMakeRange((NSUInteger)rows.first, (NSUInteger)(rows.last - rows.first + 1))];
    }
    void prepareGroups(IndexRange groups) override {
        [data_ playlistView:view_ prepareDecorationsForGroupRange:NSMakeRange(groups.begin, groups.end - groups.begin)];
    }
    RowDecorationLook decoration(int64_t index) override {
        Track &track = trackOf(index);
        track.decoration = [data_ playlistView:view_ rowDecorationForIndex:(NSInteger)index];
        return {.tint = track.decoration.tintRGBA,
                .iconRgba = track.decoration.iconRGBA,
                .icon = glyph(index) != nil,
                .struck = static_cast<bool>(track.decoration.strikethrough)};
    }
    bool hasTexts(int64_t index) override {
        Track &track = trackOf(index);
        track.values = inRows_ ? [view_ rows_textForIndex:(NSInteger)index] : [view_ columnValuesForIndex:(NSInteger)index];
        return track.values != nil;
    }
    bool hasText(int64_t index, int place) override { return text(index, place).length > 0; }
    double textWidth(int64_t index, int place, const jl::Font &font) override {
        return [text(index, place) sizeWithAttributes:@{NSFontAttributeName: jl::font(font)}].width;
    }
    double textHeight(const jl::Font &font) override { return textHeightOf(jl::font(font)); }

    // Rows has the title and the artist before the columns.
    NSString *text(int64_t index, int place) {
        NSArray<NSString *> *values = trackOf(index).values;
        const NSUInteger at = !inRows_                                   ? (NSUInteger)place
                              : place == BrowserLinks::kTitleLinePlace  ? 0
                              : place == BrowserLinks::kArtistLinePlace ? 1
                                                                        : 2 + (NSUInteger)place;
        return at < values.count ? values[at] : @"";
    }
    NSString *glyph(int64_t index) {
        RowDecoration *decoration = trackOf(index).decoration;
        return decoration.iconId != 0 ? glyphForIconId(decoration.iconId) : nil;
    }

private:
    struct Track {
        int64_t index = -1;
        NSArray<NSString *> *values = nil;
        RowDecoration *decoration = nil;
    };
    // The plan asks for one after another, and the paint goes through them again in that order.
    Track &trackOf(int64_t index) {
        for (size_t i = 0; i < tracks_.size(); i++, next_++) {
            if (next_ >= tracks_.size()) next_ = 0;
            if (tracks_[next_].index == index) return tracks_[next_];
        }
        tracks_.push_back({.index = index});
        next_ = tracks_.size() - 1;
        return tracks_.back();
    }

    __unsafe_unretained SimPlaylistView *view_;
    id<SimPlaylistViewDataSource> data_;
    const bool inRows_;
    std::vector<Track> tracks_;
    size_t next_ = 0;
};

class RowPainter {
public:
    RowPainter(SimPlaylistView *view, const RowPaintPlan &plan, ViewPaintSource &source)
        : view_(view), window_(view.window), plan_(plan), source_(source), fonts_(plan.fonts.size()) {}

    // All but its heading, which is the view's.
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
        NSString *value = source_.text(row.index, text.place);
        NSString *mark = text.mark == RowMark::None ? nil : jl::ns(markText(text.mark));
        if (mark) value = [mark stringByAppendingString:value];
        const NSRect line = jl::cg(text.line);
        // One genre of several (S48).
        const bool part = text.hovered && plan_.hoverPart;
        NSMutableAttributedString *runs = nil;
        if (text.brackets) {
            runs = [[view_ attributedString:value font:font(text.font) textColor:colour(text.ink) dimmedColor:colour(*text.brackets)
                             paragraphStyle:lineStyle(text.align)] mutableCopy];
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
            NSRange range = [view_ hoveredRange];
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

    __unsafe_unretained SimPlaylistView *view_;
    NSWindow *window_;
    const RowPaintPlan &plan_;
    ViewPaintSource &source_;
    std::vector<NSFont *> fonts_;
    std::vector<std::pair<Ink, NSColor *>> colours_;
    std::vector<Attributes> attributes_;
};

}  // namespace simplaylist
