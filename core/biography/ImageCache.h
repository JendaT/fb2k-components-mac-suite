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
    virtual PictureRef open(ByteView file) = 0;                    // one of our own files; null if it is damaged
    virtual PictureRef decode(ByteView file, int longestEdge) = 0;   // a download, turned as it says and made smaller, never larger; null if it is no picture
    virtual Bytes png(const Picture& picture) = 0;                 // empty if it fails
};

enum class PictureSize { Thumbnail, Full };                        // for the strip and for the lightbox

// The artists' pictures: in memory, on the disk, or from the network. The files' names and contents are those of version 1.1.0.
class ImageCache {
public:
    using Done = std::function<void(PictureRef)>;                  // null: there is none to be had

    ImageCache(std::string folder, std::shared_ptr<PictureCodec> codec, std::shared_ptr<HttpClient> http, std::shared_ptr<Files> files,
               std::shared_ptr<Executor> executor, std::shared_ptr<Log> log, path::Style style = path::kNative);
    ~ImageCache();                                                 // stops the downloads: those who wait for one never hear of it
    ImageCache(const ImageCache&) = delete;
    ImageCache& operator=(const ImageCache&) = delete;

    PictureRef find(const std::string& url, PictureSize size);     // in memory, or from the disk now
    void load(const std::string& url, PictureSize size, Done onMain);   // never inside the call. Those who wait for the same share one download
    void loadAhead(std::span<const std::string> urls, PictureSize size);

private:
    struct State;
    const std::shared_ptr<State> state_;
    const std::shared_ptr<HttpClient> http_;
    const CancelToken closed_;
};
JL_COMPONENT_END
