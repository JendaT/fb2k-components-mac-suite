//
//  IntakeTagReviewWindowTests.mm
//  foo_jl_intake_mac
//
//  The tag review window (UI/IntakeTagReviewWindow.h, tag plan Part 1 step
//  4), built offscreen and fed by the model from the mock CLI's fixtures
//  (scenario `tags`: 05 Proposed, three tracks, the m4a takes no writes;
//  09 Placed, a library album). Only NSApplication is started; the window
//  is never ordered front.
//   - layout: the columns (hidden when the source is absent, Current
//     titled "Tidal"), the groups (Album and the tracks expanded, IDs
//     collapsed, the tracks collapsed above 30), group rows with a
//     disclosure, the greyed m4a group with its reason, the cells (value,
//     hint word in its colour, "+N" agreement, VoiceOver label with the
//     hint), the header lines, the footer and the buttons' states;
//   - picks: a click per cell, Current clearing it, a worse pick's mark,
//     no pick on a row without that candidate, a file that takes no
//     writes or a group row; typing New value (Return keeps it, an empty
//     value removes, Escape drops it, the start text alone picks nothing
//     and leaves a pick as it was, artist fields split on "; ", a reload waits for the typing); the
//     right-click column pick, asking first on a partial source;
//   - keyboard: Left and Right between the row's cells (empty ones
//     skipped), Space picks, Return types, Escape asks to close; on a
//     group row Left, Right and Space collapse and expand;
//   - the header's states (recovery_pending with Finish and no picks,
//     write_in_progress with Read again, stale stored picks, a status
//     change, the placeholder before a release, the flow's note), Clear
//     with stored picks, Undo with done records, the release pull-down;
//   - the delegate's requests from every button, blocked controls, the
//     progress line on an injected clock, the notice with its details,
//     list and button, the preview prompt;
//   - a merge keeps picks, collapsed groups and the selection;
//   - an album field whose files disagree: one line per value, only shown;
//   - closing: no prompt without unapplied picks, the discard prompt
//     (Cancel keeps the window, Discard closes), the close box, a close
//     that never asks, the teardown (delegate and data source cleared, one
//     close callback), the frame kept for the next window; while a write
//     runs, only the picks it doesn't include are asked about.
//
// TEST_DEPS: src/UI/IntakeTagReviewWindow.mm
// TEST_DEPS: src/Core/IntakePathNS.mm src/Core/IntakePathChecks.mm src/Core/IntakeLinkReader.mm
// TEST_DEPS: src/Core/IntakeCliMac.mm src/Core/IntakeProcess.mm src/Core/IntakeTagChoicesFiles.mm
// TEST_DEPS: ../../shared/mac/MacBridge.mm ../../shared/mac/MacExecutor.mm ../../shared/mac/MacClock.cpp
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>

#include "JsonTestSupport.h"
#include "TagWindowSupport.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace intake;

// --- fixtures and helpers ---

namespace {

NSString *NS(const std::string &s) {
    return [NSString stringWithUTF8String:s.c_str()];
}

std::string testsDir() {
    std::string file = __FILE__;
    return file.substr(0, file.rfind('/'));
}

NSMutableDictionary *loadEntry(const char *dir, const char *id) {
    const std::string path = testsDir() + "/mock-cli/scenarios/tags/responses/" + dir + "/" + id + ".json";
    NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path.c_str()]];
    if (!data) {
        printf("  missing fixture %s\n", path.c_str());
        return [NSMutableDictionary dictionary];
    }
    return [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil];
}

TagRelease releaseFrom(NSDictionary *entry) {
    NSString *ident = entry[@"id"];
    TagsParseResult r = parseTagsReply(jsonOf(@[ entry ]), TagReleaseRef{ident.UTF8String ?: "", ""});
    if (!r.ok) printf("  parse failed: %s\n", r.error.c_str());
    return r.release;
}

const std::string kT1 = "01 - Test Track One.wav", kT2 = "02 - Test Track Two.wav", kT3 = "03 - Test Track Three.m4a";

NSInteger g_answer = 1;  // the prompter's answer (1: Cancel)
NSMutableArray<IntakeTagPrompt *> *g_prompts;

} // namespace

@interface TagWindowTestDelegate : NSObject <IntakeTagReviewWindowDelegate>
@property (nonatomic, strong) NSMutableArray<NSNumber *> *requests;
@property (nonatomic, strong) NSMutableArray<NSString *> *undos;
@property (nonatomic, strong) NSMutableArray<NSString *> *switches;
@property (nonatomic) int closes;
@property (nonatomic) int picksChanged;
@end

@implementation TagWindowTestDelegate
- (instancetype)init {
    if ((self = [super init])) {
        _requests = [NSMutableArray array];
        _undos = [NSMutableArray array];
        _switches = [NSMutableArray array];
    }
    return self;
}
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window request:(IntakeTagRequest)request {
    [_requests addObject:@((NSInteger)request)];
}
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window undo:(NSString *)undoId {
    [_undos addObject:undoId];
}
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window switchSource:(TagSource)source toRelease:(NSString *)releaseId {
    [_switches addObject:[NSString stringWithFormat:@"%s %@", tagSourceKey(source), releaseId]];
}
- (void)tagReviewWindowDidClose:(IntakeTagReviewWindow *)window {
    _closes++;
}
- (void)tagReviewWindowPicksDidChange:(IntakeTagReviewWindow *)window {
    _picksChanged++;
}
@end

namespace {

IntakeTagReviewWindow *makeWindow(TagWindowTestDelegate *delegate) {
    IntakeTagReviewWindow *w = makeTagWindowFor(delegate);
    w.testPrompter = ^(IntakeTagPrompt *prompt, void (^done)(NSInteger)) {
        [g_prompts addObject:prompt];
        done(g_answer);
    };
    return w;
}

IntakeTagReviewWindow *openWindow(TagWindowTestDelegate *delegate, NSDictionary *entry) {
    IntakeTagReviewWindow *w = makeWindow(delegate);
    [w openRelease:releaseFrom(entry)];
    return w;
}

id cellAt(IntakeTagReviewWindow *w, NSInteger row, TagColumn column) {
    NSInteger col = [w.outlineView columnWithIdentifier:[w tableColumnFor:column].identifier];
    if (row < 0 || col < 0) return nil;
    return [w.outlineView viewAtColumn:col row:row makeIfNecessary:YES];
}

NSString *cellText(IntakeTagReviewWindow *w, NSInteger row, TagColumn column) {
    NSTableCellView *cell = cellAt(w, row, column);
    return cell.textField.stringValue ?: @"";
}

NSString *hintText(IntakeTagReviewWindow *w, NSInteger row, TagColumn column) {
    NSTextField *hint = [cellAt(w, row, column) valueForKey:@"hintField"];
    return hint.hidden ? @"" : hint.stringValue;
}

bool cellPicked(IntakeTagReviewWindow *w, NSInteger row, TagColumn column) {
    return [[cellAt(w, row, column) valueForKey:@"picked"] boolValue];
}

bool cellFocused(IntakeTagReviewWindow *w, NSInteger row, TagColumn column) {
    return [[cellAt(w, row, column) valueForKey:@"focused"] boolValue];
}

bool markShown(IntakeTagReviewWindow *w, NSInteger row) {
    NSImageView *mark = [cellAt(w, row, TagColumn::NewValue) valueForKey:@"markView"];
    return mark && !mark.hidden && mark.image != nil;
}

// A button's arranged visibility: hidden itself or in a hidden row.
bool shown(NSView *view) {
    for (NSView *v = view; v; v = v.superview) {
        if (v.hidden) return false;
    }
    return true;
}

bool hasLine(NSArray<NSString *> *lines, NSString *line) {
    return [lines containsObject:line];
}

void key(IntakeTagReviewWindow *w, unichar c, unsigned short code, NSEventModifierFlags mods = 0) {
    NSString *chars = [NSString stringWithCharacters:&c length:1];
    NSEvent *e = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                  location:NSZeroPoint
                             modifierFlags:mods
                                 timestamp:0
                              windowNumber:w.window.windowNumber
                                   context:nil
                                characters:chars
               charactersIgnoringModifiers:chars
                                 isARepeat:NO
                                   keyCode:code];
    [w.outlineView keyDown:e];
}

