//
//  SimPlaylistViewHost.h
//  foo_simplaylist_mac
//
//  The view as core's input sees it: SelectionHost.h for every style, ListInput.h, TagEditSession.h and LinkSession.h for
//  List and Rows. SimPlaylistView+Grid.mm has Grid's. Made for one call. SDK-free, as the view is.
//

#pragma once

#import "SimPlaylistView.h"
#import "SimPlaylistView+Edit.h"
#import "SimPlaylistView+Links.h"
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistView+Styles.h"
#import "SimPlaylistViewDrawing.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/GroupLists.h"
#import "../Core/PlaylistLayoutModel.h"
#import "../Core/PlaylistSelectionModel.h"
#include "Bridge.h"
#include "simplaylist/LinkSession.h"
#include "simplaylist/ListInput.h"
#include "../Core/CoreNames.h"

#include <functional>
#include <string>
#include <vector>

namespace simplaylist {

template <class Host>
class SelectionHostOf : public Host {
public:
    explicit SelectionHostOf(SimPlaylistView *view) : view_(view) {}

    const LayoutModel &rows() const override { return view_.layout.model; }
    PressedTrackPtr trackAt(int64_t index) const override {
        return pressedTrack([view_ trackAtPlaylistIndex:(NSInteger)index]);
    }
    const SelectionModel &selection() const override { return view_.selection.model; }
    void changeSelection(const std::function<void(SelectionModel &)> &change) override { [view_.selection change:change]; }
    void selectionChanged() override { [view_ notifySelectionChanged]; }
    void reveal(const jl::Rect &item) override { [view_ scrollRectToVisible:jl::cg(item)]; }
    void redraw() override { [view_ setNeedsDisplay:YES]; }
    void redraw(const jl::Rect &area) override { [view_ setNeedsDisplayInRect:jl::cg(area)]; }

protected:
    __unsafe_unretained SimPlaylistView *view_;
};

class ListViewHost final : public SelectionHostOf<LinkHost> {
public:
    // event: the key, for what the delegate looks at itself.
    explicit ListViewHost(SimPlaylistView *view, NSEvent *event = nil) : SelectionHostOf(view), event_(event) {}

    // --- ListInput.h ---
    DisplayStyle style() const override { return view_.displayStyle; }
    double groupColumn() const override { return view_.groupColumnWidth; }
    double visibleHeight() const override { return NSHeight(view_.visibleRect); }
    int64_t rowAt(jl::Point at) const override { return [view_ rowAtPoint:jl::cg(at)]; }
    jl::Rect rowBox(int64_t row) const override { return jl::rect([view_ rectForRow:(NSInteger)row]); }

    void activate(int64_t index) override { [view_.delegate playlistView:view_ activateIndex:(NSInteger)index]; }
    void playPause() override { [view_.delegate playlistViewRequestsPlayPause:view_]; }
    void queueSelected() override { [view_.delegate playlistView:view_ queueIndices:[view_.selectedIndices copy]]; }
    void removeSelected() override { [view_.delegate playlistView:view_ removeIndices:view_.selectedIndices]; }
    bool takesDelete() override { return [view_.delegate playlistView:view_ handlesDeleteKey:event_]; }
    bool showInBrowser(int64_t focus) override {
        return [view_.delegate playlistView:view_
                  handleReturnWithModifiers:event_.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask
                                 focusIndex:(NSInteger)focus];
    }
    bool showSource(int step) override {
        return [view_.delegate respondsToSelector:@selector(playlistView:showsSourceBy:)] &&
               [view_.delegate playlistView:view_ showsSourceBy:step];
    }
    bool upToField() override {
        return [view_.delegate respondsToSelector:@selector(playlistViewMovesUpToField:)] &&
               [view_.delegate playlistViewMovesUpToField:view_];
    }
    // Only asks: the width comes back through the columns controller, with the header bar's and the fit.
    void resizeGroupColumn(double width) override { [view_.delegate playlistView:view_ didChangeGroupColumnWidth:width]; }

