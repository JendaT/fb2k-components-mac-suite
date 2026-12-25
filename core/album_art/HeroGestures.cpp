#include "album_art/HeroGestures.h"

#include <cmath>

JL_COMPONENT_BEGIN(album_art)

HeroInput heroKey(const std::optional<KeyInput>& key) {
    if (key && key->modifiers == 0 && key->key == Key::Left) return {.step = -1};
    if (key && key->modifiers == 0 && key->key == Key::Right) return {.step = 1};
    return {.passOn = true};
}

HeroInput heroSwipe(double dx) {
    if (dx > 0) return {.step = -1};
    if (dx < 0) return {.step = 1};
    return {.passOn = true};
}

HeroInput HeroScrolling::scroll(const HeroScroll& s) {
    if (!s.precise) {
        if (!(std::fabs(s.dx) > std::fabs(s.dy))) return {.passOn = true};
        if (lastWheelStep_ && !(s.seconds - *lastWheelStep_ >= kWheelPause)) return {};
        lastWheelStep_ = s.seconds;
        return {.step = s.dx < 0 ? 1 : -1};
    }
    if (s.momentum) return {.passOn = vertical_};

    bool begins = s.begins;
    if (!s.phased) {
        begins = !lastMove_ || s.seconds - *lastMove_ >= kGesturePause;
        lastMove_ = s.seconds;
    }
    if (begins) {
        x_ = y_ = 0;
        stepped_ = vertical_ = false;
    }
    x_ += s.dx;
    y_ += s.dy;
    if (!stepped_ && std::fabs(y_) > std::fabs(x_) && std::fabs(y_) > kVerticalSlop) vertical_ = true;
    HeroInput out;
    if (vertical_) {
        out.passOn = true;
    } else if (!stepped_ && std::fabs(x_) >= kDistance && std::fabs(x_) >= kFlat * std::fabs(y_)) {
        stepped_ = true;
        out.step = x_ < 0 ? 1 : -1;
    }
    if (s.ends) {
        x_ = y_ = 0;
        stepped_ = false;                                          // vertical_ stays, for what rolls on
    }
    return out;
}

JL_COMPONENT_END
