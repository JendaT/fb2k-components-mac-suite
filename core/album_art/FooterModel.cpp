#include "album_art/FooterModel.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr double kThumbnail = 48, kGap = 8, kThumbnailTop = 22;     // under the count
constexpr double kCountTop = 6, kCountSize = 10;
constexpr double kLabelSize = 8, kLabelTop = 2, kLabelHeight = 12, kLabelWider = 4;   // on each side than the picture
constexpr double kMessageSize = 11, kMessageUp = 8;                 // of the middle, for "Cancel" below
constexpr double kCancelSize = 10, kCancelDown = 10, kCancelSlopX = 6, kCancelSlopY = 4;   // easier to hit than it looks

Rect centred(Size size, const Rect& in, double down) {
    return {in.x + (in.w - size.w) / 2, in.y + (in.h - size.h) / 2 + down, size.w, size.h};
}
Size measured(std::string_view text, double size, TextMeasurer& measurer) {
    const TextMetrics m = measurer.measure(text, Font{.size = size, .weight = 400});
    return {m.width, m.height};
}
Rect cancelBox(const Rect& footer, TextMeasurer& measurer) { return centred(measured(kFooterCancel, kCancelSize, measurer), footer, kCancelDown); }

}  // namespace

// State

void FooterModel::set(FooterState state, std::optional<std::string> message, std::vector<FooterThumbnail> thumbnails) {
    const bool changed = state_ != state;
    state_ = state;
    message_ = std::move(message);
    thumbnails_ = std::move(thumbnails);
    if (state != FooterState::Searching) {
        stopDots();
        overCancel_ = false;
    }
    if (changed) client_.footerStateChanged();
}

void FooterModel::setVisible(bool visible) {
    if (visible_ == visible) return;
    visible_ = visible;
    client_.footerHeightChanged();
}

void FooterModel::searchStarted() {
    errorTimer_.reset();
    note_.clear();
    searching(kFooterStarting);
}

void FooterModel::searching(std::optional<std::string> message) {
    set(FooterState::Searching, std::move(message));
    setVisible(true);                                              // if it was already there, the dots show the new words
    if (dotsTimer_) return;
    dots_ = 0;
    dotsTimer_ = executor_->every(kDotsPause, Millis(0), [this] {
        ++dots_;
        client_.redrawFooter();
    }, WhileTracking::Wait);
}

void FooterModel::setNote(std::string note) {
    note_ = std::move(note);
    if (state_ == FooterState::Thumbnails) client_.redrawFooter();
}

void FooterModel::showThumbnails(std::vector<FooterThumbnail> thumbnails) {
    set(FooterState::Thumbnails, std::nullopt, std::move(thumbnails));
    if (visible_) client_.redrawFooter();
    else setVisible(true);
}

void FooterModel::showError(std::optional<std::string> message) {
    set(FooterState::Error, std::move(message));
    if (visible_) client_.redrawAll();
    else setVisible(true);
}

void FooterModel::showPassingError(std::optional<std::string> message) {
    showError(std::move(message));
    errorTimer_ = executor_->after(kErrorStays, [this] {
        if (state_ == FooterState::Error) hide();
    });
}

void FooterModel::hide() {
    lit_.reset();
    note_.clear();
    set(FooterState::Idle, std::nullopt);
    setVisible(false);
}

void FooterModel::stopDots() {
    dotsTimer_.reset();
    dots_ = 0;
}

// Places

Rect FooterModel::rect(Size view) const { return visible_ ? Rect{0, view.h - kHeight, view.w, kHeight} : Rect{}; }

Rect FooterModel::thumbnailBox(std::size_t i, const Rect& footer) const {
    const double n = static_cast<double>(thumbnails_.size());
    const double all = n * kThumbnail + (n - 1) * kGap;
    return {footer.x + (footer.w - all) / 2 + static_cast<double>(i) * (kThumbnail + kGap), footer.y + kThumbnailTop, kThumbnail, kThumbnail};
}

bool FooterModel::cancelAt(Point at, Size view, TextMeasurer& measurer) const {
    const Rect footer = rect(view);
    if (state_ != FooterState::Searching || footer.empty()) return false;
    return cancelBox(footer, measurer).inset(-kCancelSlopX, -kCancelSlopY).contains(at);
}

std::optional<std::size_t> FooterModel::thumbnailAt(Point at, Size view) const {
    const Rect footer = rect(view);
    if (footer.empty()) return std::nullopt;
    for (std::size_t i = 0; i < thumbnails_.size(); ++i) {
        if (thumbnailBox(i, footer).contains(at)) return i;
    }
    return std::nullopt;
}

void FooterModel::pointerMoved(Point at, Size view, TextMeasurer& measurer) {
    const std::optional<std::size_t> lit = thumbnailAt(at, view);
    const bool overCancel = cancelAt(at, view, measurer);
    if (lit == lit_ && overCancel == overCancel_) return;
    lit_ = lit;
    overCancel_ = overCancel;
    if (!rect(view).empty()) client_.redrawFooter();
}

FooterPlan FooterModel::plan(Size view, TextMeasurer& measurer) const {
    FooterPlan p;
    p.rect = rect(view);
    if (p.rect.empty()) return p;
    p.line = {p.rect.x, p.rect.y, p.rect.w, 1};
    switch (state_) {
        case FooterState::Idle: break;
        case FooterState::Searching: {
            const std::string text = message_.value_or(kFooterSearching) + std::string(dots_ % 4, '.');
            p.texts.push_back({.text = text, .box = centred(measured(text, kMessageSize, measurer), p.rect, -kMessageUp), .size = kMessageSize, .opacity = 0.7});
            p.texts.push_back({.text = kFooterCancel, .box = cancelBox(p.rect, measurer), .size = kCancelSize, .role = overCancel_ ? Role::Accent : Role::Text,
                               .opacity = overCancel_ ? 1 : 0.5, .underlined = true});
            break;
        }
        case FooterState::Error: {
            const std::string text = message_.value_or(kFooterFailed);
            p.texts.push_back({.text = text, .box = centred(measured(text, kMessageSize, measurer), p.rect, 0), .size = kMessageSize, .role = Role::Red});
            break;
        }
        case FooterState::Thumbnails: {
            if (thumbnails_.empty()) break;
            std::string text = std::to_string(thumbnails_.size()) + " images found";
            if (!note_.empty()) text += ". " + note_;
            Size size = measured(text, kCountSize, measurer);
            if (!note_.empty() && size.w > p.rect.w) size = measured(text = note_, kCountSize, measurer);   // the pictures can be counted
            Rect box = centred(size, p.rect, 0);
            box.y = p.rect.y + kCountTop;
            p.texts.push_back({.text = text, .box = box, .size = kCountSize, .opacity = 0.7});
            for (std::size_t i = 0; i < thumbnails_.size(); ++i) {
                const FooterThumbnail& t = thumbnails_[i];
                FooterPlan::Thumbnail out{.picture = t.picture, .box = thumbnailBox(i, p.rect), .fitted = {}, .lit = lit_ == i, .label = {}};
                out.fitted = aspectFit(t.size, out.box);
                if (t.label) {
                    out.label = FooterText{.text = *t.label, .box = {out.box.x - kLabelWider, out.box.bottom() + kLabelTop, kThumbnail + 2 * kLabelWider, kLabelHeight},
                                           .size = kLabelSize, .opacity = 0.5};
                }
                p.thumbnails.push_back(std::move(out));
            }
            break;
        }
    }
    return p;
}

JL_COMPONENT_END
