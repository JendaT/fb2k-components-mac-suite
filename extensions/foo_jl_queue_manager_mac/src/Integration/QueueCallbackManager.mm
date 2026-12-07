//
//  QueueCallbackManager.mm
//  foo_jl_queue_manager
//
//  Singleton manager for playback queue callbacks
//

#import "QueueCallbackManager.h"
#import "../UI/QueueManagerController.h"
#import "../Core/QueueConfig.h"
#import "../Core/ConfigHelper.h"
#import "../Core/QueueOperations.h"
#import <Foundation/Foundation.h>
#include <memory>
#include <vector>

// Rapid queue callbacks (e.g. the N+1 storm from a flush-and-readd reorder)
// within this window coalesce into a single reload.
static const NSTimeInterval kReloadCoalesceDelay = 0.05;

QueueCallbackManager::QueueCallbackManager() {
    m_controllers = [NSPointerArray weakObjectsPointerArray];
}

QueueCallbackManager& QueueCallbackManager::instance() {
    static QueueCallbackManager instance;
    return instance;
}

void QueueCallbackManager::registerController(QueueManagerController* controller) {
    std::lock_guard<std::mutex> lock(m_mutex);
    [m_controllers addPointer:(__bridge void*)controller];
}

void QueueCallbackManager::unregisterController(QueueManagerController* controller) {
    std::lock_guard<std::mutex> lock(m_mutex);

    for (NSUInteger i = 0; i < m_controllers.count; i++) {
        void* ptr = [m_controllers pointerAtIndex:i];
        if (ptr == (__bridge void*)controller) {
            [m_controllers removePointerAtIndex:i];
            break;
        }
    }
}

void QueueCallbackManager::onQueueChanged(playback_queue_callback::t_change_origin origin) {
    NSMutableArray<QueueManagerController*>* controllersToNotify = [NSMutableArray array];

    {
        std::lock_guard<std::mutex> lock(m_mutex);
        [m_controllers compact];

        for (NSUInteger i = 0; i < m_controllers.count; i++) {
            QueueManagerController* controller =
                (__bridge QueueManagerController*)[m_controllers pointerAtIndex:i];
            if (controller) {
                [controllersToNotify addObject:controller];
            }
        }
    }

    // Nothing to notify: skip the main-queue dispatch entirely
    if (controllersToNotify.count == 0) {
        return;
    }

    // Coalesce rapid callbacks: cancel pending reload and schedule a new one.
    //
    // fb2k delivers this callback on the main thread — including
    // synchronously from every queue mutation inside a controller's own
    // flush-and-readd rebuild. The isReorderingInProgress check must
    // therefore run HERE, not in a deferred block: by the time a
    // dispatch_async block executes, the rebuild has finished and the flag
    // is already cleared, so a deferred check can never suppress anything.
    void (^notifyControllers)(void) = ^{
        for (QueueManagerController* controller in controllersToNotify) {
            if (controller.isReorderingInProgress) {
                continue;
            }
            [NSObject cancelPreviousPerformRequestsWithTarget:controller
                                                     selector:@selector(reloadQueueContents)
                                                       object:nil];
            [controller performSelector:@selector(reloadQueueContents)
                             withObject:nil
                             afterDelay:kReloadCoalesceDelay];
        }
    };

    if (NSThread.isMainThread) {
        notifyControllers();
    } else {
        dispatch_async(dispatch_get_main_queue(), notifyControllers);
    }
}

#pragma mark - Playback Callbacks

