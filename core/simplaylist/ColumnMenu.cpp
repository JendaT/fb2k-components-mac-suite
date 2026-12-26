//
//  ColumnMenu.cpp
//

#include "ColumnMenu.h"

#include "StyleMenu.h"

JL_COMPONENT_BEGIN(simplaylist)

namespace {

const MenuItem kSeparator{.kind = MenuItem::Kind::Separator};

}  // namespace

std::vector<MenuItem> sortMenu(const std::vector<HeaderSortItem> &items) {
    std::vector<MenuItem> out;
    for (const HeaderSortItem &item : items) {
        const int id = item.kind == HeaderSortItemKind::Ascending    ? kSortAscendingId
                       : item.kind == HeaderSortItemKind::Descending ? kSortDescendingId
                                                                     : kUndoSortId;
        out.push_back({.id = id, .title = item.title, .enabled = item.enabled, .checked = item.checked});
    }
    return out;
}

ColumnMenu columnMenu(const ColumnMenuFacts &facts) {
    ColumnMenu menu;
    std::vector<MenuItem> &items = menu.items;
    if (facts.column) {
        items = sortMenu(facts.sort);
        items.push_back(kSeparator);
        items.push_back({.id = kStretchColumnId,
                         .title = "Stretch \xE2\x80\x9C" + facts.column->name + "\xE2\x80\x9D to Fill",
                         .checked = facts.column->stretch});
        items.push_back(kSeparator);
    }

    const columns::Columns builtIn = columns::templates();
    menu.choices = builtIn;
    menu.choices.insert(menu.choices.end(), facts.components.begin(), facts.components.end());
    menu.choices.insert(menu.choices.end(), facts.custom.begin(), facts.custom.end());

    int id = kColumnChoiceId;
    const auto addSection = [&](const char *title, const columns::Columns &section) {
        if (section.empty()) return;
        if (title) {
            items.push_back(kSeparator);
            // Not a Heading, which the Mac draws in another font.
            items.push_back({.title = title, .enabled = false});
        }
        for (const columns::ColumnPtr &column : section) {
            items.push_back({.id = id++,
                             .title = column->name,
                             .enabled = columns::canToggle(column, facts.shown, menu.choices),
                             .checked = columns::indexForChooserItem(column, facts.shown, menu.choices).has_value()});
        }
    };
    addSection(nullptr, builtIn);
    addSection("From Components", facts.components);
    addSection("Custom", facts.custom);

    items.push_back(kSeparator);
    items.push_back({.id = kEditCustomColumnsId, .title = "Edit Custom Columns..."});
    // The header shows only in List, so this is where List switches from without a track to right-click.
    if (!facts.style.empty()) {
        items.push_back(kSeparator);
        items.push_back({.kind = MenuItem::Kind::Submenu, .id = kStyleSubmenuId, .title = kStyleMenuTitle, .children = facts.style});
    }
    return menu;
}

JL_COMPONENT_END
