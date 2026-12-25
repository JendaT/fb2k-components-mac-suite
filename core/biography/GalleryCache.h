#pragma once
#include "biography/ArtistGallery.h"
#include "common/Executor.h"
#include "common/Files.h"
#include "common/Log.h"
#include "common/Path.h"
JL_COMPONENT_BEGIN(biography)
// What a gallery's file holds. Both are called on any thread.
struct GalleryFormat {
    std::function<std::optional<ArtistGallery>(ByteView)> read;    // nothing if the file is damaged
    std::function<Bytes(const ArtistGallery&)> write;
};
GalleryFormat galleryJson();                                       // where there are no files in another format

// Galleries on the disk, for a day.
class GalleryCache {
public:
    GalleryCache(std::string folder, GalleryFormat format, std::shared_ptr<Files> files, std::shared_ptr<Executor> executor,
                 std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, path::Style style = path::kNative);
    std::optional<ArtistGallery> find(const std::string& artist);  // reads the file now
    void keep(ArtistGallery gallery);                              // soon

private:
    std::string pathOf(const std::string& artist) const;
    const std::string folder_;
    const GalleryFormat format_;
    const std::shared_ptr<Files> files_;
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<Clock> clock_;
    const std::shared_ptr<Log> log_;
    const path::Style style_;
};
JL_COMPONENT_END
