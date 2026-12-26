//
//  SimPlaylistRowPainter.h
//  foo_simplaylist_mac
//
//  The view as the source of its plan (core/simplaylist/RowPaintPlan.h): the texts and the decorations of its data source,
//  each asked for once a draw. It lives for one draw, ViewTexts for one question. SDK-free, as the view is.
//

#pragma once

#import "IconGlyphs.h"
#import "SimPlaylistView.h"
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistView+Styles.h"
#import "SimPlaylistPlanPainter.h"
#import "SimPlaylistViewDrawing.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/DecorationStore.h"
#import "../Core/PlaylistLayoutModel.h"
#include "Bridge.h"
#include "simplaylist/RowPaintPlan.h"
#include "simplaylist/TextPlaces.h"
#include "../Core/CoreNames.h"

#include <optional>
#include <string>
#include <vector>

namespace simplaylist {

class ViewPaintSource final : public PaintSource, public RowTexts {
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
    bool hasText(int64_t index, int place) override { return shown(index, place).length > 0; }
    double textWidth(int64_t index, int place, RowMark mark, const jl::Font &font) override {
        return [marked(shown(index, place), mark) sizeWithAttributes:@{NSFontAttributeName: jl::font(font)}].width;
    }
    double textHeight(const jl::Font &font) override { return textHeightOf(jl::font(font)); }
    std::string text(int64_t index, int place) override { return jl::str(shown(index, place)); }
    jl::Size headingSize(int64_t group, const std::optional<jl::Size> &room) override {
        return jl::size([view_ headingSizeForGroup:(NSInteger)group inRoom:room ? jl::cg(*room) : NSZeroSize]);
    }

    // Rows has the title and the artist before the columns.
    NSString *shown(int64_t index, int place) override {
        NSArray<NSString *> *values = trackOf(index).values;
        const NSUInteger at = !inRows_                                   ? (NSUInteger)place
                              : place == BrowserLinks::kTitleLinePlace  ? 0
                              : place == BrowserLinks::kArtistLinePlace ? 1
                                                                        : 2 + (NSUInteger)place;
        return at < values.count ? values[at] : @"";
    }
    NSString *glyph(int64_t index) override {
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

inline columns::Columns shownColumnsOf(SimPlaylistView *view) {
    return coreColumns(view.displayStyle == kDisplayStyleRows ? [view rows_shownColumns] : view.columns);
}

// Where the view draws its texts and headings now, for one question.
class ViewTexts {
public:
    explicit ViewTexts(SimPlaylistView *view)
        : source(view), shown_(shownColumnsOf(view)), state_([view paintState]), places(view.layout.model, shown_, state_, source) {}

    ViewPaintSource source;

private:
    const columns::Columns shown_;
    const PaintState state_;

public:
    const TextPlaces places;
};

// value: the text without its mark.
inline TextCell textCellOf(SimPlaylistView *view, const TextPlace &place, NSString *_Nullable *_Nullable value) {
    ViewTexts texts(view);
    const PlacedText at = texts.places.placed(place);
    if (value) *value = texts.source.shown(place.index, place.place);
    return {jl::cg(at.cell), jl::cg(at.text), at.cell.empty() ? nil : jl::font(at.font), drawing::alignmentOf(at.align)};
}

// Where parts of the text are drawn, ranges of the text without its mark.
inline std::vector<NSRect> partRectsOf(SimPlaylistView *view, const TextPlace &place, std::vector<NSRange> ranges) {
    ViewTexts texts(view);
    const PlacedText at = texts.places.placed(place);
    if (at.text.empty()) return std::vector<NSRect>(ranges.size(), NSZeroRect);
    const NSUInteger before = jl::ns(markText(at.mark)).length;
    for (NSRange &range : ranges) range.location += before;
    return drawing::partRects(marked(texts.source.shown(place.index, place.place), at.mark), jl::font(at.font), ranges,
                              jl::cg(at.cell), drawing::alignmentOf(at.align));
}

}  // namespace simplaylist