void select(IntakeTagReviewWindow *w, NSInteger row) {
    [w.outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:NSUInteger(row)] byExtendingSelection:NO];
}

NSText *editorOf(IntakeTagReviewWindow *w, NSInteger row) {
    NSTableCellView *cell = cellAt(w, row, TagColumn::NewValue);
    return [cell.textField currentEditor];
}

size_t expectedRows(const TagRelease &r) {
    size_t n = 0;
    for (const TagGroup &g : tagGroups(r)) n += 1 + (g.collapsed ? 0 : g.rows.size());
    return n;
}

} // namespace

// --- tests ---

static void testLayout() {
    g_context = "layout";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    NSMutableDictionary *entry = loadEntry("tags.d", "itk_000a0005");
    const TagRelease r = releaseFrom(entry);
    IntakeTagReviewWindow *w = openWindow(d, entry);
    CHECK(w.window && !w.window.releasedWhenClosed, "a window, not released when closed");
    CHECK([w.window.title isEqualToString:@"Review tags: UAT Artist - 05 Proposed"], "the window title");
    for (TagColumn c : {TagColumn::Field, TagColumn::Current, TagColumn::Mb, TagColumn::Discogs, TagColumn::Canonical,
                        TagColumn::NewValue}) {
        CHECK([w tableColumnFor:c] && ![w tableColumnFor:c].hidden, "every source present: every column shown");
    }
    CHECK([[w tableColumnFor:TagColumn::Current].title isEqualToString:@"Current"] &&
              [[w tableColumnFor:TagColumn::Canonical].title isEqualToString:@"Spelling list"] &&
              [[w tableColumnFor:TagColumn::NewValue].title isEqualToString:@"New value"],
          "column titles");
    CHECK_EQ(w.outlineView.numberOfRows, NSInteger(expectedRows(r)), "Album and the tracks expanded, IDs collapsed");
    const NSInteger album = [w rowForGroup:@"album"], ids = [w rowForGroup:@"ids"];
    CHECK(album == 0 && ids == w.outlineView.numberOfRows - 1, "Album first, IDs last");
    CHECK([w rowForPath:"" field:"MUSICBRAINZ_ALBUMID"] == -1, "the IDs rows hidden while collapsed");
    CHECK(!NSIsEmptyRect([w.outlineView frameOfOutlineCellAtRow:ids]) &&
              !NSIsEmptyRect([w.outlineView frameOfOutlineCellAtRow:album]),
          "group rows have a disclosure");
    CHECK([w.outlineView isItemExpanded:[w.outlineView itemAtRow:album]] &&
              ![w.outlineView isItemExpanded:[w.outlineView itemAtRow:ids]],
          "expansion as the model says");

    // Cells.
    const NSInteger artist = [w rowForPath:"" field:"ALBUMARTIST"];
    CHECK([cellText(w, artist, TagColumn::Field) isEqualToString:@"ALBUMARTIST"], "the Field cell");
    CHECK([cellText(w, artist, TagColumn::Mb) isEqualToString:@"UAT Artist"] &&
              [hintText(w, artist, TagColumn::Mb) isEqualToString:@"better"],
          "a candidate cell: value and hint word");
    NSTextField *hint = [cellAt(w, artist, TagColumn::Mb) valueForKey:@"hintField"];
    CHECK([hint.textColor isEqual:[NSColor systemGreenColor]], "better is green");
    NSTextField *agree = [cellAt(w, artist, TagColumn::Mb) valueForKey:@"agreeField"];
    CHECK(!agree.hidden && [agree.stringValue isEqualToString:@"+2"], "two other sources agree: +2");
    NSTableCellView *mbCell = cellAt(w, artist, TagColumn::Mb);
    CHECK([mbCell.accessibilityLabel containsString:@"better"] && [mbCell.accessibilityLabel containsString:@"MusicBrainz"],
          "VoiceOver label with the source and the hint word");
    CHECK([mbCell.toolTip hasPrefix:@"UAT Artist\n"] && [mbCell.toolTip containsString:@"Better: fills an empty field"] &&
              [mbCell.toolTip containsString:@"Same value from Discogs, Spelling list"],
          "the reasons in words and the agreement as the tooltip");
    const NSInteger albumRow = [w rowForPath:"" field:"ALBUM"];
    CHECK([cellText(w, albumRow, TagColumn::Current) isEqualToString:@"UAT Artist - 05 Proposed"], "the Current cell");
    NSTextField *worse = [cellAt(w, albumRow, TagColumn::Mb) valueForKey:@"hintField"];
    NSTextField *different = [cellAt(w, albumRow, TagColumn::Discogs) valueForKey:@"hintField"];
    CHECK([worse.stringValue isEqualToString:@"worse"] && [worse.textColor isEqual:[NSColor systemRedColor]] &&
              [different.stringValue isEqualToString:@"different"] &&
              [different.textColor isEqual:[NSColor systemOrangeColor]],
          "worse red, different orange");
    const NSInteger label = [w rowForPath:"" field:"LABEL"];
    CHECK([cellText(w, label, TagColumn::Mb) isEqualToString:@""] &&
              [hintText(w, label, TagColumn::Mb) isEqualToString:@""],
          "no candidate: an empty cell");
    CHECK([cellText(w, label, TagColumn::Discogs) isEqualToString:@"Fixture Label"], "the other source's candidate");

    // The m4a: greyed with its reason.
    const NSInteger m4a = [w rowForGroup:[NSString stringWithFormat:@"track:%s", kT3.c_str()]];
    NSTableCellView *group = [w.outlineView viewAtColumn:-1 row:m4a makeIfNecessary:YES];
    if (![group isKindOfClass:[NSTableCellView class]]) group = [w.outlineView rowViewAtRow:m4a makeIfNecessary:YES].subviews.firstObject;
    NSTextField *note = [group valueForKey:@"noteField"];
    CHECK([group.textField.stringValue isEqualToString:@"03  03 - Test Track Three"], "a track group's title");
    CHECK(!note.hidden && [note.stringValue hasPrefix:@"Tags can't be changed in this format yet"],
          "a file that takes no writes: its reason in the group row");
    const NSInteger m4aTitle = [w rowForPath:kT3 field:"TITLE"];
    NSTableCellView *field = cellAt(w, m4aTitle, TagColumn::Field);
    CHECK([field.textField.textColor isEqual:[NSColor tertiaryLabelColor]] &&
              [((NSTableCellView *)cellAt(w, m4aTitle, TagColumn::Mb)).textField.textColor isEqual:[NSColor tertiaryLabelColor]],
          "and its rows greyed");

    // Header and footer.
    NSArray<NSString *> *header = w.headerLines;
    CHECK(header.count == 4 && [header[0] isEqualToString:@"UAT Artist - 05 Proposed"] &&
              [header[1] isEqualToString:@"Status: proposed · Read from the download files"] &&
              [header[2] hasPrefix:@"MusicBrainz: 05 Proposed (2026-03-01, DE, CD, FX-005, 2 tracks)"] &&
              [header[3] hasPrefix:@"Discogs: 1005, partly matched"],
          "the header: album, status and files, one line per source");
    CHECK(shown(w.mbPopup) && w.mbPopup.numberOfItems == 3 && !shown(w.discogsPopup),
          "a pull-down where another release is offered");
    CHECK([w.footerLine isEqualToString:@"No changes picked"], "the footer counts");
    CHECK([w.applyButton.title isEqualToString:@"Store for Execute"] && !w.applyButton.enabled &&
              [w.applyButton.toolTip isEqualToString:@"No changes picked"],
          "Apply: stores before placement, disabled with no picks, says why");
    CHECK(!w.previewButton.enabled && w.allBetterButton.enabled, "Preview needs a pick; Pick all better doesn't");
    CHECK(!shown(w.clearButton) && !shown(w.undoPopup), "no stored picks, no undo records: neither shown");
    CHECK(!w.rememberBox.enabled && [w.rememberNamesLine isEqualToString:@""] && !w.rememberArtist,
          "the spelling checkbox off with no artist pick");
    CHECK(w.progressLine == nil && w.noticeLine == nil, "no progress, no notice");
    [w closeWithoutAsking];
}

