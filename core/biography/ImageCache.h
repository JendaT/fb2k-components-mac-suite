#pragma once
#include "common/Collections.h"
#include "common/Files.h"
#include "common/Geometry.h"
#include "common/Http.h"
#include "common/Log.h"
#include "common/Path.h"
#include <map>
JL_COMPONENT_BEGIN(biography)
// A picture in the form that the platform draws. It doesn't change.
struct Picture {
    virtual ~Picture() = default;
    Size size;                                                     // in pixels
};
using PictureRef = std::shared_ptr<const Picture>;

struct PictureCodec {                                              // any thread
    virtual ~PictureCodec() = default;
    virtual PictureRef open(ByteView file) = 0;                    // one of our own files, ready to be drawn; null if it is damaged
    virtual PictureRef decode(ByteView file, int longestEdge) = 0;   // a download, turned as it says and made smaller, never larger; null if it is no picture
    virtual Bytes png(const Picture& picture) = 0;                 // empty if it fails
};

enum class PictureSize { Thumbnail, Full };                        // for the strip and for the lightbox
enum class PictureOutcome { There, NoPicture, Failed };            // NoPicture: there is none at this address. Failed: another time there may be

// The artists' pictures: in memory, on the disk, or from the network, where each host sends 3 at a time and is left alone for a
// while when it is busy. The large ones' files are those of version 1.1.0. At the start and now and then the least recently used
// files go until the folder is within its limit, and at the start those that only older versions read.
class ImageCache {
public:
    using Done = std::function<void(PictureRef, PictureOutcome)>;  // null unless it is There

    ImageCache(std::string folder, std::uint64_t limit, std::shared_ptr<PictureCodec> codec, std::shared_ptr<HttpClient> http, std::shared_ptr<Files> files,   // limit: as setLimit
               std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, path::Style style = path::kNative);
    ~ImageCache();                                                 // on the main thread. Stops the downloads: those who wait never hear of it
    ImageCache(const ImageCache&) = delete;
    ImageCache& operator=(const ImageCache&) = delete;

    PictureRef find(const std::string& url, PictureSize size);     // in memory only
    void load(const std::string& url, PictureSize size, Done onMain);   // never inside the call. Those who wait for the same share one download
    void loadAhead(std::span<const std::string> urls, PictureSize size);

    void setLimit(std::uint64_t bytes);                            // of the folder
    void clear();                                                  // in memory at once, on the disk soon
    std::uint64_t bytesOnDisk();                                   // after what was to be written and cleared, so not on the main thread

private:
    struct State;
    const std::shared_ptr<State> state_;
    const std::shared_ptr<HttpClient> http_;
};
JL_COMPONENT_END
