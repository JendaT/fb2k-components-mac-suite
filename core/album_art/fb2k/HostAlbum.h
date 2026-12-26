#pragma once

#include "album_art/AutoCovers.h"
#include "album_art/PanelSearch.h"
#include "album_art/fb2k/AlbumFolder.h"
#include "album_art/fb2k/ArtFetch.h"
#include "common/Files.h"

JL_COMPONENT_BEGIN(album_art)

// Reads the folder a track is in and judges it, or looks for its cover first. Main thread. One at a time.
class FolderJudge {
public:
    explicit FolderJudge(std::shared_ptr<Files> files) : files_(std::move(files)) {}
    ~FolderJudge() { stop(); }
    FolderJudge(const FolderJudge&) = delete;
    FolderJudge& operator=(const FolderJudge&) = delete;

    void read(const HostTrack& track, std::function<void(FolderVerdict verdict)> done);   // ends the one before. done: later, once, unless it is stopped or foobar2000 quits
    void look(const HostTrack& track, bool coverOnly, std::function<void(AlbumLook look)> done);   // the same. An error is Unreachable
    void stop();

private:
    template <class T, class Work> void run(const HostTrack& track, T failed, Work work, std::function<void(T)> done);
    const std::shared_ptr<Files> files_;
    CancelToken token_;                                            // of the one that is read
    std::weak_ptr<GateHeld<ArtFetchWork>> running_;
};

std::shared_ptr<AlbumReader> makeAlbumReader(std::shared_ptr<Files> files);

JL_COMPONENT_END
