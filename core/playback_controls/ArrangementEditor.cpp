#include "playback_controls/ArrangementEditor.h"
#include <algorithm>
#include <limits>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
using Items = std::vector<Item>;

constexpr ItemId kNew = std::numeric_limits<ItemId>::max();    // until it is stored
constexpr ItemId kNewItem = kNew - 1;                          // the same, beside a new group

Error noSuch() { return {.kind = ErrorKind::NotFound, .message = "no such item or place"}; }
Error nested() { return {.kind = ErrorKind::Denied, .message = "a group can't be in a group"}; }

// The blocks and zones, in the order that step() goes through.
std::vector<DropPlace> listsOf(const Arrangement& a) {
    std::vector<DropPlace> all{{.zone = Zone::Lead}};
    for (std::size_t r = 0; r < a.rows.size(); r++) {
        for (const Zone zone : {Zone::Left, Zone::Centre, Zone::Right}) all.push_back({.row = r, .zone = zone});
    }
    all.push_back({.zone = Zone::Trail});
    return all;
}

bool sameList(const DropPlace& p, const DropPlace& q) {
    return p.zone == q.zone && p.group == q.group && (p.zone >= Zone::Lead || p.row == q.row);
}

// The items around a place, or nullptr if there is none.
Items* listAt(Arrangement& a, const DropPlace& place) {
    Items* items = place.zone == Zone::Lead ? &a.lead : place.zone == Zone::Trail ? &a.trail
        : place.row < a.rows.size() ? &a.rows[place.row].zones[static_cast<std::size_t>(place.zone)] : nullptr;
    if (!items || !place.group) return items;
    for (Item& i : *items) {
        if (i.id == *place.group && i.type == ItemType::Group) return &i.children;
    }
    return nullptr;
}

std::optional<DropPlace> placeOf(Arrangement& a, ItemId id) {
    for (DropPlace place : listsOf(a)) {
        const Items& items = *listAt(a, place);
        for (std::size_t i = 0; i < items.size(); i++) {
            place.index = i;
            if (items[i].id == id) return place;
            const Items& children = items[i].children;
            const auto child = std::ranges::find(children, id, &Item::id);
            if (child == children.end()) continue;
            place.group = items[i].id;
            place.index = static_cast<std::size_t>(child - children.begin());
            return place;
        }
    }
    return std::nullopt;
}

Item& itemAt(Arrangement& a, const DropPlace& place) { return (*listAt(a, place))[place.index]; }

Item take(Arrangement& a, const DropPlace& place) {
    Items& items = *listAt(a, place);
    Item item = std::move(items[place.index]);
    items.erase(items.begin() + static_cast<std::ptrdiff_t>(place.index));
    return item;
}
void dropEmptyGroup(Arrangement& a, const std::optional<ItemId>& group) {
    if (!group) return;
    if (const auto place = placeOf(a, *group); place && itemAt(a, *place).children.empty()) take(a, *place);
}

Status put(Arrangement& a, Item item, const DropPlace& place) {
    Items* items = listAt(a, place);
    if (!items) return noSuch();
    if (item.type == ItemType::Group && place.group) return nested();
    items->insert(items->begin() + static_cast<std::ptrdiff_t>(std::min(place.index, items->size())), std::move(item));
    return std::monostate{};
}

// For one more in a group with that item, which is made if it is in none.
std::optional<DropPlace> placeInGroup(Arrangement& a, ItemId onto) {
    auto place = placeOf(a, onto);
    if (!place) return std::nullopt;
    if (place->group) {
        place->index++;                                        // right after it
        return place;
    }
    if (itemAt(a, *place).type == ItemType::Group) {
        place->index = itemAt(a, *place).children.size();
        place->group = onto;
        return place;
    }
    Item made(ItemType::Group);
    made.id = kNew;
    made.children.push_back(take(a, *place));
    put(a, std::move(made), *place);
    place->group = kNew;
    place->index = 1;
    return place;
}

