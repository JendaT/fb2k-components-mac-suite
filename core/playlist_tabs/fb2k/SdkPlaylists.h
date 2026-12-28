#pragma once
#include "common/Observers.h"
#include "playlist_tabs/TabsModel.h"
JL_COMPONENT_BEGIN(playlist_tabs)

std::shared_ptr<Playlists> makeSdkPlaylists();

// Told of every playlist that is made, removed, moved, renamed, locked or activated, inside foobar2000's callback.
ObserverList<>& playlistChanges();

JL_COMPONENT_END