static void testColumnsFollowSources() {
    g_context = "columns";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    NSMutableDictionary *entry = loadEntry("tags.offline.d", "itk_000a0005");
    entry[@"sources"] = [@[ @{@"key" : @"current", @"label" : @"tidal"} ] mutableCopy];
    IntakeTagReviewWindow *w = openWindow(d, entry);
    CHECK([[w tableColumnFor:TagColumn::Current].title isEqualToString:@"Tidal"], "Current titled Tidal");
    CHECK([w tableColumnFor:TagColumn::Mb].hidden && [w tableColumnFor:TagColumn::Discogs].hidden &&
              [w tableColumnFor:TagColumn::Canonical].hidden && ![w tableColumnFor:TagColumn::NewValue].hidden,
          "absent sources: their columns hidden");
    CHECK([w.headerLines isEqualToArray:(@[
              @"UAT Artist - 05 Proposed", @"Status: proposed \u00B7 Read from the download files",
              @"MusicBrainz: not in the cache yet", @"Discogs: not in the cache yet"
          ])],
          "the offline reply: no source lines, its cache misses in words");
    // No ID fields at all: no IDs group.
    NSMutableDictionary *noIds = loadEntry("tags.offline.d", "itk_000a0005");
    NSPredicate *notId = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *f, NSDictionary *) {
        return ![f[@"field"] hasPrefix:@"MUSICBRAINZ_"] && ![f[@"field"] hasPrefix:@"DISCOGS_"];
    }];
    [noIds[@"album"] filterUsingPredicate:notId];
    for (NSMutableDictionary *track in noIds[@"tracks"]) [track[@"fields"] filterUsingPredicate:notId];
    IntakeTagReviewWindow *nw = openWindow(d, noIds);
    CHECK([nw rowForGroup:@"ids"] == -1 && [nw rowForGroup:@"album"] == 0, "no ID fields: no IDs group row");
    [nw closeWithoutAsking];

    // The online reply brings the sources back.
    [w mergeRelease:releaseFrom(loadEntry("tags.d", "itk_000a0005")) kind:TagReviewModel::MergeKind::Reread];
    CHECK(![w tableColumnFor:TagColumn::Mb].hidden && ![w tableColumnFor:TagColumn::Discogs].hidden &&
              [[w tableColumnFor:TagColumn::Current].title isEqualToString:@"Current"],
          "the merged reply's columns");
    [w closeWithoutAsking];
}

static void testPicks() {
    g_context = "picks";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    const NSInteger artist = [w rowForPath:"" field:"ALBUMARTIST"], album = [w rowForPath:"" field:"ALBUM"];
    CHECK([w pickAtRow:artist column:TagColumn::Mb], "a click on a candidate picks it");
    const TagPick *p = w.model->pick("", "ALBUMARTIST");
    CHECK(p && p->source == TagSource::Mb && p->value == TagValue({"UAT Artist"}), "the model has the pick");
    CHECK(cellPicked(w, artist, TagColumn::Mb) && !cellPicked(w, artist, TagColumn::Discogs) &&
              !cellPicked(w, artist, TagColumn::Canonical),
          "only the picked cell is marked (the others agree but weren't clicked)");
    CHECK([cellText(w, artist, TagColumn::NewValue) isEqualToString:@"UAT Artist"] && !markShown(w, artist),
          "New value shows it, no mark for a better pick");
    CHECK([((NSTableCellView *)cellAt(w, artist, TagColumn::NewValue)).toolTip isEqualToString:@"UAT Artist\nFrom MusicBrainz"],
          "its tooltip: the value and where it came from");
    CHECK([w.footerLine isEqualToString:@"1 change picked"] && w.applyButton.enabled && w.previewButton.enabled,
          "the footer counts it; Apply and Preview enabled");
    CHECK(w.rememberBox.enabled && [w.rememberNamesLine isEqualToString:@"Saves: UAT Artist"],
          "an artist pick: the checkbox and the names it saves");
    CHECK_EQ(d.picksChanged, 1, "the delegate hears of it");
    CHECK([w pickAtRow:album column:TagColumn::Mb] && markShown(w, album), "a worse pick: the warning mark");
    CHECK([w.footerLine isEqualToString:@"2 changes picked, 1 worse"], "and the footer counts it");
    CHECK([w pickAtRow:album column:TagColumn::Discogs] && markShown(w, album) &&
              [w.footerLine isEqualToString:@"2 changes picked, 1 different"],
          "a different pick replaces it, marked too");
    CHECK([w pickAtRow:album column:TagColumn::Current] && !w.model->pick("", "ALBUM") &&
              [cellText(w, album, TagColumn::NewValue) isEqualToString:@""] && !markShown(w, album),
          "a click on Current clears the pick");
    CHECK(![w pickAtRow:album column:TagColumn::Current], "Current again: nothing changes");
    const NSInteger label = [w rowForPath:"" field:"LABEL"];
    CHECK(![w pickAtRow:label column:TagColumn::Mb] && !w.model->pick("", "LABEL"), "no candidate: no pick");
    const NSInteger m4a = [w rowForPath:kT3 field:"TITLE"];
    CHECK(![w pickAtRow:m4a column:TagColumn::Mb] && !w.model->pick(kT3, "TITLE"), "a file that takes no writes: no pick");
    CHECK(![w pickAtRow:[w rowForGroup:@"album"] column:TagColumn::Mb] && ![w pickAtRow:-1 column:TagColumn::Mb] &&
              ![w pickAtRow:9999 column:TagColumn::Mb],
          "a group row or no row: nothing");
    CHECK(![w pickAtRow:artist column:TagColumn::Field] && ![w pickAtRow:artist column:TagColumn::NewValue],
          "Field and New value take no click pick");
    [w blockControls:IntakeTagControlPicks reason:@"Writing tags"];
    CHECK(![w pickAtRow:label column:TagColumn::Discogs] && !w.model->pick("", "LABEL"), "picks blocked by the flow");
    CHECK(!w.allBetterButton.enabled && [w.allBetterButton.toolTip isEqualToString:@"Writing tags"],
          "Pick all better too");
    [w blockControls:IntakeTagControlPicks reason:nil];
    CHECK([w pickAtRow:label column:TagColumn::Discogs], "unblocked");
    [w closeWithoutAsking];
}

