//
//  TraktorRemote.h
//  foo_plorg
//
//  Traktor as the other side of playlist links: reads its collection, matches
//  its tracks with foobar2000's, and changes its playlists while it is closed.
//  Files are touched on one lane, so a share that hangs can hold up links but
//  never foobar2000.
//

#pragma once

#include "common/Path.h"
#include "plorg/LinkRemote.h"
#include "plorg/PlorgDisk.h"
#include "plorg/TraktorWatch.h"

JL_COMPONENT_BEGIN(plorg)

struct TraktorServices {
    std::shared_ptr<TraktorHost> host;
    std::shared_ptr<LinkHub> hub;
    std::shared_ptr<SettingsStore> settings;
    std::shared_ptr<Files> files;
    std::shared_ptr<PlorgDisk> disk;
    std::shared_ptr<Log> log;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<LocalCalendar> calendar;
    std::string home, documents;  // the user's folders
    std::string backups;          // where each collection is kept before it is changed
    path::Style style = path::kNative;
};
std::shared_ptr<LinkRemote> makeTraktorRemote(TraktorServices services);

JL_COMPONENT_END
