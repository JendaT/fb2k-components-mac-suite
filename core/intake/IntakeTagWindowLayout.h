//
//  IntakeTagWindowLayout.h
//  foo_jl_intake
//
//  The numbers and fixed texts of the tag review window (IntakeTagWindow):
//  its sizes, the columns of its table and how they share its width.
//

#pragma once

#include <cstddef>
#include <vector>

#include "common/Base.h"
#include "intake/IntakeTagReview.h"

JL_COMPONENT_BEGIN(intake)

struct TagWindowLayout {
    static constexpr double kWidth = 1040, kHeight = 660;  // of the content, the first time in a session
    static constexpr double kMinWidth = 760, kMinHeight = 440;
    static constexpr double kMargin = 16, kMarginTop = 12;
    static constexpr double kBlockSpacing = 10;     // header, table, notice, remember row, buttons
    static constexpr double kButtonsAbove = 6;      // between the remember row and the buttons
    static constexpr double kHeaderSpacing = 3, kTitleBelow = 5, kIssueSpacing = 2;
    static constexpr double kNoticeSpacing = 4, kDetailSpacing = 2;
    static constexpr double kControlSpacing = 8;    // a line's label and its buttons
    static constexpr double kTitleFont = 15, kLineFont = 11, kTextFont = 12, kHintFont = 10, kDetailFont = 10;

    static constexpr double kRowHeight = 22, kGroupRowHeight = 26;
    static constexpr double kIndentation = 10;
    static constexpr double kCellSpacingX = 4, kCellSpacingY = 2;
    static constexpr double kTableMinHeight = 160;
    static constexpr double kPickedAlpha = 0.22;    // of the accent colour behind a picked cell
    static constexpr double kPickedCorner = 4, kFocusLine = 2;
    static constexpr double kMarkSize = 14;

    static constexpr double kListHeight = 76;       // the notice's lists; a longer one scrolls
    static constexpr double kPromptListWidth = 460;
};

double tagNoticeListHeight(std::size_t lines);
double tagPromptListHeight(std::size_t lines);

struct TagColumnSpec {
    TagColumn column = TagColumn::Field;
    const char *title = "";  // Current's comes with the reply (TagColumns)
    double width = 0, minWidth = 0;
    const char *tip = "";    // over the title
};
// In the order they are shown.
const std::vector<TagColumnSpec> &tagColumnSpecs();
const TagColumnSpec &tagColumnSpec(TagColumn column);

// The widths of the columns `shown` in a table of `width`: its room in
// their preferred proportions, none below its least. Empty without room.
std::vector<double> tagColumnWidths(const std::vector<TagColumn> &shown, double width);

extern const char *const kTagWindowTitle;       // before a release and its placeholder
extern const char *const kTagOtherReleaseTitle; // the title of a source's menu of releases
extern const char *const kTagUndoTitle;         // of the undo menu
extern const char *const kTagDetailsTitle;
extern const char *const kTagRememberTitle;
extern const char *const kTagCloseTitle;
extern const char *const kTagStopTitle;
extern const char *const kTagTypingHint;        // in an empty field being typed in

JL_COMPONENT_END