static void testTyping() {
    g_context = "typing";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    const NSInteger date = [w rowForPath:"" field:"DATE"];
    CHECK([w beginTypingAtRow:date] && editorOf(w, date) != nil, "typing starts in New value");
    CHECK([editorOf(w, date).string isEqualToString:@""], "starting from the current value (empty here)");
    editorOf(w, date).string = @"2026-03";
    [w.window makeFirstResponder:w.outlineView];
    const TagPick *p = w.model->pick("", "DATE");
    CHECK(p && p->source == TagSource::User && p->value == TagValue({"2026-03"}), "the typed value is a pick");
    CHECK([cellText(w, date, TagColumn::NewValue) isEqualToString:@"2026-03"], "and shows");

    const NSInteger album = [w rowForPath:"" field:"ALBUM"];
    CHECK([w beginTypingAtRow:album] && [editorOf(w, album).string isEqualToString:@"UAT Artist - 05 Proposed"],
          "typing starts from the current value");
    [w.window makeFirstResponder:w.outlineView];
    CHECK(!w.model->pick("", "ALBUM"), "the start text alone picks nothing");
    CHECK([w beginTypingAtRow:album], "again");
    editorOf(w, album).string = @"";
    [w.window makeFirstResponder:w.outlineView];
    p = w.model->pick("", "ALBUM");
    CHECK(p && p->value.empty() && [cellText(w, album, TagColumn::NewValue) isEqualToString:@"(removed)"],
          "an empty value removes the field");
    CHECK([((NSTableCellView *)cellAt(w, album, TagColumn::NewValue)).toolTip hasPrefix:@"(removed)\nTyped"],
          "a typed pick says so");

    const NSInteger artist = [w rowForPath:kT1 field:"ARTIST"];
    CHECK([w beginTypingAtRow:artist], "an artist field");
    editorOf(w, artist).string = @"UAT Artist; Guest";
    [w.window makeFirstResponder:w.outlineView];
    p = w.model->pick(kT1, "ARTIST");
    CHECK(p && p->value == TagValue({"UAT Artist", "Guest"}), "split on \"; \"");
    CHECK([w.rememberNamesLine isEqualToString:@"Saves: Guest, UAT Artist"] ||
              [w.rememberNamesLine isEqualToString:@"Saves: UAT Artist, Guest"],
          "typed artist names are saved too");

    // Looking at a pick's value without changing it keeps the pick.
    const NSInteger albumArtist = [w rowForPath:"" field:"ALBUMARTIST"];
    CHECK([w pickAtRow:albumArtist column:TagColumn::Mb], "a MusicBrainz pick");
    const int heard = d.picksChanged;
    auto untouched = [&] {
        const TagPick *was = w.model->pick("", "ALBUMARTIST");
        return was && was->source == TagSource::Mb && was->value == TagValue({"UAT Artist"}) && !was->applied;
    };
    CHECK([w beginTypingAtRow:albumArtist] && [editorOf(w, albumArtist).string isEqualToString:@"UAT Artist"],
          "typing starts from the pick");
    [w.window makeFirstResponder:w.outlineView];
    CHECK(untouched() && editorOf(w, albumArtist) == nil, "the focus moved on: still MusicBrainz's pick");
    CHECK([w beginTypingAtRow:albumArtist], "again");
    [(NSTextView *)editorOf(w, albumArtist) doCommandBySelector:@selector(insertNewline:)];
    CHECK(untouched() && editorOf(w, albumArtist) == nil, "Return: still MusicBrainz's pick");
    CHECK(cellPicked(w, albumArtist, TagColumn::Mb) && d.picksChanged == heard, "still marked, no change reported");
    CHECK([w beginTypingAtRow:albumArtist], "and changed");
    editorOf(w, albumArtist).string = @"UAT Artist 2";
    [w.window makeFirstResponder:w.outlineView];
    p = w.model->pick("", "ALBUMARTIST");
    CHECK(p && p->source == TagSource::User && p->value == TagValue({"UAT Artist 2"}), "a changed text is a typed pick");
    [w pickAtRow:albumArtist column:TagColumn::Current];

    // The field drops a leading U+FEFF, which is no change by the user.
    const NSInteger marked = [w rowForPath:kT2 field:"TITLE"];
    const std::string withMark = "\xEF\xBB\xBFMarked";
    CHECK(w.model->pickTyped(kT2, "TITLE", withMark) == TagPickStatus::Ok, "a value with a mark");
    CHECK([w beginTypingAtRow:marked] && [editorOf(w, marked).string isEqualToString:@"Marked"], "shown without it");
    [w.window makeFirstResponder:w.outlineView];
    CHECK(w.model->pick(kT2, "TITLE")->value == TagValue({withMark}), "nothing typed: it stays");

    const NSInteger title = [w rowForPath:kT1 field:"TITLE"];
    CHECK([w beginTypingAtRow:title], "Escape test");
    editorOf(w, title).string = @"dropped";
    [(NSTextView *)editorOf(w, title) doCommandBySelector:@selector(cancelOperation:)];
    CHECK(!w.model->pick(kT1, "TITLE") && editorOf(w, title) == nil && !w.closed, "Escape drops the typing, the window stays");

    // A reply while typing waits for the typing to end.
    CHECK([w beginTypingAtRow:title], "typing");
    editorOf(w, title).string = @"Kept";
    [w mergeRelease:releaseFrom(loadEntry("tags.d", "itk_000a0005")) kind:TagReviewModel::MergeKind::Reread];
    CHECK(editorOf(w, title) != nil, "the merge doesn't end the typing");
    [w.window makeFirstResponder:w.outlineView];
    p = w.model->pick(kT1, "TITLE");
    CHECK(p && p->value == TagValue({"Kept"}) && w.model->pick("", "DATE"), "the typing and the earlier picks kept");
    CHECK([cellText(w, [w rowForPath:kT1 field:"TITLE"], TagColumn::NewValue) isEqualToString:@"Kept"],
          "the deferred reload ran");

    CHECK(![w beginTypingAtRow:[w rowForPath:kT3 field:"TITLE"]], "no typing on a file that takes no writes");
    CHECK(![w beginTypingAtRow:[w rowForGroup:@"album"]], "nor on a group row");

    // Apply while typing: the typed value counts.
    CHECK([w beginTypingAtRow:[w rowForPath:"" field:"CATALOGNUMBER"]], "typing before Apply");
    editorOf(w, [w rowForPath:"" field:"CATALOGNUMBER"]).string = @"FX-005";
    [w.applyButton performClick:nil];
    CHECK(w.model->pick("", "CATALOGNUMBER") && d.requests.count == 1 &&
              d.requests.lastObject.integerValue == (NSInteger)IntakeTagRequestApply,
          "Apply commits the typing, then asks the delegate");
    [w closeWithoutAsking];
}

static void testColumnPick() {
    g_context = "column-pick";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    const NSInteger title = [w rowForPath:kT1 field:"TITLE"];
    NSArray<NSMenuItem *> *items = [w columnMenuItemsAtRow:title column:TagColumn::Mb];
    CHECK(items.count == 1 && [items[0].title isEqualToString:@"Use MusicBrainz for TITLE on all tracks"],
          "the right-click item for a source column");
    [g_prompts removeAllObjects];
    [NSApp sendAction:items[0].action to:items[0].target from:items[0]];
    CHECK(g_prompts.count == 0 && w.model->pick(kT1, "TITLE") && w.model->pick(kT2, "TITLE") &&
              !w.model->pick(kT3, "TITLE"),
          "a fully matched source: every writable track picked, no question");
    CHECK([w.footerLine isEqualToString:@"2 changes picked, 1 worse"], "counted");

    items = [w columnMenuItemsAtRow:title column:TagColumn::Discogs];
    CHECK(items.count == 1 && [items[0].title isEqualToString:@"Use Discogs for TITLE on all tracks"], "Discogs");
    g_answer = 1;
    [NSApp sendAction:items[0].action to:items[0].target from:items[0]];
    CHECK(g_prompts.count == 1 && [g_prompts[0].lines isEqualToArray:@[ @"02  02 - Test Track Two" ]] &&
              [g_prompts[0].buttons isEqualToArray:(@[ @"Use Discogs", @"Cancel" ])],
          "a partial source asks first and lists the tracks it leaves out");
    CHECK(w.model->pick(kT1, "TITLE")->source == TagSource::Mb, "Cancel: nothing changes");
    g_answer = 0;
    [NSApp sendAction:items[0].action to:items[0].target from:items[0]];
    CHECK(w.model->pick(kT1, "TITLE")->source == TagSource::Discogs && w.model->pick(kT2, "TITLE")->source == TagSource::Mb,
          "confirmed: the matched track takes Discogs, the other keeps its pick");
    g_answer = 1;
    CHECK([w columnMenuItemsAtRow:[w rowForPath:"" field:"ALBUM"] column:TagColumn::Mb].count == 0,
          "an album row: no column item");
    CHECK([w columnMenuItemsAtRow:title column:TagColumn::Current].count == 0 &&
              [w columnMenuItemsAtRow:title column:TagColumn::NewValue].count == 0,
          "Current and New value: none");
    CHECK([w columnMenuItemsAtRow:[w rowForPath:kT1 field:"DISCNUMBER"] column:TagColumn::Mb].count == 0,
          "a field no track has a candidate for: none");
    [w closeWithoutAsking];
}

