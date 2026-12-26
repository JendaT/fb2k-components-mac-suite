#pragma once

#include "album_art/PanelSearch.h"
#include "album_art/fb2k/AlbumFolder.h"
#include "album_art/fb2k/ArtFetch.h"
#include "common/Files.h"

JL_COMPONENT_BEGIN(album_art)

// Reads the folder a track is in and judges it. Main thread. One at a time.
class FolderJudge {
public:
    explicit FolderJudge(std::shared_ptr<Files> files) : files_(std::move(files)) {}
    ~FolderJudge() { stop(); }
    FolderJudge(const FolderJudge&) = delete;
    FolderJudge& operator=(const FolderJudge&) = delete;

    void read(const HostTrack& track, std::function<void(FolderVerdict verdict)> done);   // ends the one before. done: later, once, unless it is stopped or foobar2000 quits
    void stop();

private:
    const std::shared_ptr<Files> files_;
    CancelToken token_;                                            // of the one that is read
    std::weak_ptr<GateHeld<ArtFetchWork>> running_;
};

std::shared_ptr<AlbumReader> makeAlbumReader(std::shared_ptr<Files> files);

JL_COMPONENT_END
