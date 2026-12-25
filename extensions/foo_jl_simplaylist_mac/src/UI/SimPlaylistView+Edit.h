//
//  SimPlaylistView+Edit.h
//  foo_simplaylist_mac
//
//  In-place tag editing in List and Rows (S47): the open field and the press that gave the view the focus, and the entry
//  points SimPlaylistView.mm calls, implemented in SimPlaylistView+Edit.mm. core/simplaylist/TagEditSession.h has which
//  text a click edits, LinkSession.h its wait; docs/TAG_EDITING.md has the whole path.
//
//  - A click on the text of the track that was the only one selected waits as a link's click does, in the same wait. Then
//    the delegate is asked for the tag, and the field opens.
//  - Return, or leaving the field, saves; Esc cancels; and what the user didn't do, such as another playlist or the
//    track's going, closes the field with nothing saved.
//
//  SDK-free, as the view is.
//

#pragma once

#import "SimPlaylistView.h"
#import "SimPlaylistTagEdit.h"
#import "SimPlaylistView+Links.h"
#include "simplaylist/TagEditSession.h"

#include <cstdint>

NS_ASSUME_NONNULL_BEGIN

// The field over a cell. It has a field editor of its own, with its own undo and none of the substitutions macOS can make
// while typing, so what is saved is what was typed.
@interface SimPlaylistTagField : NSTextField
// Whether typing goes to it.
@property (nonatomic, readonly) BOOL hasFocus;
@end

namespace simplaylist {

struct EditState : TagEditSession {
    NSInteger focusingPress = -1;  // the event number of the press that gave the view the focus, -1 for none
    // The open field.
    SimPlaylistTagField *_Nullable field = nil;
    SimPlaylistTagEdit *_Nullable edit = nil;
    uint64_t away = 0;  // times the view left its window or was hidden: a save waiting for its turn is then dropped
};

}  // namespace simplaylist

@interface SimPlaylistView () {
@public  // Tests/SimPlaylistViewEditTests.mm and the probe read it
    simplaylist::EditState _edit;
}
@end

@interface SimPlaylistView (Edit)

// The view took the focus: by a press, which then only focuses it, as Finder's first click in a list does.
- (void)edit_becameFirstResponder;
// The event number of the press being handled, -1 when there is none.
- (NSInteger)edit_currentPress;

// A press, before it changes the selection; and any press in the view, or a drop on it, while the field is open: the user
// has left it, so it saves.
- (void)edit_pressedAt:(NSPoint)inWindow event:(NSEvent *)event;
- (void)edit_userLeft;

// The editable text at a point, where a click counts; none for no text and for a column that shows no one tag. In Rows a
// column's slot with no text in it counts too, all of it.
- (simplaylist::TextPlace)edit_placeAt:(NSPoint)point;

// The delegate is asked for a clicked text's tag.
- (void)edit_askForColumn:(NSString *)columnId pattern:(NSString *)pattern index:(NSInteger)index serial:(uint64_t)serial;

// The open field, after the document's size, its layout or its columns changed: placed again, or closed when its row has
// gone. And closed when the track there is another now, or its texts are other columns'.
- (void)edit_placeField;
- (void)edit_tracksMayHaveChanged;
- (void)edit_columnsChangedFrom:(nullable NSArray<ColumnDefinition *> *)before
                             to:(nullable NSArray<ColumnDefinition *> *)after
                        inStyle:(NSInteger)style;
// Nothing saved. -closeTagEdit's, too.
- (void)edit_cancel;

@end

NS_ASSUME_NONNULL_END