static void testKeyboard() {
    g_context = "keyboard";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    const NSInteger artist = [w rowForPath:kT1 field:"ARTIST"];  // mb, discogs, canonical
    select(w, artist);
    CHECK(w.focusColumn == TagColumn::Current && cellFocused(w, artist, TagColumn::Current), "the focus starts on Current");
    key(w, NSRightArrowFunctionKey, 124);
    CHECK(w.focusColumn == TagColumn::Mb && cellFocused(w, artist, TagColumn::Mb) &&
              !cellFocused(w, artist, TagColumn::Current),
          "Right: MusicBrainz, the ring moves");
    key(w, NSRightArrowFunctionKey, 124);
    key(w, NSRightArrowFunctionKey, 124);
    CHECK(w.focusColumn == TagColumn::Canonical, "Right twice: the spelling list");
    key(w, NSRightArrowFunctionKey, 124);
    CHECK(w.focusColumn == TagColumn::Canonical, "nothing further right");
    key(w, NSLeftArrowFunctionKey, 123);
    CHECK(w.focusColumn == TagColumn::Discogs, "Left: Discogs");
    key(w, ' ', 49);
    CHECK(w.model->pick(kT1, "ARTIST") && w.model->pick(kT1, "ARTIST")->source == TagSource::Discogs,
          "Space picks the focused cell");
    const NSInteger number = [w rowForPath:kT2 field:"TRACKNUMBER"];  // mb only
    select(w, number);
    CHECK(!cellFocused(w, artist, TagColumn::Discogs), "the ring leaves the old row");
    key(w, NSLeftArrowFunctionKey, 123);
    CHECK(w.focusColumn == TagColumn::Mb, "Left from Discogs on a row with only MusicBrainz: MusicBrainz");
    key(w, NSLeftArrowFunctionKey, 123);
    key(w, ' ', 49);
    CHECK(w.focusColumn == TagColumn::Current && !w.model->pick(kT2, "TRACKNUMBER"), "Space on Current: no pick");
    key(w, '\r', 36);
    CHECK(editorOf(w, number) != nil, "Return types New value");
    editorOf(w, number).string = @"02";
    [w.window makeFirstResponder:w.outlineView];
    CHECK(w.model->pick(kT2, "TRACKNUMBER") && w.model->pick(kT2, "TRACKNUMBER")->value == TagValue({"02"}), "typed");

    const NSInteger album = [w rowForGroup:@"album"];
    select(w, album);
    key(w, NSLeftArrowFunctionKey, 123);
    CHECK(![w.outlineView isItemExpanded:[w.outlineView itemAtRow:album]], "Left on a group row collapses it");
    key(w, NSRightArrowFunctionKey, 124);
    CHECK([w.outlineView isItemExpanded:[w.outlineView itemAtRow:album]], "Right expands it");
    key(w, ' ', 49);
    CHECK(![w.outlineView isItemExpanded:[w.outlineView itemAtRow:album]], "Space toggles it");
    key(w, '\r', 36);
    CHECK([w.outlineView isItemExpanded:[w.outlineView itemAtRow:album]], "Return too");

    [g_prompts removeAllObjects];
    g_answer = 1;
    key(w, 27, 53);
    CHECK(g_prompts.count == 1 && !w.closed, "Escape asks (picks unapplied); Cancel keeps the window");
    [w closeWithoutAsking];
}

static void testHeaderStates() {
    g_context = "header-states";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    IntakeTagReviewWindow *w = makeWindow(d);
    w.placeholderTitle = @"Find intake record: Some Folder";
    CHECK([w.window.title isEqualToString:@"Find intake record: Some Folder"] &&
              [w.headerLines isEqualToArray:@[ @"Find intake record: Some Folder" ]] && !w.hasRelease,
          "before a release: the placeholder");
    CHECK(!w.applyButton.enabled && !w.previewButton.enabled && !w.allBetterButton.enabled && w.outlineView.numberOfRows == 0,
          "and nothing to do");
    w.headerNote = @"Each read hashes every file again until the first tag write records this folder.";
    CHECK(hasLine(w.headerLines, w.headerNote), "the flow's header note");

    NSMutableDictionary *entry = loadEntry("tags.d", "itk_000a0005");
    entry[@"issues"] = [@[ @"discogs_offline_miss", @"recovery_pending", @"future_issue" ] mutableCopy];
    [w openRelease:releaseFrom(entry)];
    NSArray<NSString *> *lines = w.headerLines;
    CHECK(hasLine(lines, @"Discogs: not in the cache yet") && hasLine(lines, @"future_issue") &&
              hasLine(lines, @"An earlier tag write was interrupted"),
          "issues in words, unknown as given, the interrupted write");
    CHECK(shown(w.finishButton) && w.finishButton.enabled && !shown(w.readAgainButton), "Finish shown");
    CHECK(![w pickAtRow:[w rowForPath:"" field:"ALBUMARTIST"] column:TagColumn::Mb] && !w.allBetterButton.enabled &&
              !w.applyButton.enabled,
          "picks, Pick all better and Apply off while a write is owed");
    [w.finishButton performClick:nil];
    CHECK(d.requests.lastObject.integerValue == (NSInteger)IntakeTagRequestFinish, "Finish asks the delegate");

    entry[@"issues"] = [@[ @"write_in_progress" ] mutableCopy];
    [w mergeRelease:releaseFrom(entry) kind:TagReviewModel::MergeKind::Reread];
    CHECK(shown(w.readAgainButton) && !shown(w.finishButton) && hasLine(w.headerLines, @"A tag write is running on this album"),
          "write_in_progress: Read again, no Finish");
    CHECK([w pickAtRow:[w rowForPath:"" field:"ALBUMARTIST"] column:TagColumn::Mb] && !w.applyButton.enabled,
          "picks kept and allowed, Apply off");
    [w.readAgainButton performClick:nil];
    CHECK(d.requests.lastObject.integerValue == (NSInteger)IntakeTagRequestReadAgain, "Read again asks the delegate");

    entry[@"issues"] = [@[] mutableCopy];
    entry[@"choices"] = [@{
        @"by" : @"user", @"made_at" : @"2026-12-09T10:00:00Z", @"applied_at" : [NSNull null], @"stale" : @YES,
        @"releases" : @{@"mb" : @"bbbbbbbb-0000-4000-8000-000000000005", @"discogs" : [NSNull null]},
        @"changes" : @[ @{@"path" : [NSNull null], @"field" : @"DATE", @"source" : @"mb", @"value" : @[ @"2026-03-01" ]} ]
    } mutableCopy];
    [w mergeRelease:releaseFrom(entry) kind:TagReviewModel::MergeKind::Reread];
    CHECK(hasLine(w.headerLines, @"Stored picks were made for another release; check them"), "the stale line");
    CHECK(shown(w.clearButton), "stored picks: Clear shown");
    [w.clearButton performClick:nil];
    CHECK(d.requests.lastObject.integerValue == (NSInteger)IntakeTagRequestClear, "Clear asks the delegate");

    w.liveStatus = @"placing";
    CHECK(hasLine(w.headerLines, @"The status changed from proposed to placing since this window opened"),
          "a status change since the window opened");
    w.liveStatus = @"proposed";
    CHECK(!hasLine(w.headerLines, @"The status changed from proposed to placing since this window opened"), "and back");

    // The release pull-down.
    NSMenuItem *current = [w.mbPopup itemAtIndex:1], *other = [w.mbPopup itemAtIndex:2];
    CHECK(current.state == NSControlStateValueOn && other.state == NSControlStateValueOff &&
              [other.title isEqualToString:@"05 Proposed (Deluxe) (2026, Digital Media, 4 tracks)"],
          "the alternatives, the shown one checked");
    [w.mbPopup selectItemAtIndex:1];
    [NSApp sendAction:w.mbPopup.action to:w.mbPopup.target from:w.mbPopup];
    CHECK(d.switches.count == 0, "choosing the shown release does nothing");
    [w.mbPopup selectItemAtIndex:2];
    [NSApp sendAction:w.mbPopup.action to:w.mbPopup.target from:w.mbPopup];
    CHECK(d.switches.count == 1 && [d.switches[0] isEqualToString:@"mb bbbbbbbb-0000-4000-8000-000000000005"],
          "another one asks the delegate to switch");
    [w blockControls:IntakeTagControlSwitchRelease reason:@"Looking up"];
    CHECK(!w.mbPopup.enabled, "a switch blocked while a call runs");
    [w closeWithoutAsking];

    // A library album: Write tags, Undo.
    NSMutableDictionary *lib = loadEntry("tags.d", "itk_000a0009");
    lib[@"undo"] = [@[
        @{@"undo_id" : @"u-1", @"ts" : @"2026-12-01T10:00:00Z", @"state" : @"done", @"tag_changes" : @3},
        @{@"undo_id" : @"u-2", @"ts" : @"2026-12-02T10:00:00Z", @"state" : @"undone", @"tag_changes" : @1},
    ] mutableCopy];
    IntakeTagReviewWindow *lw = openWindow(d, lib);
    CHECK([lw.window.title hasPrefix:@"Edit library tags: "], "the library title");
    CHECK([lw.applyButton.title isEqualToString:@"Write tags"], "Apply writes after placement");
    CHECK(shown(lw.undoPopup) && lw.undoPopup.numberOfItems == 2 &&
              [[lw.undoPopup itemAtIndex:1].title isEqualToString:@"2026-12-01T10:00:00Z, 3 tag changes"],
          "Undo lists the done records");
    [lw.undoPopup selectItemAtIndex:1];
    [NSApp sendAction:lw.undoPopup.action to:lw.undoPopup.target from:lw.undoPopup];
    CHECK(d.undos.count == 1 && [d.undos[0] isEqualToString:@"u-1"], "choosing one asks the delegate");
    [lw closeWithoutAsking];
}

