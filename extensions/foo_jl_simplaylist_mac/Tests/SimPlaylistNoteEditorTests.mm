//
//  SimPlaylistNoteEditorTests.mm
//  foo_simplaylist_mac
//
//  The note's dialog (SimPlaylistNoteEditor.h), never run: what it starts with, when Save is on, Return and Option+Return in
//  the text, and the styles, one of a later version's kept. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistNoteEditor.mm
// TEST_FRAMEWORKS: AppKit

#import "../src/UI/SimPlaylistNoteEditor.h"
#include "simplaylist/NoteLook.h"
#include "simplaylist/PlaylistNotes.h"
#import "TestHarness.h"

// Counts the presses of Save.
@interface NoteSaveTarget : NSObject
@property (nonatomic) NSInteger presses;
@end

@implementation NoteSaveTarget
- (void)pressed:(id)sender {
    _presses++;
}
@end

namespace {

SimPlaylistNoteEditor *editor(NSString *text, NSString *style = @"plain", NSString *problem = nil) {
    return [[SimPlaylistNoteEditor alloc] initWithTitle:@"Add Note" text:text style:style problem:problem];
}

BOOL saveIsOn(SimPlaylistNoteEditor *of) {
    return of.alert.buttons.firstObject.enabled;
}

void type(SimPlaylistNoteEditor *into, NSString *text) {
    into.textView.string = text;
    [into.textView didChangeText];
}

void testText() {
    g_context = "text";
    SimPlaylistNoteEditor *fresh = editor(@"");
    CHECK(!saveIsOn(fresh), "an empty note can't be saved");
    type(fresh, @" \n\t");
    CHECK(!saveIsOn(fresh), "nor a blank one");
    type(fresh, @"Keep");
    CHECK(saveIsOn(fresh), "a text can");
    CHECK([fresh.text isEqualToString:@"Keep"], "and is what the dialog answers");
    NSString *longest = [@"" stringByPaddingToLength:jl::simplaylist::kMaxNoteLength withString:@"\u017E" startingAtIndex:0];
    type(fresh, longest);
    CHECK(saveIsOn(fresh), "the longest text, counted in characters");
    type(fresh, [longest stringByAppendingString:@"x"]);
    CHECK(!saveIsOn(fresh), "one more is too long");

    SimPlaylistNoteEditor *known = editor(@"First\nSecond", @"plain", @"It was not saved.");
    CHECK([known.text isEqualToString:@"First\nSecond"], "a note's own text");
    CHECK(saveIsOn(known), "can be saved as it is");
    CHECK([known.alert.informativeText isEqualToString:@"It was not saved."], "the problem is shown");
}

void testKeys() {
    g_context = "keys";
    SimPlaylistNoteEditor *of = editor(@"Keep");
    NoteSaveTarget *target = [[NoteSaveTarget alloc] init];
    of.alert.buttons.firstObject.target = target;
    of.alert.buttons.firstObject.action = @selector(pressed:);
    of.textView.selectedRange = NSMakeRange(4, 0);
    [of.textView doCommandBySelector:@selector(insertNewline:)];
    CHECK_EQ(target.presses, 1, "Return saves");
    CHECK([of.text isEqualToString:@"Keep"], "and adds no line");
    [of.textView doCommandBySelector:@selector(insertNewlineIgnoringFieldEditor:)];
    CHECK([of.text isEqualToString:@"Keep\n"], "Option+Return adds one");
    CHECK_EQ(target.presses, 1, "and saves nothing");
    type(of, @"");
    [of.textView doCommandBySelector:@selector(insertNewline:)];
    CHECK_EQ(target.presses, 1, "Return saves no empty note");
}

void testStyles() {
    g_context = "styles";
    for (const jl::simplaylist::NoteStyle &style : jl::simplaylist::noteStyles()) {
        CHECK([editor(@"x", @(style.name)).style isEqualToString:@(style.name)], "the note's style is picked");
    }
    SimPlaylistNoteEditor *of = editor(@"x", @"sparkling");
    CHECK([of.style isEqualToString:@"sparkling"], "one of a later version stays");
    CHECK_EQ(of.stylePopUp.numberOfItems, 7, "beside ours");
    [of.stylePopUp selectItemAtIndex:1];
    CHECK([of.style isEqualToString:@"sticky"], "until another is picked");
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testText();
        testKeys();
        testStyles();
    }
    TEST_MAIN_END();
}
