#pragma once
#include "playback_controls/ArrangementLayout.h"
#include "playback_controls/ArrangementStore.h"

JL_COMPONENT_BEGIN(playback_controls)

// Changes one arrangement, a session at a time in the component. Each finished change is stored at once, so all panels that
// use the arrangement show it and nothing is lost if the session ends without a word. What fails changes nothing. Main thread.
//
// The items have the ids that a panel with this arrangement gives them, 1 and up in their order, so a change may give an
// item another one. The selection stays on its item.
class ArrangementEditor {
public:
    // A built-in is copied by the first change, and the panel, if there is one, uses the copy from then on. If there is no
    // such arrangement that can be read, this edits the panel's default. The store has to outlive the editor.
    ArrangementEditor(ArrangementStore& store, const std::string& id, std::optional<PanelKey> panel);

    const Uuid& session() const { return session_; }           // no other editor has it
    const std::string& id() const { return now_.id; }          // another one after the first change of a built-in
    const Arrangement& now() const { return now_; }
    std::optional<ItemId> selected() const { return selected_; }
    void select(std::optional<ItemId> item);                   // nothing if there is no such item

    // The places are those of dropAt for the arrangement as it is before the change. What was inserted, moved or changed is
    // selected then. A group that loses its last item goes too.
    Status insert(Item item, const DropPlace& place);
    Status add(Item item);                                     // after the selected one, else at the end of the left zone below
    Status move(ItemId item, const DropPlace& place);
    Status remove(ItemId item);                                // the one beside it is selected then
    Status group(ItemId item, ItemId onto);                    // in one group, which is selected. Groups don't nest
    Status group(Item item, ItemId onto);                      // the same with a new one
    Status ungroup(ItemId group);
    Status change(ItemId item, const std::function<void(Item&)>& how);
    Status change(const std::function<void(Arrangement&)>& how);   // the spacing and the margins
    Status addRow();                                           // below the others
    Status removeRow(std::size_t row);                         // with its items. The last one can't go
    // To the next place (1) or the one before (-1), for keyboard and VoiceOver: through the block on the left, the zones of
    // each row and the block on the right, and into the groups on the way. At the end nothing happens.
    Status step(ItemId item, int direction);

    bool undo();                                               // false: nothing to undo, or it wasn't stored
    bool redo();
    bool canUndo() const { return !undo_.empty(); }
    bool canRevert() const;                                    // it isn't as at the start
    void revert();                                             // to the start of the session. It can be undone. A copy stays

    // The arrangement or the selection is another one. The panels have the arrangement by then.
    ObserverList<>& changed() { return changed_; }

private:
    struct State { Arrangement arrangement; std::optional<ItemId> selected; };
    Status finish(const Arrangement& next, std::optional<ItemId> select);   // by its id in `next`
    Status keep(Arrangement a);
    bool go(std::vector<State>& from, std::vector<State>& to);

    ArrangementStore& store_;
    std::optional<PanelKey> panel_;
    Uuid session_ = Uuid::random();
    Arrangement now_, start_;
    std::optional<ItemId> selected_;
    std::vector<State> undo_, redo_;
    ObserverList<> changed_;
};

JL_COMPONENT_END