static void testRequestsAndBlocks() {
    g_context = "requests";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    [w.applyButton performClick:nil];
    [w.previewButton performClick:nil];
    CHECK(d.requests.count == 0, "disabled buttons ask nothing");
    [w.allBetterButton performClick:nil];
    [w pickAtRow:[w rowForPath:"" field:"ALBUMARTIST"] column:TagColumn::Mb];
    [w.previewButton performClick:nil];
    [w.applyButton performClick:nil];
    CHECK([d.requests isEqualToArray:(@[ @((NSInteger)IntakeTagRequestAllBetter), @((NSInteger)IntakeTagRequestPreview), @((NSInteger)IntakeTagRequestApply) ])],
          "Pick all better, Preview, Apply");
    [w blockControls:IntakeTagControlApply | IntakeTagControlPreview reason:@"Another intake command is running"];
    CHECK(!w.applyButton.enabled && [w.applyButton.toolTip isEqualToString:@"Another intake command is running"] &&
              !w.previewButton.enabled,
          "blocked, with the reason as the tooltip");
    [w blockControls:IntakeTagControlApply reason:nil];
    CHECK(w.applyButton.enabled && !w.previewButton.enabled, "unblocked one by one");
    [w blockControls:IntakeTagControlAll reason:nil];
    CHECK(w.previewButton.enabled, "all unblocked");
    [w.rememberBox performClick:nil];
    CHECK(w.rememberArtist, "the spelling checkbox read for --remember-artist");
    [w pickAtRow:[w rowForPath:"" field:"ALBUMARTIST"] column:TagColumn::Current];
    CHECK(!w.rememberArtist && !w.rememberBox.enabled, "no artist pick: off");
    [w closeWithoutAsking];
}

static void testProgressAndNotice() {
    g_context = "progress-notice";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    __block NSTimeInterval now = 112;
    w.clock = ^NSTimeInterval {
        return now;
    };
    [w showProgress:@"Reading the files…" detail:nil startedAt:100 stoppable:YES];
    CHECK([w.progressLine isEqualToString:@"Reading the files… 0:12"] && shown(w.stopButton), "the progress line, Stop");
    CHECK(hasLine(w.headerLines, @"Reading the files… 0:12"), "in the header");
    now = 172;
    [w tickProgress];
    CHECK([w.progressLine isEqualToString:@"Reading the files… 1:12"], "ticking");
    [w setProgressNote:@"Reading the files is taking longer than usual; still waiting (up to 5 min)"];
    CHECK([w.progressNoteLine hasPrefix:@"Reading the files is taking longer"], "the 60 s line");
    [w.stopButton performClick:nil];
    CHECK(d.requests.lastObject.integerValue == (NSInteger)IntakeTagRequestStop, "Stop asks the delegate");
    [w showProgress:@"Writing tags…" detail:@"(a library write takes a few minutes)" startedAt:100 stoppable:NO];
    CHECK([w.progressLine isEqualToString:@"Writing tags… 1:12 (a library write takes a few minutes)"] &&
              !shown(w.stopButton),
          "a write: its detail, no Stop");
    [w hideProgress];
    CHECK(w.progressLine == nil && w.progressNoteLine == nil, "hidden, its note too");

    IntakeTagNotice *n = [IntakeTagNotice noticeWithText:@"This album was placed after the comparison was opened. "
                                                         @"Nothing was stored or written."
                                                   error:YES];
    n.detail = @"E_BAD_STATUS: placed";
    n.lines = @[ @"TITLE on 02: the file's value changed", @"ALBUM: not a field at this level" ];
    n.buttonTitle = @"Reopen the comparison";
    n.buttonRequest = IntakeTagRequestReopen;
    [w showNotice:n];
    CHECK([w.noticeLine hasPrefix:@"This album was placed"], "the notice line");
    CHECK([w.noticeLinesText isEqualToString:@"TITLE on 02: the file's value changed\nALBUM: not a field at this level"],
          "its listed rows");
    CHECK(w.noticeDetailText == nil && shown(w.detailToggle), "the CLI's msg under a closed disclosure");
    [w.detailToggle performClick:nil];
    CHECK([w.noticeDetailText isEqualToString:@"E_BAD_STATUS: placed"], "opened");
    CHECK(shown(w.noticeButton) && [w.noticeButton.title isEqualToString:@"Reopen the comparison"], "its button");
    [w.noticeButton performClick:nil];
    CHECK(d.requests.lastObject.integerValue == (NSInteger)IntakeTagRequestReopen, "which asks the delegate");
    [w showNotice:[IntakeTagNotice noticeWithText:@"No better values to pick" error:NO]];
    CHECK([w.noticeLine isEqualToString:@"No better values to pick"] && w.noticeLinesText == nil &&
              !shown(w.detailToggle) && !shown(w.noticeButton),
          "a plain note");
    [w showNotice:nil];
    CHECK(w.noticeLine == nil, "no notice");

    [g_prompts removeAllObjects];
    NSData *bytes = [NSData
        dataWithContentsOfFile:[NSString stringWithFormat:@"%s/mock-cli/scenarios/tags/responses/tag-apply.dry-run.d/"
                                                          @"itk_000a0005.json",
                                                          testsDir().c_str()]];
    id json = bytes ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil] : nil;
    [w showPreview:parseTagApplyReply(jsonOf(json))];
    CHECK(g_prompts.count == 1 && [g_prompts[0].message isEqualToString:@"Preview: 2 changes"] &&
              [g_prompts[0].lines isEqualToArray:(@[
                  @"ALBUMARTIST: (empty) → UAT Artist (2 files)", @"ARTIST on 01  01 - Test Track One: (empty) → UAT Artist"
              ])] &&
              [g_prompts[0].buttons isEqualToArray:@[ @"OK" ]],
          "the preview: its lines in a prompt");
    [w closeWithoutAsking];
}

