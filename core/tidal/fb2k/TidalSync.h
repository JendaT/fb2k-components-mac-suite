//
//  TidalSync.h
//
//  The playlist sync of the running component. Main thread only.
//

#pragma once

#include "tidal/SyncRunner.h"

JL_COMPONENT_BEGIN(tidal)

/// The one of this run, for the browser panel. The menu commands go through
/// TidalMenuActions.h.
SyncRunner &syncRunner();

/// One on this program's playlists, with the platform's questions and messages.
/// The sync map is read at the first start.
std::unique_ptr<SyncRunner> makeSyncRunner(ApiClient api, std::shared_ptr<Executor> executor, SyncMapFile mapFile, TrackSeeder seed, SessionCheck hasSession);

JL_COMPONENT_END
