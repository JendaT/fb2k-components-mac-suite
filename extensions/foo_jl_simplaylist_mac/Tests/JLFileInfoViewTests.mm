//
//  JLFileInfoViewTests.mm
//  foo_simplaylist_mac
//
//  The File Info element's view (UI/JLFileInfoView.h, display-profiles design B.5), window-less: the empty state centred
//  with the top row hidden; a track's caption, sections and rows in the text, names and values on one line through the tab
//  stop; several values on lines of their own inside the row's paragraph; a long value cut on screen with its more text and
//  copied whole, wherever the selection starts in it; a plain selection copied as it shows; Show in Finder enabled for a
//  file only, in the button and the context menu; the context menu's items; the parts inside the view, nothing over the
//  text; the backdrop's fill and blur. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/JLFileInfoView.mm src/Core/FileInfoModel.cpp
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/JLFileInfoView.h"
#import "TestHarness.h"

#include <cmath>
#include <string>

using namespace simplaylist::fileinfo;

namespace {

TrackFacts facts() {
    TrackFacts f;
    f.infoLoaded = true;
    f.metas = {{"TITLE", {"Song"}}, {"ARTIST", {"A", "B"}}, {"LYRICS", {std::string(kShownValueLimit, 'x') + "tail"}}};
    f.infos = {{"codec", "FLAC"}};
    f.path = "file:///a/b.flac";
    f.nativePath = "/a/b.flac";
    return f;
}

bool apart(NSRect a, NSRect b) {
    return NSIsEmptyRect(NSIntersectionRect(a, b));
}

NSMenuItem *itemTitled(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title]) return item;
    }
    return nil;
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        JLFileInfoView *view = [[JLFileInfoView alloc] initWithFrame:NSMakeRect(0, 0, 360, 400)];

        g_context = "the empty state";
        CHECK([view.emptyLabel.stringValue isEqualToString:@"No track selected or playing"] && !view.emptyLabel.hidden,
              "its text, shown from the start");
        CHECK(view.scrollView.hidden && view.captionLabel.superview.hidden, "no text and no top row");
        CHECK(NSContainsRect(view.bounds, view.emptyLabel.frame), "inside the view");
        CHECK(std::abs(NSMidY(view.emptyLabel.frame) - 200) < 20, "centred");
        CHECK(!view.isShowing, "no window: not showing");

        g_context = "a track";
        const TrackFacts f = facts();
        const FileInfoView info = buildView({ShownSource::Selection, 1}, 3, &f);
        [view showInfo:info];
        CHECK(view.emptyLabel.hidden && !view.scrollView.hidden && !view.captionLabel.superview.hidden, "text and top row");
        CHECK([view.captionLabel.stringValue isEqualToString:@"Selected: 2 of 3"], "the caption");
        NSString *shown = view.textView.string;
        CHECK([shown hasPrefix:@"Metadata\nTITLE\tSong\nARTIST\tA\u2028B\n"], "a title, then name<TAB>value; two values on two lines of one row");
        CHECK([shown rangeOfString:@"Technical\nCodec\tFLAC"].location != NSNotFound, "Technical");
        CHECK([shown rangeOfString:@"Location\nPath\t/a/b.flac"].location != NSNotFound, "Location");
        CHECK([shown rangeOfString:@"tail"].location == NSNotFound, "the long value cut");
        CHECK([shown rangeOfString:@" (4 more characters)"].location != NSNotFound, "its more text");
        CHECK(![shown hasSuffix:@"\n"], "no trailing line break");
        CHECK(view.finderButton.enabled && view.clipboardButton.enabled, "Show in Finder for a file; Copy All");
        for (NSView *part in @[view.captionLabel.superview, view.scrollView]) {
            CHECK(NSContainsRect(view.bounds, part.frame), "inside the view");
        }
        CHECK(apart(view.captionLabel.superview.frame, view.scrollView.frame), "the top row above the text, not over it");
        CHECK(apart(view.clipboardButton.frame, view.finderButton.frame) &&
                  apart(view.captionLabel.frame, view.clipboardButton.frame) &&
                  apart(view.captionLabel.frame, view.finderButton.frame),
              "caption and buttons apart");

        g_context = "jl_chrome=none";
        view.showsTopRow = NO;
        CHECK(view.captionLabel.superview.hidden && NSMinY(view.scrollView.frame) == 0, "no top row, the text from the top");
        view.showsTopRow = YES;
        CHECK(!view.captionLabel.superview.hidden && NSMinY(view.scrollView.frame) > 0, "back");

        g_context = "copy";
        JLFileInfoTextView *text = view.textView;
        const NSRange lyricsName = [shown rangeOfString:@"LYRICS\t"];
        const NSRange more = [shown rangeOfString:@" (4 more characters)"];
        CHECK(lyricsName.location != NSNotFound && more.location != NSNotFound, "found");
        // From the name through a few cut characters: the name, the tab and the whole value.
        [text setSelectedRange:NSMakeRange(lyricsName.location, lyricsName.length + 10)];
        const std::string whole = std::string(kShownValueLimit, 'x') + "tail";
        CHECK([[text copyTextForSelection] isEqualToString:[@"LYRICS\t" stringByAppendingString:@(whole.c_str())]],
              "a cut value copies whole, once");
        [text setSelectedRange:NSMakeRange(more.location + 3, 4)];
        CHECK([[text copyTextForSelection] isEqualToString:@(whole.c_str())], "from inside its more text too");
        const NSRange artist = [shown rangeOfString:@"ARTIST\tA\u2028B"];
        [text setSelectedRange:artist];
        CHECK([[text copyTextForSelection] isEqualToString:@"ARTIST\tA\nB"], "a plain selection as it shows, a line per value");
        const NSRange song = [shown rangeOfString:@"Song"];
        [text setSelectedRange:NSMakeRange(song.location + 1, 2)];
        CHECK([[text copyTextForSelection] isEqualToString:@"on"], "part of a whole value: that part");
        [text setSelectedRange:NSMakeRange(0, 0)];
        CHECK([text copyTextForSelection].length == 0, "nothing selected: nothing");

        g_context = "the context menu";
        __block int copies = 0, paths = 0, finds = 0;
        view.onCopyAll = ^{ copies++; };
        view.onCopyPath = ^{ paths++; };
        view.onShowInFinder = ^{ finds++; };
        NSMenu *menu = [text contextMenu];
        NSMenuItem *copy = itemTitled(menu, @"Copy");
        CHECK(copy != nil && !copy.enabled, "Copy, off with nothing selected");
        NSMenuItem *copyAll = itemTitled(menu, @"Copy All");
        NSMenuItem *copyPath = itemTitled(menu, @"Copy Path");
        NSMenuItem *finder = itemTitled(menu, @"Show in Finder");
        CHECK(copyAll && copyPath && finder && finder.enabled, "Copy All, Copy Path, Show in Finder for a file");
        if (copyAll && copyPath && finder) {
            [NSApp sendAction:copyAll.action to:copyAll.target from:copyAll];
            [NSApp sendAction:copyPath.action to:copyPath.target from:copyPath];
            [NSApp sendAction:finder.action to:finder.target from:finder];
        }
        CHECK(copies == 1 && paths == 1 && finds == 1, "each reaches the view's handler once");
        [view.clipboardButton performClick:nil];
        [view.finderButton performClick:nil];
        CHECK(copies == 2 && finds == 2, "the top row's buttons too");
        [text setSelectedRange:NSMakeRange(0, 4)];
        CHECK(itemTitled([text contextMenu], @"Copy").enabled, "Copy on with a selection");

        g_context = "a URL";
        TrackFacts url = facts();
        url.nativePath.clear();
        url.path = "https://example.com/stream";
        [view showInfo:buildView({ShownSource::Playing, 0}, 0, &url)];
        CHECK([view.captionLabel.stringValue isEqualToString:@"Playing"], "Playing");
        CHECK(!view.finderButton.enabled && !itemTitled([text contextMenu], @"Show in Finder").enabled,
              "no Show in Finder for a URL");
        [view.finderButton performClick:nil];
        CHECK(finds == 2, "a disabled button does nothing");

        g_context = "not loaded";
        TrackFacts bare;
        bare.path = "file:///a/b.flac";
        bare.nativePath = "/a/b.flac";
        [view showInfo:buildView({ShownSource::Selection, 0}, 1, &bare)];
        CHECK([view.textView.string hasPrefix:@"Tag info not loaded yet\nLocation\n"], "the notice, then Location alone");

        g_context = "back to empty";
        [view showInfo:buildView({ShownSource::None, 0}, 0, nullptr)];
        CHECK(!view.emptyLabel.hidden && view.scrollView.hidden && view.textView.string.length == 0, "the empty state again");
        CHECK(!view.finderButton.enabled, "nothing to show in Finder");

        g_context = "sizes";
        for (NSInteger size : {0, 1, 2}) {
            NSAttributedString *sized = [JLFileInfoView attributedTextFor:info sizeVariant:size];
            NSFont *font = [sized attribute:NSFontAttributeName atIndex:[sized.string rangeOfString:@"Song"].location
                             effectiveRange:nullptr];
            const CGFloat want = size == 0 ? 12 : size == 2 ? 14 : 13;
            CHECK(font && std::abs(font.pointSize - want) < 0.01, "values at the row font of display_size");
        }

        g_context = "the backdrop";
        CHECK(view.fill && !view.ownBlur, "SimPlaylist's background by default");
        view.ownBlur = YES;
        bool blur = false;
        for (NSView *sub in view.subviews) blur = blur || [sub isKindOfClass:[NSVisualEffectView class]];
        CHECK(blur && [view.subviews.firstObject isKindOfClass:[NSVisualEffectView class]], "the glass behind everything");
        view.ownBlur = NO;
        blur = false;
        for (NSView *sub in view.subviews) blur = blur || [sub isKindOfClass:[NSVisualEffectView class]];
        CHECK(!blur, "and gone");
    }
    TEST_MAIN_END();
}
