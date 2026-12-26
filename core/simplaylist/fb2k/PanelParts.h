//
//  PanelParts.h
//
//  The component's parts a panel works with, which its Main makes once and hands to every makePanelController (PanelView.h).
//  Each outlives every panel. Main thread.
//

#pragma once

#include "common/Services.h"
#include "simplaylist/ColumnStore.h"
#include "simplaylist/BackgroundBuilder.h"
#include "simplaylist/ListInput.h"
#include "simplaylist/NoteMenu.h"
#include "simplaylist/Notices.h"
#include "simplaylist/PanelCovers.h"
#include "simplaylist/PlaylistKindsReader.h"
#include "simplaylist/QuitGate.h"
#include "simplaylist/SearchHost.h"
#include "simplaylist/SettingsReader.h"
#include "simplaylist/StatusFlow.h"
#include "simplaylist/fb2k/BrowsingVerbs.h"
#include "simplaylist/fb2k/OpenPanels.h"
#include "simplaylist/fb2k/PanelCallbacks.h"
#include "simplaylist/fb2k/ProfileLayouts.h"
#include "simplaylist/fb2k/SdkPlaylists.h"

#include <functional>
#include <memory>

JL_COMPONENT_BEGIN(simplaylist)

// Null, or an empty function, is a part that this foobar2000 or this test does without, but for those marked "always".
struct PanelParts {
    Services services;               // always: clock, calendar, executor and settings. Of the rest: log. The calendar's displayDate isn't asked
    // always: for the status list. Their displayDate is the user's short time, and the short date with it.
    std::shared_ptr<const LocalCalendar> times, datedTimes;
    ListKeys keys;
    unsigned copiesDrop = ModAlt;    // held while tracks are dropped: they are copied, not moved
    QuitGate *closing = nullptr;     // always. The process's
    Notices *notices = nullptr;      // always
    columns::Store *columns = nullptr;   // always
    art::CoverSource *covers = nullptr;
    PanelCallbacks *callbacks = nullptr;
    BrowsingVerbs *browsing = nullptr;
    PlaylistKindsReader *kinds = nullptr;
    NoteDialogs *noteDialogs = nullptr;  // and with no callbacks no note is shown either
    ProfileLayouts *layouts = nullptr;   // always
    std::function<std::shared_ptr<SdkPlaylists>()> host;   // always. One for each panel

    OpenPanels *panels = nullptr;    // where each panel that is open adds itself. The callbacks' and the status flow's panels
    StatusFlow *status = nullptr;
    BackgroundBuilder *builder = nullptr;
    BuildActivity *activity = nullptr;     // always: what the builder waits for, on buildClock
    std::function<double()> buildClock;    // always
    std::function<void(const Cancelled &)> beforeRead;     // on a worker, before a playlist's tracks are read
    std::function<void(bool applied)> styleAsked;          // a switch to a playlist of another style. May be empty
    search::SearchHost *search = nullptr;                  // whether a track's own source has its album or its artist
    std::function<GroupingPatterns()> grouping;            // the chosen preset's. None: no groups
    std::function<std::string(const metadb_handle_ptr &)> findText;   // what Find looks in
    std::function<bool(const std::string &nativePath)> mayWrite;      // asked on a worker before a tag is edited in the list
    GUID mainPage{}, behaviorPage{}, customColumnsPage{};  // in Preferences
    std::string component;           // its GUID as text: the source of the tracks that are dragged
};

JL_COMPONENT_END
