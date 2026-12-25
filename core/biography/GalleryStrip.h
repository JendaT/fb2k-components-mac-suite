#pragma once
#include "common/DateTime.h"
#include "common/Geometry.h"
#include <map>
#include <optional>
JL_COMPONENT_BEGIN(biography)
// The row of thumbnails above a biography. y up.
inline constexpr std::size_t kSkeletonCount = 3;                   // placeholders while the list of images loads

double stripHeight(bool loading, std::size_t images);              // 0 without images
std::vector<Rect> stripItems(double height, std::size_t count);
Size stripContentSize(Size strip, std::size_t count);              // at least the strip itself
bool loadsThumbnail(const Rect& item, const Rect& visible);        // in sight, or up to two thumbnails away
Rect thumbnailCrop(Size image, Size item);                         // the part of the image that fills the item
Rect fittedImage(Size image, Size item);                           // of a logo, which is shown whole, above the caption
// Which ground more of a logo stands out from. Pixels as red, green, blue and alpha, multiplied by it.
bool needsLightGround(std::span<const std::uint8_t> pixels);
inline constexpr double kDarkGround = 0.15, kLightGround = 0.9;   // as greys
Rect placeholderIcon(Size item);
Rect captionBand(Size item);                                       // dark, at the lower edge
Rect captionText(Size item, double height);                        // one line of this height in it
// Which thumbnails have been asked for, by address: a late one finds its place wherever that is now, or none.
class ThumbnailLoads {
public:
    bool begin(const std::string& address, MonoTime now);          // whether to ask for it: false while it is under way or there, and a while after it failed
    void failed(const std::string& address, MonoTime now);         // each time the while is twice as long
    std::optional<MonoTime> retryAt(const std::string& address) const;   // of one that failed
    void clear() { all_.clear(); }                                 // for other pictures, or the same once more
private:
    struct Load { MonoTime next{}; int failures = 0; };            // next: when it may be asked for again
    std::map<std::string, Load> all_;
};

bool isClick(Point pressed, Point released);                       // and not a drag
JL_COMPONENT_END
