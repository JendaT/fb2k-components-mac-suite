//
//  SearchRowVerbs.h
//  foo_simplaylist_mac
//
//  What a verb on a jl_search result item does (unified-search design 3.3 and 3.4, U3-1 P4, D9, D22). The results view
//  hands over three verbs: Return (Enter, Shift+Return and a double-click too, D9), Show (Option+Return) and Queue (Q).
//  - A track row: Return plays the section's held rows of its kind (at most 10, "loaded") from this row, in the
//    provider's natural context for the kind (Single: that one row); Show shows them in the Browser; Queue queues this
//    track.
//    A mix with a location is one playable track (S45), and does the same among the source's mixes. Both can be dragged
//    (drags, S47).
//  - A container row (album, artist, playlist, a mix with no location), which stands for its tracks: Return and Show
//    show them in the Browser; Queue queues them. Always through the provider's resolve().
//  - Show all: Return and Show are Return in the field for its source; Queue does nothing.
//  - An item that isn't usable (stale, placeholder, blank, a title or header) does nothing; with Browsing off any verb
//    that would act shows Browsing's prompt instead, and nothing is resolved or written. No Play Next (D222's deferral).
//  A track verb needs no resolve when every row it takes has a handle (Local's); otherwise the rows go through
//  resolve() as track refs, in order.
//
//  Users: Integration/SourceHost.mm (HostSession::verbPlan, rowVerb and dragTrack) and UI/JLSearchController.mm. Tested by
//  tests/SearchRowVerbsTests.cpp; compiled as plain C++ by Scripts/check_sdk_free.sh.
//
//  Header-only, no SDK and no Foundation.
//

#pragma once

#include "SearchSession.h"
#include "common/Base.h"

#include <cstdint>

JL_COMPONENT_BEGIN(simplaylist)
namespace SearchRowVerbs {

using SearchSession::EntityKind;

enum class Verb { Return, Show, Queue };

// The provider's natural_context for the row's kind (jl_context).
enum class Context { List, Single };

// The item the verb is on: a row of some kind, or Show all.
enum class Target { Row, ShowAll };

enum class Action {
    None,           // nothing: an item that isn't usable, or a verb the item has none for
    Prompt,         // Browsing is off: its prompt; nothing resolved or written
    PlayList,       // the section's held rows of the row's kind into Now Playing, played from start
    PlaySingle,     // the row's track alone into Now Playing, played
    ShowTracks,     // the section's held rows of the row's kind into the Browser
    ShowContainer,  // the container's tracks into the Browser
    Queue,          // the row's track, or the container's tracks, queued
    ShowAll,        // the source's full result: Return in the field, that source marked
};

// What the host resolves before acting.
enum class Resolve {
    None,       // the rows' handles serve
    TrackRefs,  // the rows' locations, as track refs in order
    Container,  // the row's {kind, id}
};

struct Plan {
    Action action = Action::None;
    Resolve resolve = Resolve::None;
    uint32_t start = 0;  // PlayList: the row's place among its kind's held rows
    bool operator==(const Plan &other) const {
        return action == other.action && resolve == other.resolve && start == other.start;
    }
};

// A row that stands for its tracks: a Show, never a Play. A mix does unless it has a location (rowVerbPlan's playable).
inline bool isContainer(EntityKind kind) {
    return kind == EntityKind::Album || kind == EntityKind::Artist || kind == EntityKind::Playlist ||
           kind == EntityKind::Mix;
}

// A row that is one track: a track, or a mix with a location (playable, S45).
inline bool isOneTrack(EntityKind kind, bool playable) {
    return kind == EntityKind::Track || (kind == EntityKind::Mix && playable);
}

// Whether a row can be dragged (U3-1 P5, S47): one track, with the location a drop takes.
inline bool drags(EntityKind kind, bool playable) { return playable && isOneTrack(kind, playable); }

// target, and for a row its kind and index (its place among the held rows of its kind, SlotRef::index); context the
// provider's for that kind; usable whether the item is still usable (SearchSession::stillUsable); hasHandles whether every
// held row of the kind has a handle; playable whether the row has a location, which makes a mix a track.
inline Plan rowVerbPlan(Target target, EntityKind kind, uint32_t index, Verb verb, Context context, bool browsingOn,
                        bool usable, bool hasHandles, bool playable = false) {
    Plan plan;
    if (!usable) return plan;
    if (target == Target::ShowAll) {
        if (verb == Verb::Queue) return plan;
        plan.action = Action::ShowAll;
    } else if (isOneTrack(kind, playable)) {
        plan.resolve = hasHandles ? Resolve::None : Resolve::TrackRefs;
        switch (verb) {
            case Verb::Return:
                if (context == Context::Single) {
                    plan.action = Action::PlaySingle;
                } else {
                    plan.action = Action::PlayList;
                    plan.start = index;
                }
                break;
            case Verb::Show: plan.action = Action::ShowTracks; break;
            case Verb::Queue: plan.action = Action::Queue; break;
        }
    } else if (isContainer(kind)) {
        plan.resolve = Resolve::Container;
        plan.action = verb == Verb::Queue ? Action::Queue : Action::ShowContainer;
    } else {
        return plan;  // a query is never a row
    }
    if (!browsingOn) return Plan{Action::Prompt, Resolve::None, 0};
    return plan;
}

// Whether the action leaves the Browser holding the result: the element then uncovers and the Browser takes focus at its
// first item, as after Return in the field.
inline bool shows(Action action) {
    return action == Action::ShowTracks || action == Action::ShowContainer || action == Action::ShowAll;
}

}  // namespace SearchRowVerbs
JL_COMPONENT_END
