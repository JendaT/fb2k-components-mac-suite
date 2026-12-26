//
//  ListInput.h
//  foo_simplaylist_mac
//
//  What presses, keys, commands and the wheel do in List and Rows, and in Grid where GridViewModel leaves them to List: with
//  no albums, and on the open album's tracks.
//
//  In which order a view asks:
//  - A press: the tag being edited ends, a clicked link's wait too (LinkSession::sawEvent, dropPressed); Grid's press, which
//    may take it; the places under the mouse are noted (TagEditSession::press, LinkSession::press), as the selection from
//    before the press counts; press here. A secondary press is the same, with menuPress and no places.
//  - A move with the button down, until a drag is on: isDragDistance; LinkSession::dragBegan; dragBegins here, whose answer
//    is the view's dragging (LinkHost) from there on. If the system then starts no drag, it is no longer.
//  - The release: Grid's; release here; LinkSession::release.
//  - The end of a drag, which takes the release: not dragging any more, and SelectionModel::dropPress.
//  - A key: LinkSession::sawEvent; the commands, which a menu may have first; Grid's keys; key here.
//

#pragma once

#include "common/Input.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/SelectionHost.h"
#include "simplaylist/WheelRoute.h"

#include <cstdint>
#include <optional>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// The view, as ListInput needs it. The answers say whether the key was for them.
class ListHost : public SelectionHost {
public:
    virtual DisplayStyle style() const = 0;
    virtual double groupColumn() const = 0;            // its width, 0 while there is none
    virtual double visibleHeight() const = 0;
    virtual int64_t rowAt(Point at) const = 0;         // -1 for none; at in the document
    virtual Rect rowBox(int64_t row) const = 0;

    virtual void activate(int64_t index) = 0;
    virtual void playPause() = 0;
    virtual void queueSelected() = 0;
    virtual void removeSelected() = 0;
    virtual bool takesDelete(const KeyInput &key) = 0; // a playlist that gives up no track by a key. Backspace too, where it removes nothing
    virtual bool showInBrowser(int64_t focus) = 0;
    virtual bool showSource(int step) = 0;             // the Browser's previous or next source
    virtual bool upToField() = 0;                      // to the search field above the rows
    virtual void resizeGroupColumn(double width) = 0;
};

enum class ListCommand { Undo, Redo, Find, FindNext, FindPrevious, Back };   // Back: in the Browser (S52)

// What differs from one system to the other. The Mac's.
struct ListKeys {
    struct Command {
        ListCommand does = ListCommand::Undo;
        char letter = 0;        // a small one, or 0 for key
        unsigned modifiers = 0; // these and no others
        Key key = Key::Character;
    };
    bool backspaceRemoves = true;
    unsigned showInBrowser = ModAlt;         // with Return
    unsigned resizeColumn = ModMacControl;   // with the wheel
    std::vector<Command> commands = {{ListCommand::Undo, 'z', ModPrimary},     {ListCommand::Redo, 'z', ModPrimary | ModShift},
                                     {ListCommand::Find, 'f', ModPrimary},     {ListCommand::FindNext, 'g', ModPrimary},
                                     {ListCommand::FindPrevious, 'g', ModPrimary | ModShift}, {ListCommand::Back, '[', ModPrimary}};
};

// moved: from the press, in the window, so that a scroll in between doesn't count. Less is a click with an unsteady hand.
bool isDragDistance(Point moved);

// Over the group column, whose covers stand for their whole groups.
bool inGroupColumn(const ListHost &host, Point at);
// The track a menu there is about: the row's, or its group's first on a heading and in the group column. -1 for an estimated
// group, an empty row and no row. GridViewModel has Grid's.
int64_t clickedIndex(const ListHost &host, Point at);

// A press or a menu there that is a note's and no track's or album's: which, by the layout's number of it. In the group
// column beside a note among an album's own rows it is the album's, as on any of them.
inline constexpr int64_t kBetweenAlbums = -1;   // beside one between two albums: nobody's
std::optional<int64_t> notePressed(const ListHost &host, Point at);

void selectIndex(SelectionHost &host, int64_t index, bool extend);
// By rows, over those without a track. Scrolls to where it comes to.
void moveFocus(ListHost &host, int64_t rows, bool extend);
void selectAll(SelectionHost &host);

class ListInput {
public:
    explicit ListInput(ListKeys keys = {}) : m_keys(std::move(keys)) {}

    // Not for a secondary press: that is menuPress, and then the menu with clickedIndex.
    static void press(ListHost &host, const PointerInput &input);
    static void menuPress(ListHost &host, Point at);
    // The mouse has gone isDragDistance: false with nothing selected, and then it is no drag.
    static bool dragBegins(ListHost &host);
    static void release(ListHost &host, int clicks);

    std::optional<ListCommand> command(const KeyInput &input) const;
    // False: the key is another's.
    bool key(ListHost &host, const KeyInput &input) const;
    // dy above 0 is towards the list's end, which makes the group column narrower. False: the view scrolls.
    bool wheel(ListHost &host, WheelPhase phase, const WheelInput &input);

private:
    ListKeys m_keys;
    WheelRoute m_route;
};

JL_COMPONENT_END
