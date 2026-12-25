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
// TEST_DEPS: src/UI/JLFileInfoView.mm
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

// One string attribute at the first place a text is.
id attributeAt(NSAttributedString *text, NSString *name, NSString *where) {
    const NSRange at = [text.string rangeOfString:where];
    return at.location == NSNotFound ? nil : [text attribute:name atIndex:at.location effectiveRange:nullptr];
}

// The text's paragraphs, fonts and colours, and what a value's own line breaks and tabs become.
void testText() {
    g_context = "the text's looks";
    TrackFacts f;
    f.infoLoaded = true;
    f.metas = {{"TITLE", {"Song"}}, {"NOTE", {"one\r\ntwo\nthree\rfour\tfive"}}, {"BAD", {"a\xFFz"}}};
    f.path = "file:///a/b.flac";
    f.nativePath = "/a/b.flac";
    NSAttributedString *text = [JLFileInfoView attributedTextFor:buildView({ShownSource::Selection, 0}, 1, &f) sizeVariant:1];
    CHECK([text.string rangeOfString:@"NOTE\tone\u2028two\u2028three\u2028four five\n"].location != NSNotFound,
          "line breaks as line separators, a tab as a space");
    CHECK([text.string rangeOfString:@"BAD\t\n"].location != NSNotFound, "a value that isn't UTF-8 shows as nothing");
    // The name column: the widest name here is "File name", 12 points of room after it.
    NSFont *row = [NSFont systemFontOfSize:13];
    const CGFloat column = std::ceil([@"File name" sizeWithAttributes:@{NSFontAttributeName : row}].width) + 12;
    NSParagraphStyle *style = attributeAt(text, NSParagraphStyleAttributeName, @"Song");
    CHECK(style.headIndent == column && style.firstLineHeadIndent == 0 && style.tabStops.count == 1 &&
              style.tabStops[0].location == column && style.defaultTabInterval == column,
          "values at the name column, their further lines too");
    CHECK(style.paragraphSpacing == 3 && style.paragraphSpacingBefore == 0 && style.lineBreakMode == NSLineBreakByWordWrapping,
          "3 points after a row");
    NSParagraphStyle *first = attributeAt(text, NSParagraphStyleAttributeName, @"Metadata");
    NSParagraphStyle *later = attributeAt(text, NSParagraphStyleAttributeName, @"Location");
    CHECK(first.paragraphSpacingBefore == 0 && first.paragraphSpacing == 4 && later.paragraphSpacingBefore == 10 &&
              later.paragraphSpacing == 4 && later.headIndent == 0,
          "a title: 10 points before unless it is first, 4 after");
    CHECK([attributeAt(text, NSFontAttributeName, @"Location") isEqual:[NSFont systemFontOfSize:12 weight:NSFontWeightSemibold]],
          "titles semibold at the header's size");
    CHECK([attributeAt(text, NSFontAttributeName, @"NOTE") isEqual:row] &&
              [attributeAt(text, NSForegroundColorAttributeName, @"NOTE") isEqual:NSColor.secondaryLabelColor] &&
              [attributeAt(text, NSForegroundColorAttributeName, @"Song") isEqual:NSColor.labelColor] &&
              [attributeAt(text, NSForegroundColorAttributeName, @"Metadata") isEqual:NSColor.labelColor],
          "names secondary, values and titles not");

    g_context = "the name column's limits";
    f.metas = {{std::string(60, 'W'), {"wide"}}};
    text = [JLFileInfoView attributedTextFor:buildView({ShownSource::Selection, 0}, 1, &f) sizeVariant:1];
    CHECK(((NSParagraphStyle *)attributeAt(text, NSParagraphStyleAttributeName, @"wide")).headIndent == 172, "160 at most");
    FileInfoView narrow;
    narrow.sections = {{"S", {{"i", {"v"}}}}};
    text = [JLFileInfoView attributedTextFor:narrow sizeVariant:1];
    CHECK(((NSParagraphStyle *)attributeAt(text, NSParagraphStyleAttributeName, @"v")).headIndent == 60, "48 at least");
    CHECK([text.string isEqualToString:@"S\ni\tv"], "the last row ends the text");

    g_context = "the notice";
    f.infoLoaded = false;
    text = [JLFileInfoView attributedTextFor:buildView({ShownSource::Selection, 0}, 1, &f) sizeVariant:7];
    NSFont *italic = attributeAt(text, NSFontAttributeName, @"Tag info");
    CHECK((italic.fontDescriptor.symbolicTraits & NSFontDescriptorTraitItalic) != 0 && italic.pointSize == 14,
          "italic, a size above the largest being the largest");
    CHECK(((NSParagraphStyle *)attributeAt(text, NSParagraphStyleAttributeName, @"Tag info")).paragraphSpacing == 6 &&
              ((NSParagraphStyle *)attributeAt(text, NSParagraphStyleAttributeName, @"Location")).paragraphSpacingBefore == 10,
          "6 points after it, the title's own 10 before");
}