Status moveIn(Arrangement& a, ItemId id, DropPlace to) {
    const auto from = placeOf(a, id);
    if (!from) return noSuch();
    Item item = take(a, *from);
    if (sameList(*from, to) && to.index > from->index) to.index--;
    const Status done = put(a, std::move(item), to);
    if (done) dropEmptyGroup(a, from->group);
    return done;
}
}

ArrangementEditor::ArrangementEditor(ArrangementStore& store, const std::string& id, std::optional<PanelKey> panel)
    : store_(store), panel_(std::move(panel)),
      now_(store.find(id).value_or(defaultFor(panel_ ? panel_->slot() : HostSlot::Classic))), start_(now_) {}

void ArrangementEditor::select(std::optional<ItemId> item) {
    if (item && !placeOf(now_, *item)) item.reset();
    if (item == selected_) return;
    selected_ = item;
    changed_.notify();
}

Status ArrangementEditor::insert(Item item, const DropPlace& place) {
    Arrangement a = now_;
    item.id = kNew;
    if (const Status done = put(a, std::move(item), place); !done) return done;
    return finish(a, kNew);
}

Status ArrangementEditor::add(Item item) {
    std::optional<DropPlace> place = selected_ ? placeOf(now_, *selected_) : std::nullopt;
    if (place) place->index++;
    else place = DropPlace{.row = now_.rows.size() - 1, .index = now_.rows.back().zones[0].size()};
    return insert(std::move(item), *place);
}

Status ArrangementEditor::move(ItemId item, const DropPlace& place) {
    Arrangement a = now_;
    if (const Status done = moveIn(a, item, place); !done) return done;
    return finish(a, item);
}

Status ArrangementEditor::remove(ItemId item) {
    Arrangement a = now_;
    const auto place = placeOf(a, item);
    if (!place) return noSuch();
    take(a, *place);
    const Items& left = *listAt(a, *place);
    const auto beside = left.empty() ? std::nullopt : std::optional(left[std::min(place->index, left.size() - 1)].id);
    dropEmptyGroup(a, place->group);
    return finish(a, beside);
}

Status ArrangementEditor::group(ItemId item, ItemId onto) {
    Arrangement a = now_;
    const auto from = placeOf(a, item);
    if (!from || item == onto) return noSuch();
    if (itemAt(a, *from).type == ItemType::Group) return nested();
    const auto place = placeInGroup(a, onto);
    if (!place) return noSuch();
    if (const Status done = moveIn(a, item, *place); !done) return done;
    return finish(a, place->group);
}

Status ArrangementEditor::group(Item item, ItemId onto) {
    Arrangement a = now_;
    const auto place = placeInGroup(a, onto);
    if (!place) return noSuch();
    item.id = kNewItem;
    if (const Status done = put(a, std::move(item), *place); !done) return done;
    return finish(a, place->group);
}

Status ArrangementEditor::ungroup(ItemId group) {
    Arrangement a = now_;
    const auto place = placeOf(a, group);
    if (!place || itemAt(a, *place).type != ItemType::Group) return noSuch();
    Item gone = take(a, *place);
    const auto first = gone.children.empty() ? std::nullopt : std::optional(gone.children.front().id);
    Items& items = *listAt(a, *place);
    items.insert(items.begin() + static_cast<std::ptrdiff_t>(place->index), std::make_move_iterator(gone.children.begin()),
                 std::make_move_iterator(gone.children.end()));
    return finish(a, first);
}

Status ArrangementEditor::change(ItemId item, const std::function<void(Item&)>& how) {
    Arrangement a = now_;
    const auto place = placeOf(a, item);
    if (!place) return noSuch();
    Item& changed = itemAt(a, *place);
    how(changed);
    changed.id = item;
    return finish(a, item);
}

Status ArrangementEditor::change(const std::function<void(Arrangement&)>& how) {
    Arrangement a = now_;
    how(a);
    return finish(a, selected_);
}

