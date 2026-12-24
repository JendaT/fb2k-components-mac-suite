//
//  SearchRowVerbsTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/SearchRowVerbs.h: every kind x verb x context, with Browsing on and off, usable or not, with and without
//  handles; the rows design 3.3 lists, Show all, and a query (never a row) doing nothing.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/SearchRowVerbs.h"
#include "TestHarness.h"

#include <string>

using namespace jl::simplaylist;

using namespace SearchRowVerbs;
using SearchSession::EntityKind;

namespace {

constexpr EntityKind kKinds[] = {EntityKind::Track,    EntityKind::Album, EntityKind::Artist,
                                 EntityKind::Playlist, EntityKind::Mix,   EntityKind::Query};
constexpr Verb kVerbs[] = {Verb::Return, Verb::Show, Verb::Queue};
constexpr Context kContexts[] = {Context::List, Context::Single};

std::string nameOf(EntityKind kind) { return SearchSession::kindNoun(kind, false); }

const char *nameOf(Verb verb) {
    switch (verb) {
        case Verb::Return: return "Return";
        case Verb::Show: return "Show";
        case Verb::Queue: return "Queue";
    }
    return "?";
}

// The table, written out: what each kind and verb does with Browsing on, usable, in the given context and handles.
Plan expected(EntityKind kind, uint32_t index, Verb verb, Context context, bool hasHandles) {
    const Resolve trackResolve = hasHandles ? Resolve::None : Resolve::TrackRefs;
    switch (kind) {
        case EntityKind::Track:
            if (verb == Verb::Return) {
                return context == Context::Single ? Plan{Action::PlaySingle, trackResolve, 0}
                                                  : Plan{Action::PlayList, trackResolve, index};
            }
            return Plan{verb == Verb::Show ? Action::ShowTracks : Action::Queue, trackResolve, 0};
        case EntityKind::Album:
        case EntityKind::Artist:
        case EntityKind::Playlist:
        case EntityKind::Mix:
            return Plan{verb == Verb::Queue ? Action::Queue : Action::ShowContainer, Resolve::Container, 0};
        case EntityKind::Query:
            return Plan{};
    }
    return Plan{};
}

void testTable() {
    g_context = "the table";
    int cells = 0;
    for (EntityKind kind : kKinds) {
        for (Verb verb : kVerbs) {
            for (Context context : kContexts) {
                for (bool handles : {true, false}) {
                    const std::string what = nameOf(kind) + " " + nameOf(verb) +
                                             (context == Context::Single ? " single" : " list") +
                                             (handles ? " handles" : " no handles");
                    const Plan on = rowVerbPlan(Target::Row, kind, 2, verb, context, true, true, handles);
                    CHECK(on == expected(kind, 2, verb, context, handles), (what + ": as the table").c_str());
                    const Plan off = rowVerbPlan(Target::Row, kind, 2, verb, context, false, true, handles);
                    const bool acts = expected(kind, 2, verb, context, handles).action != Action::None;
                    CHECK(off == (acts ? Plan{Action::Prompt, Resolve::None, 0} : Plan{}),
                          (what + ": Browsing off, the prompt, nothing resolved").c_str());
                    for (bool browsing : {true, false}) {
                        CHECK(rowVerbPlan(Target::Row, kind, 2, verb, context, browsing, false, handles) == Plan{},
                              (what + ": not usable (stale), nothing").c_str());
                    }
                    cells++;
                }
            }
        }
    }
    CHECK_EQ(cells, 72, "every kind x verb x context x handles");
}

void testDesignRows() {
    g_context = "design 3.3's rows";
    // Local: list context, handles.
    CHECK(rowVerbPlan(Target::Row, EntityKind::Track, 1, Verb::Return, Context::List, true, true, true) ==
              (Plan{Action::PlayList, Resolve::None, 1}),
          "a track's Return plays its section from it");
    CHECK(rowVerbPlan(Target::Row, EntityKind::Track, 0, Verb::Return, Context::List, true, true, true).start == 0,
          "from the first row: start 0");
    CHECK(rowVerbPlan(Target::Row, EntityKind::Track, 3, Verb::Return, Context::Single, true, true, false) ==
              (Plan{Action::PlaySingle, Resolve::TrackRefs, 0}),
          "single context: that row alone, resolved when it has no handle");
    CHECK(rowVerbPlan(Target::Row, EntityKind::Track, 3, Verb::Show, Context::List, true, true, true).action ==
              Action::ShowTracks,
          "Option+Return on a track shows the section's tracks");
    CHECK(rowVerbPlan(Target::Row, EntityKind::Track, 3, Verb::Queue, Context::List, true, true, true).action ==
              Action::Queue,
          "Q queues the track");
    for (EntityKind kind : {EntityKind::Album, EntityKind::Artist}) {
        for (Verb verb : {Verb::Return, Verb::Show}) {
            CHECK(rowVerbPlan(Target::Row, kind, 0, verb, Context::List, true, true, false) ==
                      (Plan{Action::ShowContainer, Resolve::Container, 0}),
                  "an album's or artist's Return and Option+Return show it");
        }
        CHECK(rowVerbPlan(Target::Row, kind, 0, Verb::Queue, Context::List, true, true, false) ==
                  (Plan{Action::Queue, Resolve::Container, 0}),
              "Q on an album or artist queues its tracks");
    }
    CHECK(isContainer(EntityKind::Mix) && isContainer(EntityKind::Playlist) && !isContainer(EntityKind::Track) &&
              !isContainer(EntityKind::Query),
          "containers");
}

void testPlayableMix() {
    g_context = "a mix with a location (S45)";
    for (Verb verb : kVerbs) {
        for (Context context : kContexts) {
            for (bool handles : {true, false}) {
                CHECK(rowVerbPlan(Target::Row, EntityKind::Mix, 2, verb, context, true, true, handles, true) ==
                          expected(EntityKind::Track, 2, verb, context, handles),
                      "does as a track");
                CHECK(rowVerbPlan(Target::Row, EntityKind::Album, 2, verb, context, true, true, handles, true) ==
                          expected(EntityKind::Album, 2, verb, context, handles),
                      "a location makes no track of an album");
            }
        }
    }
    CHECK(rowVerbPlan(Target::Row, EntityKind::Mix, 2, Verb::Return, Context::Single, true, true, false, true) ==
              (Plan{Action::PlaySingle, Resolve::TrackRefs, 0}),
          "Mixcloud's Return plays that mix alone");
}

// S47: a row drags when it is one track with a location.
void testDrags() {
    g_context = "drags";
    for (EntityKind kind : {EntityKind::Track, EntityKind::Album, EntityKind::Artist, EntityKind::Playlist, EntityKind::Mix,
                            EntityKind::Query}) {
        const bool oneTrack = kind == EntityKind::Track || kind == EntityKind::Mix;
        CHECK(drags(kind, true) == oneTrack, (nameOf(kind) + " with a location").c_str());
        CHECK(!drags(kind, false), (nameOf(kind) + " without one").c_str());
    }
}

void testShowAll() {
    g_context = "Show all";
    for (Verb verb : {Verb::Return, Verb::Show}) {
        CHECK(rowVerbPlan(Target::ShowAll, EntityKind::Query, 0, verb, Context::List, true, true, false) ==
                  (Plan{Action::ShowAll, Resolve::None, 0}),
              "Return and Option+Return: Return in the field for its source");
        CHECK(rowVerbPlan(Target::ShowAll, EntityKind::Query, 0, verb, Context::List, false, true, false).action ==
                  Action::Prompt,
              "with Browsing off, the prompt");
    }
    CHECK(rowVerbPlan(Target::ShowAll, EntityKind::Query, 0, Verb::Queue, Context::List, true, true, false) == Plan{},
          "Q does nothing");
    CHECK(rowVerbPlan(Target::ShowAll, EntityKind::Query, 0, Verb::Return, Context::List, true, false, false) == Plan{},
          "while its count isn't known (not usable), nothing");
}

void testShows() {
    g_context = "shows";
    CHECK(shows(Action::ShowTracks) && shows(Action::ShowContainer) && shows(Action::ShowAll), "the Shows");
    CHECK(!shows(Action::PlayList) && !shows(Action::PlaySingle) && !shows(Action::Queue) && !shows(Action::Prompt) &&
              !shows(Action::None),
          "Play and Queue leave focus where it is");
}

}  // namespace

int main() {
    testTable();
    testDesignRows();
    testPlayableMix();
    testDrags();
    testShowAll();
    testShows();
    TEST_MAIN_END();
}
