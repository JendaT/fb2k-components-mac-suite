#pragma once
#include "common/Geometry.h"
#include "common/Input.h"
#include <array>
JL_COMPONENT_BEGIN(biography)
// Which image the lightbox shows, and what the user can go to from there.
class LightboxPosition {
public:
    LightboxPosition() = default;
    LightboxPosition(std::size_t index, std::size_t count);        // an index beyond the end is the last
    std::size_t index() const { return index_; }
    std::size_t count() const { return count_; }
    bool hasPrevious() const { return index_ > 0; }
    bool hasNext() const { return index_ + 1 < count_; }
    bool previous(); bool next();                                  // false: there is none, nothing changed
    std::string counter() const;                                   // "3 / 12"
    std::vector<std::size_t> neighbours() const;                   // to load ahead: the one before, the one after
private:
    std::size_t index_ = 0, count_ = 0;
};

enum class LightboxAction { None, Previous, Next, Close, Credit };   // Credit: its links are the view's

// Where things are, y up, and what a click means there. The rectangles are those of the last update.
class LightboxLayout {
public:
    static double creditWidth(Size area);                          // where the lines of a credit wrap
    // Without an image, the last one's rectangle stays. credit: the size of its text, for which the image makes room.
    void update(Size area, std::optional<Size> image, std::optional<Size> credit = std::nullopt);
    const Rect& image() const { return image_; }
    const Rect& credit() const { return credit_; }                 // right under the image; empty without one
    const Rect& leftArrow() const { return left_; }
    const Rect& rightArrow() const { return right_; }
    LightboxAction arrowAt(Point p, bool leftShown, bool rightShown) const;   // None beside the arrows
    LightboxAction click(Point p, bool leftShown, bool rightShown) const;     // on the image nothing, on a hidden arrow as on the background
private:
    Rect image_, credit_, left_, right_;
};

LightboxAction lightboxKey(Key key, bool leftShown, bool rightShown);
std::array<Point, 3> arrowPoints(const Rect& arrow, bool left);    // two lines through three points
Point messageAt(Size area, Size text);
Point counterAt(Size area, Size text);
JL_COMPONENT_END
