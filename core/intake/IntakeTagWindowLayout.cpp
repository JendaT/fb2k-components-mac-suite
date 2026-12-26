//
//  IntakeTagWindowLayout.cpp
//  foo_jl_intake
//

#include "intake/IntakeTagWindowLayout.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(intake)

const char *const kTagWindowTitle = "Review tags";
const char *const kTagOtherReleaseTitle = "Other release";
const char *const kTagUndoTitle = "Undo…";
const char *const kTagDetailsTitle = "Details from intake";
const char *const kTagRememberTitle = "Remember these artist spellings";
const char *const kTagCloseTitle = "Close";
const char *const kTagStopTitle = "Stop";
const char *const kTagTypingHint = "(removes the field)";

double tagNoticeListHeight(std::size_t lines) {
    return std::min(TagWindowLayout::kListHeight, 10 + 14 * static_cast<double>(lines));
}

double tagPromptListHeight(std::size_t lines) {
    return std::min(260.0, 18 + 15 * static_cast<double>(lines));
}

const std::vector<TagColumnSpec> &tagColumnSpecs() {
    static const auto *specs = new std::vector<TagColumnSpec>{
        {TagColumn::Field, "Field", 160, 110, ""},
        {TagColumn::Current, "Current", 180, 90,
         "What the files say now. Click a cell to keep it (clears the pick)."},
        {TagColumn::Mb, tagSourceTitle(TagSource::Mb), 180, 90, ""},
        {TagColumn::Discogs, tagSourceTitle(TagSource::Discogs), 180, 90, ""},
        {TagColumn::Canonical, tagSourceTitle(TagSource::Canonical), 150, 80, ""},
        {TagColumn::NewValue, "New value", 190, 100,
         "The value picked. Double-click or press Return to type one; an empty value removes the field."},
    };
    return *specs;
}

const TagColumnSpec &tagColumnSpec(TagColumn column) {
    return tagColumnSpecs()[static_cast<std::size_t>(column)];
}

std::vector<double> tagColumnWidths(const std::vector<TagColumn> &shown, double width) {
    const double available = width - TagWindowLayout::kCellSpacingX * static_cast<double>(shown.size());
    double total = 0;
    for (TagColumn c : shown) total += tagColumnSpec(c).width;
    std::vector<double> out;
    if (available <= 0 || total <= 0) return out;
    for (TagColumn c : shown) {
        const TagColumnSpec &spec = tagColumnSpec(c);
        out.push_back(std::max(spec.minWidth, std::floor(spec.width * available / total)));
    }
    return out;
}

JL_COMPONENT_END