    // --- TagEditSession.h ---
    jl::Size documentSize() const override { return jl::size(view_.bounds.size); }
    columns::Columns shownColumns() const override { return coreColumns(inRows() ? [view_ rows_shownColumns] : view_.columns); }
    int64_t columnAt(jl::Point at, int64_t index) const override {
        return inRows() ? [view_ rows_columnAtX:at.x index:(NSInteger)index] : [view_ columnAtX:at.x];
    }
    TextCellPlace textAt(const TextPlace &place) const override {
        NSString *value = nil;
        const TextCell cell = inRows() ? [view_ rows_cellForIndex:(NSInteger)place.index place:place.place text:&value]
                                       : [view_ cellForIndex:(NSInteger)place.index column:place.place text:&value];
        return {jl::rect(cell.cell), jl::rect(cell.text), drawing::alignOf(cell.alignment), jl::str(value)};
    }
    void askForTag(const std::string &columnId, const std::string &pattern, int64_t index, uint64_t serial) override {
        [view_ edit_askForColumn:jl::ns(columnId) pattern:jl::ns(pattern) index:(NSInteger)index serial:serial];
    }

    // --- LinkSession.h ---
    bool linksOffered() const override { return view_.linksOffered; }
    bool showsBrowser() const override { return view_.showsBrowser; }
    TagEdit::LinkClick linkClick() const override { return (TagEdit::LinkClick)view_.linkClick; }
    bool dragging() const override { return view_.isDragging; }
    uint64_t generation() const override { return view_.layoutGeneration; }

    jl::Point toDocument(jl::Point inWindow) const override { return jl::point([view_ convertPoint:jl::cg(inWindow) fromView:nil]); }
    bool isHitAt(jl::Point inWindow) const override { return [view_ links_isHitAt:jl::cg(inWindow)]; }
    jl::Point mouseNow(jl::Point last) const override {
        return view_.window ? jl::point(view_.window.mouseLocationOutsideOfEventStream) : last;
    }
    std::vector<jl::Rect> partsAt(const TextPlace &place, const std::string &value, const std::vector<jl::text::Match> &parts) const override {
        std::vector<NSRange> ranges;
        for (const jl::text::Match &part : parts) ranges.push_back(jl::utf16Range(value, part));
        std::vector<jl::Rect> out;
        for (const NSRect rect : inRows() ? [view_ rows_columnPartRectsForIndex:(NSInteger)place.index column:place.place ranges:ranges]
                                          : [view_ cellPartRectsForIndex:(NSInteger)place.index column:place.place ranges:ranges]) {
            out.push_back(jl::rect(rect));
        }
        return out;
    }
    jl::Rect headingBox(int64_t group) const override {
        return jl::rect(inRows() ? [view_ rows_headingTextRectForGroup:(NSInteger)group] : [view_ headingTextRectForGroup:(NSInteger)group]);
    }

    bool linksLive() override { return [view_.delegate playlistViewLinksLive:view_]; }
    std::string linkKey(BrowserLinks::LinkKind kind, int64_t index) override {
        return jl::str([view_.delegate playlistView:view_ linkKeyOfKind:kind atPlaylistIndex:(NSInteger)index]);
    }
    std::vector<std::string> linkValues(BrowserLinks::LinkKind kind, int64_t index) override {
        return jl::strs([view_.delegate playlistView:view_ linkValuesOfKind:kind atPlaylistIndex:(NSInteger)index]);
    }
    BrowserLinks::LinkKind headingLink(IndexRange tracks) override {
        return [view_.delegate playlistView:view_ linkKindForGroupRange:nsRange(tracks)];
    }
    void navigate(const BrowserLinks::Link &link) override {
        [view_.delegate playlistView:view_ navigateLink:link.kind value:jl::ns(link.value) atPlaylistIndex:(NSInteger)link.index];
    }

    void showHand(bool hand) override { [view_ links_setCursor:hand ? NSCursor.pointingHandCursor : NSCursor.arrowCursor]; }
    void recheckNextTurn() override { [view_ links_recheckNextTurn]; }
    double doubleClickTime() const override { return NSEvent.doubleClickInterval; }
    void startTimer(double seconds) override { [view_ links_startTimer:seconds]; }
    void stopTimer() override { [view_ links_stopTimer]; }
    void watchInput(bool on) override { on ? [view_ links_watchEvents] : [view_ links_stopWatching]; }
    bool buttonsDown() override { return [view_ links_buttonsDown]; }
    bool inputQueued() override { return [view_ links_pressOrKeyQueued]; }

private:
    bool inRows() const { return view_.displayStyle == kDisplayStyleRows; }

    __unsafe_unretained NSEvent *event_;
};

}  // namespace simplaylist
