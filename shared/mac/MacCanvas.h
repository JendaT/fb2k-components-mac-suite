#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include "common/Drawing.h"
JL_BEGIN
// Draws into a view's context, or any other, for as long as it lives: make one in each drawRect:, on its stack. Roles get the
// colours of the appearance that is current, as in drawRect:. What was pushed and not popped is popped at the end.
class MacCanvas final : public Canvas {
public:
    enum class Y { Up, Down };                                     // Down: the view is flipped
    MacCanvas(CGContextRef context, Y y);
    ~MacCanvas() override;
    MacCanvas(const MacCanvas&) = delete;
    MacCanvas& operator=(const MacCanvas&) = delete;

    void fill(const Shape& s, const Paint& p, const Shadow* shadow = nullptr) override;
    void stroke(const Shape& s, const Paint& p, const Stroke& how, const Shadow* shadow = nullptr) override;
    void gradient(const Gradient& g) override;
    void text(std::string_view s, Point corner, const Font& font, const Paint& p) override;
    void pushClip(const Shape& s) override;
    void pushOffset(Point by) override;
    void pop() override;
private:
    const CGContextRef context_;
    const Y y_;
    int pushed_ = 0;
};
JL_END