static void testMergeKeepsState() {
    g_context = "merge";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.offline.d", "itk_000a0005"));
    NSString *t1 = [NSString stringWithFormat:@"track:%s", kT1.c_str()];
    [w.outlineView collapseItem:[w.outlineView itemAtRow:[w rowForGroup:t1]]];
    [w.outlineView expandItem:[w.outlineView itemAtRow:[w rowForGroup:@"ids"]]];
    const NSInteger date = [w rowForPath:"" field:"DATE"];
    CHECK([w beginTypingAtRow:date], "a typed pick before the online reply");
    editorOf(w, date).string = @"2026";
    [w.window makeFirstResponder:w.outlineView];
    select(w, [w rowForPath:"" field:"LABEL"]);
    [w mergeRelease:releaseFrom(loadEntry("tags.d", "itk_000a0005")) kind:TagReviewModel::MergeKind::Reread];
    CHECK(w.model->pick("", "DATE") && w.model->pick("", "DATE")->value == TagValue({"2026"}), "the pick survives the merge");
    CHECK(![w.outlineView isItemExpanded:[w.outlineView itemAtRow:[w rowForGroup:t1]]] &&
              [w.outlineView isItemExpanded:[w.outlineView itemAtRow:[w rowForGroup:@"ids"]]],
          "groups stay as the user left them");
    CHECK(w.outlineView.selectedRow == [w rowForPath:"" field:"LABEL"], "the selection stays on its row");
    [w closeWithoutAsking];

    // Above 30 tracks the track groups start collapsed.
    NSMutableDictionary *big = loadEntry("tags.d", "itk_000a0005");
    NSMutableArray *tracks = big[@"tracks"];
    NSDictionary *one = tracks[0];
    [tracks removeAllObjects];
    for (int i = 1; i <= 31; i++) {
        NSMutableDictionary *t = [one mutableCopy];
        t[@"path"] = [NSString stringWithFormat:@"%02d - Track.wav", i];
        t[@"track"] = @(i);
        [tracks addObject:t];
    }
    big[@"not_writable"] = [@[] mutableCopy];
    IntakeTagReviewWindow *bw = openWindow(d, big);
    NSString *first = @"track:01 - Track.wav";
    CHECK([bw rowForGroup:first] >= 0 && ![bw.outlineView isItemExpanded:[bw.outlineView itemAtRow:[bw rowForGroup:first]]],
          "31 tracks: their groups collapsed");
    CHECK([bw.outlineView isItemExpanded:[bw.outlineView itemAtRow:[bw rowForGroup:@"album"]]], "Album still expanded");
    [bw closeWithoutAsking];
}

static void testMixedRow() {
    g_context = "mixed row";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    auto mixed = [](const char *dir) {
        NSMutableDictionary *entry = loadEntry(dir, "itk_000a0005");
        for (NSMutableDictionary *f in entry[@"album"]) {
            if (![f[@"field"] isEqualToString:@"ALBUM"]) continue;
            f[@"current"] = @[
                @{@"value" : @[ @"One Album" ], @"paths" : @[ NS(kT1), NS(kT2) ]},
                @{@"value" : @[], @"paths" : @[ NS(kT3) ]},
            ];
        }
        return entry;
    };
    IntakeTagReviewWindow *w = openWindow(d, mixed("tags.d"));
    NSOutlineView *o = w.outlineView;
    const NSInteger rows = o.numberOfRows;
    const NSInteger album = [w rowForPath:"" field:"ALBUM"];
    id item = [o itemAtRow:album];
    CHECK([cellText(w, album, TagColumn::Current) isEqualToString:@"2 values"], "the files disagree");
    CHECK([o isExpandable:item] && ![o isItemExpanded:item], "its row can be expanded, collapsed at first");
    CHECK(!NSIsEmptyRect([o frameOfOutlineCellAtRow:album]), "with a disclosure");
    CHECK(![o isExpandable:[o itemAtRow:[w rowForPath:"" field:"DATE"]]] &&
              ![o isExpandable:[o itemAtRow:[w rowForPath:kT1 field:"TITLE"]]],
          "a field whose files agree, a track's field: not");
    [o expandItem:item];
    CHECK_EQ(o.numberOfRows, rows + 2, "one line per value");
    CHECK([cellText(w, album + 1, TagColumn::Field) isEqualToString:NS("2 files: " + kT1 + ", " + kT2)] &&
              [cellText(w, album + 1, TagColumn::Current) isEqualToString:@"One Album"],
          "the files and their value");
    CHECK([cellText(w, album + 2, TagColumn::Field) isEqualToString:NS(kT3)] &&
              [cellText(w, album + 2, TagColumn::Current) isEqualToString:@"(empty)"],
          "the file without the field");
    CHECK([((NSTableCellView *)cellAt(w, album + 1, TagColumn::Field)).toolTip isEqualToString:NS(kT1 + "\n" + kT2)],
          "the files in the tooltip");
    CHECK(cellAt(w, album + 1, TagColumn::Mb) == nil && cellAt(w, album + 1, TagColumn::NewValue) == nil,
          "nothing under the sources and New value");

    // Only shown: no picks, no typing, no menu.
    CHECK(![w pickAtRow:album + 1 column:TagColumn::Current] && ![w pickAtRow:album + 1 column:TagColumn::Mb] &&
              ![w beginTypingAtRow:album + 1] && [w columnMenuItemsAtRow:album + 1 column:TagColumn::Mb].count == 0,
          "a value's line takes no pick");
    select(w, album + 1);
    key(w, ' ', 49);
    key(w, '\r', 36);
    CHECK(w.model->picks().empty() && d.requests.count == 0 && !w.closed, "Space and Return do nothing there");
    CHECK([w pickAtRow:album column:TagColumn::Mb], "the field's own row still takes one");
    CHECK([o isItemExpanded:[o itemAtRow:album]], "and stays expanded");

    // Kept over a reply and over its group's collapse.
    select(w, album + 2);
    [w mergeRelease:releaseFrom(mixed("tags.offline.d")) kind:TagReviewModel::MergeKind::Reread];
    CHECK([o isItemExpanded:[o itemAtRow:[w rowForPath:"" field:"ALBUM"]]] && o.selectedRow == album + 2,
          "expanded and selected after a reply");
    [o collapseItem:[o itemAtRow:[w rowForGroup:@"album"]]];
    [w mergeRelease:releaseFrom(mixed("tags.d")) kind:TagReviewModel::MergeKind::Reread];
    CHECK([w rowForPath:"" field:"ALBUM"] == -1, "the Album group collapsed");
    [o expandItem:[o itemAtRow:[w rowForGroup:@"album"]]];
    CHECK([o isItemExpanded:[o itemAtRow:[w rowForPath:"" field:"ALBUM"]]], "expanded again with its group");

    // The keyboard: Option and the arrows, as in any outline.
    select(w, [w rowForPath:"" field:"ALBUM"]);
    key(w, NSLeftArrowFunctionKey, 123, NSEventModifierFlagOption);
    CHECK(![o isItemExpanded:[o itemAtRow:album]], "Option+Left collapses it");
    key(w, NSRightArrowFunctionKey, 124, NSEventModifierFlagOption);
    CHECK([o isItemExpanded:[o itemAtRow:album]], "Option+Right expands it");

    // The files agree again: an ordinary row.
    [w mergeRelease:releaseFrom(loadEntry("tags.d", "itk_000a0005")) kind:TagReviewModel::MergeKind::Reread];
    CHECK(![o isExpandable:[o itemAtRow:[w rowForPath:"" field:"ALBUM"]]] && o.numberOfRows == rows,
          "agreeing files: no lines");
    [w closeWithoutAsking];
}