Status ArrangementEditor::addRow() {
    Arrangement a = now_;
    a.rows.emplace_back();
    return finish(a, selected_);
}

Status ArrangementEditor::removeRow(std::size_t row) {
    Arrangement a = now_;
    if (row >= a.rows.size()) return noSuch();
    a.rows.erase(a.rows.begin() + static_cast<std::ptrdiff_t>(row));
    return finish(a, selected_);
}

Status ArrangementEditor::step(ItemId item, int direction) {
    Arrangement a = now_;
    const auto at = placeOf(a, item);
    if (!at) return noSuch();
    const bool on = direction > 0;
    const Items& items = *listAt(a, *at);
    const bool isGroup = items[at->index].type == ItemType::Group;
    DropPlace to = *at;
    if (on ? at->index + 1 < items.size() : at->index > 0) {
        const Item& next = items[on ? at->index + 1 : at->index - 1];
        if (next.type == ItemType::Group && !isGroup) {
            to.group = next.id;
            to.index = on ? 0 : next.children.size();
        } else {
            to.index = on ? at->index + 2 : at->index - 1;
        }
    } else if (at->group) {
        to = *placeOf(a, *at->group);
        if (on) to.index++;
    } else {
        const std::vector<DropPlace> lists = listsOf(a);
        const auto here = std::ranges::find_if(lists, [&](const DropPlace& list) { return sameList(list, *at); });
        if (here == (on ? lists.end() - 1 : lists.begin())) return std::monostate{};
        to = on ? *(here + 1) : *(here - 1);
        to.index = on ? 0 : listAt(a, to)->size();
    }
    return move(item, to);
}

bool ArrangementEditor::undo() { return go(undo_, redo_); }
bool ArrangementEditor::redo() { return go(redo_, undo_); }
bool ArrangementEditor::canRevert() const { return !sameContent(now_, start_); }
void ArrangementEditor::revert() { finish(start_, std::nullopt); }

bool ArrangementEditor::go(std::vector<State>& from, std::vector<State>& to) {
    if (from.empty()) return false;
    State here{now_, selected_};
    if (!keep(from.back().arrangement)) return false;
    selected_ = from.back().selected;
    from.pop_back();
    to.push_back(std::move(here));
    changed_.notify();
    return true;
}

Status ArrangementEditor::finish(const Arrangement& next, std::optional<ItemId> select) {
    std::optional<ItemId> selected;
    ItemId number = 0;                                         // as readArrangement counts
    eachItem(next, [&](const Item& i) {
        number++;
        if (i.id == select) selected = number;
    });
    const Result<Arrangement> read = readArrangement(writeArrangement(next));   // the limits, and values out of range
    if (!read) return read.error();
    if (!sameContent(read.value(), now_)) {
        State before{now_, selected_};
        if (const Status done = keep(read.value()); !done) return done;
        undo_.push_back(std::move(before));
        redo_.clear();
    } else if (selected == selected_) {
        return std::monostate{};
    }
    selected_ = selected;
    changed_.notify();
    return std::monostate{};
}

// now_ is the new one already while the store tells the panels.
Status ArrangementEditor::keep(Arrangement a) {
    const std::string id = now_.id;
    const bool copies = builtIn(id) != nullptr;
    if (copies) {
        const Result<std::string> copy = store_.duplicate(id, now_.name);
        if (!copy) return copy.error();
        a.id = copy.value();
    } else {
        a.id = id;
    }
    const std::optional<Arrangement> stored = store_.find(a.id);
    if (!stored) return Error{.kind = ErrorKind::NotFound, .message = "the arrangement was deleted"};
    a.name = stored->name;                                     // it may have been renamed meanwhile
    const Arrangement before = std::exchange(now_, a);
    Status done = store_.save(a);
    if (done && copies && panel_) done = store_.choose(*panel_, a.id);
    if (done) return done;
    now_ = before;
    if (copies) store_.remove(a.id);
    return done;
}

JL_COMPONENT_END