// Where the parts are, and copying more than one selected range.
void testPlaces() {
    g_context = "the parts' places";
    JLFileInfoView *view = [[JLFileInfoView alloc] initWithFrame:NSMakeRect(0, 0, 360, 400)];
    TrackFacts f = facts();
    f.metas = {{"A", {"x"}}, {"L", {std::string(kShownValueLimit + 1, 'x'), std::string(kShownValueLimit + 2, 'y')}}};
    [view showInfo:buildView({ShownSource::Selection, 0}, 1, &f)];
    const CGFloat bar[] = {22, 28, 34};
    for (NSInteger size : {0, 1, 2}) {
        view.sizeVariant = size;
        [view showInfo:buildView({ShownSource::Selection, 0}, 1, &f)];
        CHECK(NSEqualRects(view.captionLabel.superview.frame, NSMakeRect(0, 0, 360, bar[size])), "the top row");
        CHECK(NSEqualRects(view.clipboardButton.frame, NSMakeRect(331, (bar[size] - 22) / 2, 22, 22)), "Copy All at the right");
        CHECK(NSEqualRects(view.finderButton.frame, NSMakeRect(305, (bar[size] - 22) / 2, 22, 22)), "Show in Finder left of it");
        CHECK(NSMinX(view.captionLabel.frame) == 10 && NSWidth(view.captionLabel.frame) == 291, "the caption in the rest");
        CHECK(NSEqualRects(view.scrollView.frame, NSMakeRect(0, bar[size] + 1, 360, 400 - bar[size] - 1)),
              "a line, then the text");
    }
    [view setFrameSize:NSMakeSize(30, 10)];
    CHECK(NSWidth(view.captionLabel.frame) == 0 && NSHeight(view.scrollView.frame) == 0, "no room: empty, never negative");

    g_context = "copying two ranges";
    NSString *shown = view.textView.string;
    const NSRange a = [shown rangeOfString:@"A\tx"];
    const NSRange l = [shown rangeOfString:@"xxx\u2028" options:NSLiteralSearch];
    const NSRange cut = [shown rangeOfString:@" (1 more character)\u2028yy"];
    CHECK(a.location != NSNotFound && l.location == NSNotFound && cut.location != NSNotFound, "found");
    view.textView.selectedRanges = @[[NSValue valueWithRange:a], [NSValue valueWithRange:cut]];
    const std::string want =
        "A\tx\n" + std::string(kShownValueLimit + 1, 'x') + "\n" + std::string(kShownValueLimit + 2, 'y');
    CHECK([[view.textView copyTextForSelection] isEqualToString:@(want.c_str())],
          "a line each; two cut values side by side both whole");
    NSMenu *menu = [view.textView contextMenu];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSMenuItem *item in menu.itemArray) [titles addObject:item.isSeparatorItem ? @"-" : item.title];
    CHECK([titles isEqualToArray:(@[@"Copy", @"Copy All", @"Copy Path", @"-", @"Show in Finder"])], "the menu in order");
}

// The text starts at its top after a scroll, except after one of 8 points or less, the room above the text: that one stays.
void testScrollAtTheNextTrack() {
    g_context = "the next track after a scroll";
    FileInfoView info;
    info.sections = {{"S", std::vector<Row>(60, {"name", {"value"}})}};
    FileInfoView empty;
    empty.emptyText = "No track";
    for (const bool emptyBetween : {false, true}) {
        for (const CGFloat from : {0, 3, 8, 20, 200}) {
            JLFileInfoView *view = [[JLFileInfoView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
            [view showInfo:info];
            [view.scrollView.contentView scrollToPoint:NSMakePoint(0, from)];
            if (emptyBetween) [view showInfo:empty];
            [view showInfo:info];
            CHECK(view.scrollView.documentVisibleRect.origin.y == (from <= 8 ? from : 0), "where the text starts");
        }
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testText();
        testPlaces();
        testScrollAtTheNextTrack();
        JLFileInfoView *view = [[JLFileInfoView alloc] initWithFrame:NSMakeRect(0, 0, 360, 400)];

        g_context = "the empty state";
        CHECK([view.emptyLabel.stringValue isEqualToString:@"No track selected or playing"] && !view.emptyLabel.hidden,
              "its text, shown from the start");
        CHECK([view.emptyLabel.font isEqual:[NSFont systemFontOfSize:13]], "in the system's own size");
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
            view.sizeVariant = size;
            [view showInfo:info];
            CHECK([view.captionLabel.font isEqual:[NSFont systemFontOfSize:want - 1]], "the caption at the header's size");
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