void QueueCallbackManager::onPlaybackNewTrack(metadb_handle_ptr track) {
    pfc::string8 playlistName;
    t_size playlistItem = SIZE_MAX;
    try {
        auto pm = playlist_manager::get();
        t_size pl = SIZE_MAX, item = SIZE_MAX;
        if (pm->get_playing_item_location(&pl, &item) && pm->playlist_get_name(pl, playlistName)) {
            playlistItem = item;
        } else {
            playlistName.reset();
        }
    } catch (...) {
        playlistName.reset();
        playlistItem = SIZE_MAX;
    }
    double resumeAt = 0;
    {
        std::lock_guard<std::mutex> lock(m_playbackMutex);
        m_playingTrack = track;
        m_playingPlaylistName = playlistName;
        m_playingPlaylistItem = playlistItem;
        m_playbackPosition = 0;
        m_isPaused = false;
        if (!m_pendingSeekPath.empty()) {
            if (track.is_valid() && m_pendingSeekPath == track->get_path()) {
                resumeAt = m_pendingSeekPosition;
                // Saved again if foobar2000 quits before the seek lands.
                m_playbackPosition = resumeAt;
            }
            m_pendingSeekPath.clear();
        }
    }
    if (resumeAt > 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            try {
                auto pc = playback_control::get();
                if (pc->is_playing() && pc->playback_can_seek()) pc->playback_seek(resumeAt);
            } catch (...) {}
        });
    }

    NSMutableArray<QueueManagerController*>* controllersToNotify = [NSMutableArray array];
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        [m_controllers compact];
        for (NSUInteger i = 0; i < m_controllers.count; i++) {
            QueueManagerController* c = (__bridge QueueManagerController*)[m_controllers pointerAtIndex:i];
            if (c) [controllersToNotify addObject:c];
        }
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        for (QueueManagerController* c in controllersToNotify) {
            [c handlePlaybackNewTrack];
        }
    });
}

void QueueCallbackManager::onPlaybackStop(play_control::t_stop_reason reason) {
    {
        std::lock_guard<std::mutex> lock(m_playbackMutex);
        // Don't clear on shutdown — saveQueueState() needs the last playing track
        if (reason != play_control::stop_reason_shutting_down) {
            m_pendingSeekPath.clear();
            m_playingTrack.release();
            m_playingPlaylistName.reset();
            m_playingPlaylistItem = SIZE_MAX;
            m_playbackPosition = 0;
        }
        m_isPaused = false;
    }

    NSMutableArray<QueueManagerController*>* controllersToNotify = [NSMutableArray array];
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        [m_controllers compact];
        for (NSUInteger i = 0; i < m_controllers.count; i++) {
            QueueManagerController* c = (__bridge QueueManagerController*)[m_controllers pointerAtIndex:i];
            if (c) [controllersToNotify addObject:c];
        }
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        for (QueueManagerController* c in controllersToNotify) {
            [c handlePlaybackStop];
        }
    });
}

void QueueCallbackManager::onPlaybackPause(bool paused) {
    {
        std::lock_guard<std::mutex> lock(m_playbackMutex);
        m_isPaused = paused;
    }

    NSMutableArray<QueueManagerController*>* controllersToNotify = [NSMutableArray array];
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        [m_controllers compact];
        for (NSUInteger i = 0; i < m_controllers.count; i++) {
            QueueManagerController* c = (__bridge QueueManagerController*)[m_controllers pointerAtIndex:i];
            if (c) [controllersToNotify addObject:c];
        }
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        for (QueueManagerController* c in controllersToNotify) {
            [c handlePlaybackPause:paused];
        }
    });
}

void QueueCallbackManager::onPlaybackTime(double time) {
    {
        std::lock_guard<std::mutex> lock(m_playbackMutex);
        m_playbackPosition = time;
    }
}

metadb_handle_ptr QueueCallbackManager::getCurrentPlayingTrack() const {
    std::lock_guard<std::mutex> lock(m_playbackMutex);
    return m_playingTrack;
}

double QueueCallbackManager::getCurrentPlaybackPosition() const {
    std::lock_guard<std::mutex> lock(m_playbackMutex);
    return m_playbackPosition;
}

bool QueueCallbackManager::isPaused() const {
    std::lock_guard<std::mutex> lock(m_playbackMutex);
    return m_isPaused;
}

#pragma mark - Queue Persistence

