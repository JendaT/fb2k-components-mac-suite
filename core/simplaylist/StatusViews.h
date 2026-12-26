#pragma once
#include "common/Drawing.h"
#include "simplaylist/StatusLineModel.h"
JL_COMPONENT_BEGIN(simplaylist)
namespace status {

// What the status pill and the list it opens show, from their own top left corners. StatusLineModel.h decides what they
// are given.

enum class Tint { Text, SecondaryText, Accent, Good, Bad };        // Good and Bad: the system's green and red
Tint glyphTint(State state);                                       // secondary until it has ended
Tint barTint(State state);                                         // accent until it has ended

struct TextPiece { std::string text; jl::Rect box; Font font; Tint tint = Tint::Text; Align align = Align::Left; };   // one line. One that doesn't fit is truncated by the view
// The track is in the separator's colour, and what is done lies over it.
struct BarPiece { jl::Rect track, done; Tint tint = Tint::Accent; };
BarPiece barPiece(const jl::Rect& track, double fraction, State state);

// ---- The pill

struct PillPlan {
    static constexpr double kFillAlpha = 0.94;                     // of the header's background, on every kind of panel
    double radius = 0; jl::Rect border; double borderRadius = 0;   // the border is a line 1 wide along its rectangle
    std::optional<TextPiece> glyph, text;                          // the glyph's box is as big as the glyph
    std::optional<BarPiece> bar;
};
PillPlan pillPlan(Size bounds, const Line& line, bool stale, TextMeasurer& measurer);
// The width the line wants: at least room for a bar that can be read, when it has one.
double pillWidth(const Line& line, TextMeasurer& measurer);
// Whether the point is in the capsule that fills the box: a corner of its frame is the list's.
bool capsuleContains(const jl::Rect& box, Point at);
std::string pillSpoken(const Line& line);                          // "<text>, <state>"

// The pill's own state: what it shows, whether there is room, which press opens the list and when its panel is gone.
class PillModel {
public:
    // Whether the pill has to be drawn again.
    bool show(const Line& line, bool stale);
    void hide() { showsLine_ = false; }
    void setRoom(bool hasRoom) { hasRoom_ = hasRoom; }
    bool showsLine() const { return showsLine_; }
    bool hidden() const { return !(showsLine_ && hasRoom_); }
    bool hasContent() const { return hasContent_; }                // a line has been shown once
    const Line& line() const { return line_; }
    bool stale() const { return stale_; }

    // The list closes at a press outside it, on the pill too, and the pill then gets that press: it doesn't open the
    // list again. The time is the press's, nothing if the list closed otherwise.
    void listClosed(std::optional<double> pressTime) { closingPress_ = pressTime.value_or(0); }
    bool opensList(double pressTime, bool secondary);

    bool panelGone() { return !std::exchange(goneTold_, true); }   // whether the host is to be told: once each time
    void panelBack() { goneTold_ = false; }

private:
    Line line_; bool stale_ = false, showsLine_ = false, hasRoom_ = false, hasContent_ = false, goneTold_ = false;
    double closingPress_ = 0;
};

// ---- The list

// An operation, or a message: "No operations to show." in the middle, "and N more" where the titles are.
struct ListRow {
    bool message = false, centred = false;
    State state = State::Running;
    std::string glyph, title, detail, progress, time;              // glyph: empty for a message, whose title is all it has
    std::optional<double> bar;                                     // 0 to 1
    std::string spoken;                                            // what a screen reader says
};
// Never empty. clock gives a time in ms since 1970 as the user's short time, with the short date before it if it isn't today.
std::vector<ListRow> listRows(const std::vector<Item>& items, const std::function<std::string(std::int64_t)>& clock);

inline constexpr double kListWidth = 340, kListRowHeight = 36, kListInset = 6, kListMaxHeight = 360;   // the inset: above the first row and below the last
Size listSize(std::size_t rows);

struct ListRowPlan { std::optional<TextPiece> glyph; std::vector<TextPiece> texts; std::optional<BarPiece> bar; };   // the glyph's box is as big as the glyph
ListRowPlan listRowPlan(Size bounds, const ListRow& row, TextMeasurer& measurer);

}  // namespace status
JL_COMPONENT_END