static void testClosing() {
    g_context = "closing";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    [w.window setFrame:NSMakeRect(40, 60, 900, 520) display:NO];
    const NSRect frame = w.window.frame;
    [g_prompts removeAllObjects];
    [w requestClose];
    CHECK(w.closed && g_prompts.count == 0 && d.closes == 1, "no unapplied picks: closes without asking");
    CHECK(w.outlineView.delegate == nil && w.outlineView.dataSource == nil && w.window.delegate == nil,
          "delegate and data source cleared");
    [w requestClose];
    [w closeWithoutAsking];
    CHECK(d.closes == 1, "one close callback");

    IntakeTagReviewWindow *w2 = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    CHECK(NSEqualRects(w2.window.frame, frame), "the next window takes the session's frame");
    [w2 pickAtRow:[w2 rowForPath:"" field:"ALBUMARTIST"] column:TagColumn::Mb];
    g_answer = 1;
    [w2.closeButton performClick:nil];
    CHECK(!w2.closed && g_prompts.count == 1 && [g_prompts[0].buttons isEqualToArray:(@[ @"Discard and close", @"Cancel" ])] &&
              [g_prompts[0].info hasPrefix:@"1 picked change is not stored or written"],
          "unapplied picks: Close asks; Cancel keeps the window");
    [w2.window performClose:nil];
    CHECK(!w2.closed && g_prompts.count == 2, "the close box asks too");
    g_answer = 0;
    [w2 requestClose];
    CHECK(w2.closed && d.closes == 2, "Discard closes");
    g_answer = 1;

    IntakeTagReviewWindow *w3 = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    [w3 pickAtRow:[w3 rowForPath:"" field:"ALBUMARTIST"] column:TagColumn::Mb];
    [g_prompts removeAllObjects];
    [w3 closeWithoutAsking];
    CHECK(w3.closed && g_prompts.count == 0 && d.closes == 3, "quit: closes without asking");

    // An applied (stored) pick is not unapplied.
    NSMutableDictionary *stored = loadEntry("tags.d", "itk_000a0005");
    stored[@"choices"] = [@{
        @"by" : @"user", @"made_at" : @"2026-12-09T10:00:00Z", @"applied_at" : [NSNull null], @"stale" : @NO,
        @"releases" : @{@"mb" : @"aaaaaaaa-0000-4000-8000-000000000005", @"discogs" : @"1005"},
        @"changes" : @[ @{@"path" : [NSNull null], @"field" : @"DATE", @"source" : @"mb", @"value" : @[ @"2026-03-01" ]} ]
    } mutableCopy];
    IntakeTagReviewWindow *w4 = openWindow(d, stored);
    const NSInteger date = [w4 rowForPath:"" field:"DATE"];
    CHECK([cellText(w4, date, TagColumn::NewValue) isEqualToString:@"2026-03-01"] && cellPicked(w4, date, TagColumn::Mb),
          "stored picks show as picks");
    NSTableCellView *dateNew = cellAt(w4, date, TagColumn::NewValue);
    CHECK([dateNew.textField.textColor isEqual:[NSColor secondaryLabelColor]] &&
              [dateNew.toolTip containsString:@"Stored with the album"],
          "in grey, the tooltip says they are stored");
    [w4 requestClose];
    CHECK(w4.closed && g_prompts.count == 0, "stored picks only: no prompt");

    // Un-picking the one stored change is one change.
    IntakeTagReviewWindow *w5 = openWindow(d, stored);
    [w5 pickAtRow:[w5 rowForPath:"" field:"DATE"] column:TagColumn::Current];
    g_answer = 1;
    [w5 requestClose];
    CHECK(!w5.closed && g_prompts.count == 1 && [g_prompts[0].info hasPrefix:@"1 picked change is not stored or written. It is"],
          "one un-picked stored change, in the singular");
    [w5 closeWithoutAsking];
}

static void testClosingDuringWrite() {
    g_context = "closing during a write";
    TagWindowTestDelegate *d = [[TagWindowTestDelegate alloc] init];
    g_answer = 1;
    // Apply writes every pick: nothing is lost, by Close and by the close box.
    for (int box = 0; box < 2; box++) {
        IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
        [w pickAtRow:[w rowForPath:"" field:"ALBUMARTIST"] column:TagColumn::Mb];
        w.runningWrite = TagRunningWrite::Apply;
        [g_prompts removeAllObjects];
        if (box) [w.window performClose:nil];
        else [w requestClose];
        CHECK(w.closed && g_prompts.count == 0, "the picks are being written: closes without asking");
    }

    // A pick Apply leaves out (its file stopped taking writes).
    IntakeTagReviewWindow *w = openWindow(d, loadEntry("tags.d", "itk_000a0005"));
    [w pickAtRow:[w rowForPath:"" field:"ALBUMARTIST"] column:TagColumn::Mb];
    CHECK(w.model->pickTyped(kT1, "TITLE", "Typed") == TagPickStatus::Ok, "a typed pick");
    NSMutableDictionary *locked = loadEntry("tags.d", "itk_000a0005");
    locked[@"not_writable"] = @[ @{@"path" : NS(kT1), @"reason" : @"unreadable"}, @{@"path" : NS(kT3), @"reason" : @"fsha1_key"} ];
    [w mergeRelease:releaseFrom(locked) kind:TagReviewModel::MergeKind::Reread];
    [g_prompts removeAllObjects];
    w.runningWrite = TagRunningWrite::Apply;
    [w requestClose];
    CHECK(!w.closed && g_prompts.count == 1 &&
              [g_prompts[0].message isEqualToString:@"Close without applying all picked changes?"] &&
              [g_prompts[0].info isEqualToString:@"1 picked change is not part of the running tag write. "
                                                 @"It is lost when the window closes."],
          "only the pick left out is called lost");
    // Undo, Clear and Finish write no picks.
    w.runningWrite = TagRunningWrite::Other;
    [w requestClose];
    CHECK(!w.closed && g_prompts.count == 2 &&
              [g_prompts[1].info isEqualToString:@"2 picked changes are not part of the running tag write. "
                                                 @"They are lost when the window closes."],
          "another write: every unapplied pick");
    // The write ended without applying them (a failure).
    w.runningWrite = TagRunningWrite::None;
    [w requestClose];
    CHECK(!w.closed && g_prompts.count == 3 &&
              [g_prompts[2].message isEqualToString:@"Close without applying the picked changes?"] &&
              [g_prompts[2].info isEqualToString:@"2 picked changes are not stored or written. "
                                                 @"They are lost when the window closes."],
          "after the write: the usual prompt");
    [w closeWithoutAsking];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        g_prompts = [NSMutableArray array];
        testLayout();
        testColumnsFollowSources();
        testPicks();
        testTyping();
        testColumnPick();
        testKeyboard();
        testHeaderStates();
        testRequestsAndBlocks();
        testProgressAndNotice();
        testMergeKeepsState();
        testMixedRow();
        testClosing();
        testClosingDuringWrite();
    }
    TEST_MAIN_END();
}