void QueueCallbackManager::saveQueueState() {
    try {
        auto contents = queue_ops::getContentsVector();

        metadb_handle_ptr playingTrack;
        double playbackPos = 0;
        pfc::string8 playingPlaylistName;
        t_size playingPlaylistItem = SIZE_MAX;
        {
            std::lock_guard<std::mutex> lock(m_playbackMutex);
            playingTrack = m_playingTrack;
            playbackPos = m_playbackPosition;
            playingPlaylistName = m_playingPlaylistName;
            playingPlaylistItem = m_playingPlaylistItem;
            if (playingTrack.is_empty() && !m_pendingSeekPath.empty()) {
                // Quit while the restored (streamed) song was still opening: keep what was restored.
                try { playingTrack = metadb::get()->handle_create(m_pendingSeekPath.c_str(), 0); } catch (...) {}
                playbackPos = m_pendingSeekPosition;
                playingPlaylistName = m_pendingSeekPlaylistName;
                playingPlaylistItem = m_pendingSeekPlaylistItem;
            }
        }

        // Check if playing track is already in the SDK queue
        bool playingInQueue = false;
        if (playingTrack.is_valid()) {
            for (size_t i = 0; i < contents.size(); i++) {
                if (contents[i].m_handle == playingTrack) {
                    playingInQueue = true;
                    break;
                }
            }
        }

        bool hasPlaying = playingTrack.is_valid() && !playingInQueue;

        if (contents.empty() && !hasPlaying) {
            queue_config::setConfigString(queue_config::kKeySavedQueuePaths, "");
            queue_config::setConfigInt(queue_config::kKeySavedPlayingIndex, -1);
            queue_config::setConfigInt(queue_config::kKeySavedPlaybackPosition, 0);
            queue_config::setConfigString(queue_config::kKeySavedPlayingPlaylist, "");
            queue_config::setConfigInt(queue_config::kKeySavedPlayingPlaylistItem, -1);
            queue_config::setConfigString(queue_config::kKeySavedContinuationPlaylist, "");
            return;
        }

        pfc::string8 pathsStr;
        int64_t playingIdx = -1;
        size_t writeIdx = 0;

        // Prepend the playing track (mirrors what the UI shows)
        if (hasPlaying) {
            pathsStr << playingTrack->get_path();
            playingIdx = 0;
            writeIdx = 1;
        }

        for (size_t i = 0; i < contents.size(); i++) {
            if (writeIdx > 0) pathsStr << "\n";
            if (contents[i].m_handle.is_valid()) {
                pathsStr << contents[i].m_handle->get_path();
                if (playingInQueue && contents[i].m_handle == playingTrack) {
                    playingIdx = (int64_t)writeIdx;
                }
            }
            writeIdx++;
        }

        queue_config::setConfigString(queue_config::kKeySavedQueuePaths, pathsStr.c_str());
        queue_config::setConfigInt(queue_config::kKeySavedPlayingIndex, playingIdx);
        queue_config::setConfigInt(queue_config::kKeySavedPlaybackPosition,
                                   (int64_t)(playbackPos * 100.0));
        const bool haveLocation = hasPlaying && !playingPlaylistName.is_empty() &&
                                  playingPlaylistItem != SIZE_MAX;
        queue_config::setConfigString(queue_config::kKeySavedPlayingPlaylist,
                                      haveLocation ? playingPlaylistName.c_str() : "");
        queue_config::setConfigInt(queue_config::kKeySavedPlayingPlaylistItem,
                                   haveLocation ? (int64_t)playingPlaylistItem : -1);

        // Continuation playlist as it is now: it may have changed since the track started.
        pfc::string8 continuationName;
        if (hasPlaying) {
            auto pm = playlist_manager::get();
            const t_size playing = pm->get_playing_playlist();
            if (playing == SIZE_MAX || !pm->playlist_get_name(playing, continuationName)) continuationName.reset();
        }
        queue_config::setConfigString(queue_config::kKeySavedContinuationPlaylist, continuationName.c_str());

        console::info("[Queue Manager] Queue state saved");
    } catch (...) {
        console::error("[Queue Manager] Failed to save queue state");
    }
}

