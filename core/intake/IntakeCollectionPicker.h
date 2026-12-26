//
//  IntakeCollectionPicker.h
//  foo_jl_intake
//
//  The question of "Assign to other collection…": a search field over a list
//  that is visible from the start, in the sections of pickerRows
//  (IntakeCollectionSearch). Nothing is highlighted then, so that Return never
//  turns the engine's proposal into the user's choice.
//   - Typing filters the list and highlights the first match; the field keeps
//     what was typed.
//   - Up, Down and a click highlight a name and show it in the field, selected,
//     so typing replaces it. The keys stay in the field all the time.
//   - The highlighted name is the choice, else the listed name the field holds
//     (listedCollectionFor). Assign is enabled while there is one; Return or a
//     double-click assigns it, Escape cancels.
//  The view shows rows(), highlighted() and text() after each call.
//
//  Main thread only.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "common/Base.h"
#include "intake/IntakeActionTable.h"
#include "intake/IntakeCollectionSearch.h"

JL_COMPONENT_BEGIN(intake)

struct PickerLayout {
    static constexpr double kWidth = 380, kFieldHeight = 24, kGap = 8;
    static constexpr double kListHeight = 12 * 22 + 4;  // about 12 rows
    static constexpr double kRowHeight = 20;
};

inline constexpr const char *kPickerAssign = "Assign";
inline constexpr const char *kPickerSearch = "Search collections";  // the field's placeholder and name
inline constexpr const char *kPickerList = "Collections";           // the list's name

class CollectionPicker {
public:
    // `names`: the listed collections. `storedRecent`: the recent_collections
    // setting.
    CollectionPicker(const std::vector<ActionRoot> &roots, std::vector<std::string> names,
                     const std::string &storedRecent, path::Style style);

    const std::string &title() const { return title_; }
    const std::string &message() const { return message_; }

    const std::vector<PickerRow> &rows() const { return rows_; }
    std::int64_t highlighted() const { return highlighted_; }  // -1: none
    const std::string &text() const { return text_; }
    bool isName(std::int64_t row) const;

    // "" for none.
    std::string choice() const;
    bool canAssign() const { return !choice().empty(); }

    void type(const std::string &text);
    // One name down (1) or up (-1), over the headers; from outside the list
    // when nothing is highlighted. False at the end of the list.
    bool move(int step);
    // -1: beside the rows.
    void click(std::int64_t row);
    // True: assign it.
    bool doubleClick(std::int64_t row);

    const std::vector<std::string> &names() const { return names_; }

private:
    std::string title_, message_;
    std::vector<std::string> names_, suggested_, recent_;
    std::vector<PickerRow> rows_;
    std::int64_t highlighted_ = -1;
    std::string text_;
};

JL_COMPONENT_END
