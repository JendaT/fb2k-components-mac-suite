//
//  IntakeCollectionPicker.cpp
//  foo_jl_intake
//

#include "intake/IntakeCollectionPicker.h"

#include <utility>

#include "intake/IntakeCollections.h"

JL_COMPONENT_BEGIN(intake)

CollectionPicker::CollectionPicker(const std::vector<ActionRoot> &roots, std::vector<std::string> names,
                                   const std::string &storedRecent, path::Style style)
    : names_(std::move(names)) {
    const std::size_t n = roots.size();
    title_ = n == 1 ? "Assign to another collection" : "Assign " + std::to_string(n) + " albums to another collection";
    message_ = affectedAlbumsText(roots, style);
    if (n == 1 && !roots[0].targetCollection.empty()) {
        message_ += "\n\nNow: \xE2\x86\x92 " + roots[0].targetCollection;  // U+2192
    }
    std::vector<std::string> topRanked;
    for (const ActionRoot &r : roots) topRanked.push_back(r.topRanked);
    suggested_ = suggestedCollections(topRanked, names_);
    recent_ = shownRecentCollections(parseRecentCollections(storedRecent), names_);
    type(std::string());
}

bool CollectionPicker::isName(std::int64_t row) const {
    return row >= 0 && static_cast<std::size_t>(row) < rows_.size() && !rows_[static_cast<std::size_t>(row)].header;
}

std::string CollectionPicker::choice() const {
    if (isName(highlighted_)) return rows_[static_cast<std::size_t>(highlighted_)].text;
    const std::string *exact = listedCollectionFor(names_, text_);
    return exact ? *exact : std::string();
}

void CollectionPicker::type(const std::string &text) {
    text_ = text;
    rows_ = pickerRows(suggested_, recent_, names_, text_);
    const std::int64_t row = pickerHighlight(rows_, names_, text_);
    highlighted_ = isName(row) ? row : -1;
}

void CollectionPicker::click(std::int64_t row) {
    highlighted_ = isName(row) ? row : -1;
    if (highlighted_ >= 0) text_ = rows_[static_cast<std::size_t>(row)].text;
}

bool CollectionPicker::move(int step) {
    const std::int64_t count = static_cast<std::int64_t>(rows_.size());
    const std::int64_t from = highlighted_ >= 0 ? highlighted_ : step > 0 ? -1 : count;
    for (std::int64_t next = from + step; next >= 0 && next < count; next += step) {
        if (!isName(next)) continue;
        click(next);
        return true;
    }
    return false;
}

bool CollectionPicker::doubleClick(std::int64_t row) {
    if (!isName(row)) return false;
    click(row);
    return canAssign();
}

JL_COMPONENT_END