void QueueCallbackManager::restoreQueueState() {
    try {
        pfc::string8 pathsStr = queue_config::getConfigString(queue_config::kKeySavedQueuePaths, "");
        if (pathsStr.is_empty()) return;

        int64_t playingIdx = queue_config::getConfigInt(queue_config::kKeySavedPlayingIndex, -1);
        int64_t posCentis = queue_config::getConfigInt(queue_config::kKeySavedPlaybackPosition, 0);
        double savedPosition = (double)posCentis / 100.0;

        std::vector<std::string> paths;
        const char* p = pathsStr.c_str();
        const char* end = p + pathsStr.get_length();
        while (p < end) {
            const char* nl = strchr(p, '\n');
            if (!nl) nl = end;
            if (nl > p) {
                paths.emplace_back(p, nl - p);
            }
            p = nl + 1;
        }

        if (paths.empty()) return;

        auto db = metadb::get();
        auto pm = playlist_manager::get();

        if (pm->queue_get_count() > 0) return;

        // Resolve the playlist the playing track was playing from, so it is
        // re-queued by location: foobar2000 then continues in that playlist
        // (e.g. the rest of the album in "Now Playing") when it ends. A queue
        // item added by handle has no playlist position, so continuation fell
        // back to whatever the playing playlist happened to be.
        t_size resumePlaylist = SIZE_MAX, resumeItem = SIZE_MAX;
        if (playingIdx >= 0 && (size_t)playingIdx < paths.size()) {
            pfc::string8 plName = queue_config::getConfigString(queue_config::kKeySavedPlayingPlaylist, "");
            int64_t plItem = queue_config::getConfigInt(queue_config::kKeySavedPlayingPlaylistItem, -1);
            if (!plName.is_empty()) {
                t_size pl = pm->find_playlist(plName.c_str());
                if (pl != SIZE_MAX) {
                    const std::string& want = paths[(size_t)playingIdx];
                    auto matches = [&](t_size i) {
                        metadb_handle_ptr h;
                        return pm->playlist_get_item_handle(h, pl, i) && h.is_valid() &&
                               want == h->get_path();
                    };
                    const t_size count = pm->playlist_get_item_count(pl);
                    if (plItem >= 0 && (t_size)plItem < count && matches((t_size)plItem)) {
                        resumeItem = (t_size)plItem;
                    } else {
                        for (t_size i = 0; i < count; ++i) {
                            if (matches(i)) { resumeItem = i; break; }
                        }
                    }
                    if (resumeItem != SIZE_MAX) resumePlaylist = pl;
                }
            }
        }

        // Where playback continues after the queue: the playing playlist at shutdown, else the
        // track's own playlist.
        t_size continuePlaylist = resumePlaylist;
        if (playingIdx >= 0) {
            pfc::string8 contName = queue_config::getConfigString(queue_config::kKeySavedContinuationPlaylist, "");
            if (!contName.is_empty()) {
                t_size pl = pm->find_playlist(contName.c_str());
                if (pl != SIZE_MAX) continuePlaylist = pl;
            }
        }

        // Resumable at its playlist position: start it as a normal playlist
        // play, NOT as a queue item. foobar2000 does not move a playlist's
        // playback position for queue items: when the queue runs out it
        // continues from the last item played normally from the playing
        // playlist, which after a restart is none, so it went back to the
        // playlist's first track (track 1 of the album, or Tek's first track).
        const bool resumeAtLocation = playingIdx >= 0 && resumePlaylist != SIZE_MAX;

        // Queue everything else (and the playing track too when it could not
        // be placed in a playlist).
        std::vector<metadb_handle_ptr> queueHandles;
        for (size_t i = 0; i < paths.size(); ++i) {
            if ((int64_t)i == playingIdx && resumeAtLocation) continue;
            auto handle = db->handle_create(paths[i].c_str(), 0);
            if (handle.is_valid()) queueHandles.push_back(handle);
        }
        const int itemsAdded = (int)queueHandles.size() + (resumeAtLocation ? 1 : 0);

        if (!resumeAtLocation) {
            for (const auto& h : queueHandles) pm->queue_add_item(h);
            queueHandles.clear();
        }

        FB2K_console_formatter() << "[Queue Manager] Restored " << itemsAdded << " queue items";

        // If there was a playing track, start playback (paused) and seek to saved position.
        // Deferred to main queue so it runs after on_init() completes and the audio system is ready.
        if (playingIdx >= 0 && itemsAdded > 0) {
            if (savedPosition > 0.5) {
                std::lock_guard<std::mutex> lock(m_playbackMutex);
                m_pendingSeekPath = paths[(size_t)playingIdx];
                m_pendingSeekPosition = savedPosition;
                m_pendingSeekPlaylistName.reset();
                m_pendingSeekPlaylistItem = SIZE_MAX;
                if (resumeAtLocation) {
                    pm->playlist_get_name(resumePlaylist, m_pendingSeekPlaylistName);
                    m_pendingSeekPlaylistItem = resumeItem;
                }
            }
            auto pendingQueue = std::make_shared<std::vector<metadb_handle_ptr>>(std::move(queueHandles));
            dispatch_async(dispatch_get_main_queue(), ^{
                t_size previousActive = SIZE_MAX;
                bool startedAtLocation = false;
                try {
                    auto pm2 = playlist_manager::get();
                    auto pc = playback_control::get();
                    const t_size plCount = pm2->get_playlist_count();
                    if (resumeAtLocation && resumePlaylist < plCount &&
                        resumeItem < pm2->playlist_get_item_count(resumePlaylist)) {
                        // Same sequence as queue_ops::playItem (play from source
                        // playlist position), but paused: the focused item of the
                        // active playlist becomes the playing item at its index.
                        previousActive = pm2->get_active_playlist();
                        pm2->set_playing_playlist(resumePlaylist);
                        if (previousActive != resumePlaylist) pm2->set_active_playlist(resumePlaylist);
                        pm2->playlist_set_focus_item(resumePlaylist, resumeItem);
                        pc->start(playback_control::track_command_settrack, true);
                        startedAtLocation = true;
                        for (const auto& h : *pendingQueue) pm2->queue_add_item(h);
                    } else {
                        // Could not place it after all: fall back to the queue.
                        for (const auto& h : *pendingQueue) pm2->queue_add_item(h);
                        if (continuePlaylist != SIZE_MAX && continuePlaylist < plCount)
                            pm2->set_playing_playlist(continuePlaylist);
                        pc->start(playback_control::track_command_play, true);
                    }
                } catch (...) {}

                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)),
                    dispatch_get_main_queue(), ^{
                    try {
                        auto pm3 = playlist_manager::get();
                        const t_size plCount = pm3->get_playlist_count();
                        if (startedAtLocation) {
                            // Give the user back the page they had open.
                            if (previousActive != SIZE_MAX && previousActive != resumePlaylist &&
                                previousActive < plCount)
                                pm3->set_active_playlist(previousActive);
                            // Continuation moved elsewhere mid-track (Play Next /
                            // Add to Queue copy the rest into Now Playing): keep it.
                            if (continuePlaylist != SIZE_MAX && continuePlaylist != resumePlaylist &&
                                continuePlaylist < plCount)
                                pm3->set_playing_playlist(continuePlaylist);
                        }
                    } catch (...) {}
                });
            });
        }

        // Clear saved state
        queue_config::setConfigString(queue_config::kKeySavedContinuationPlaylist, "");
        queue_config::setConfigString(queue_config::kKeySavedPlayingPlaylist, "");
        queue_config::setConfigInt(queue_config::kKeySavedPlayingPlaylistItem, -1);
        queue_config::setConfigString(queue_config::kKeySavedQueuePaths, "");
        queue_config::setConfigInt(queue_config::kKeySavedPlayingIndex, -1);
        queue_config::setConfigInt(queue_config::kKeySavedPlaybackPosition, 0);
    } catch (...) {
        console::error("[Queue Manager] Failed to restore queue state");
    }
}
