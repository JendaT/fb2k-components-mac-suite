#pragma once
#include "common/Log.h"
#include "common/Observers.h"
#include "playlist_tabs/TabsModel.h"
JL_COMPONENT_BEGIN(playlist_tabs)

std::shared_ptr<Playlists> makeSdkPlaylists(std::shared_ptr<Log> log);

// Notified when the list of playlists, the active one or the playing one changes. This runs inside foobar2000's callback,
// where playlists must not be changed.
ObserverList<>& playlistChanges();

JL_COMPONENT_END
