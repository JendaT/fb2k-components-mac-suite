#include "album_art/FooterModel.h"
#include "album_art/RemoteArtwork.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr double kThumbnail = 48, kGap = 8, kThumbnailTop = 3;      // in the strip, with room for the ring of the keyboard's focus
constexpr double kRowSide = 8;
constexpr double kCountTop = 4, kCountSize = 10;
constexpr double kLabelSize = 8, kLabelTop = 1, kLabelHeight = 11, kLabelWider = 4;   // on each side than the picture
constexpr double kMessageSize = 11, kMessageEdge = 8;               // kMessageEdge: above and below at least
constexpr double kClose = 20, kCloseEdge = 4;
constexpr double kTextSide = kClose + 2 * kCloseEdge, kNarrowest = 40;   // on both sides, so that the text stays in the middle
constexpr double kCancelTop = 6;
constexpr Size kCancel{68, 20};
constexpr int kMostLines = 6;

}  // namespace

// State

void FooterModel::set(FooterState state, std::optional<std::string> message, std::vector<FooterThumbnail> thumbnails) {
    const bool changed = state_ != state;
    state_ = state;
    message_ = std::move(message);
    thumbnails_ = std::move(thumbnails);
    if (state != FooterState::Searching) stopDots();
    if (changed) client_.footerStateChanged();
    if (changed || state != FooterState::Idle) client_.footerChanged();
}

void FooterModel::searchStarted() {
    errorTimer_.reset();
    note_.clear();
    searching(kFooterStarting);
}

void FooterModel::searching(std::optional<std::string> message) {
    set(FooterState::Searching, std::move(message));
    if (dotsTimer_) return;
    dots_ = 0;
    dotsTimer_ = executor_->every(kDotsPause, Millis(0), [this] {
        ++dots_;
        client_.footerChanged();
    }, WhileTracking::Wait);
}

void FooterModel::setNote(std::string note) {
    note_ = std::move(note);
    if (state_ == FooterState::Thumbnails) client_.footerChanged();
}

void FooterModel::showThumbnails(std::vector<FooterThumbnail> thumbnails) {
    set(FooterState::Thumbnails, std::nullopt, std::move(thumbnails));
}

void FooterModel::showError(std::optional<std::string> message) {
    set(FooterState::Error, std::move(message));
}

void FooterModel::showPassingError(std::optional<std::string> message) {
    showError(std::move(message));
    errorTimer_ = executor_->after(kErrorStays, [this] {
        if (state_ == FooterState::Error) hide();
    });
}

void FooterModel::hide() {
    errorTimer_.reset();
    note_.clear();
    set(FooterState::Idle, std::nullopt);
}

void FooterModel::stopDots() {
    dotsTimer_.reset();
    dots_ = 0;
}

// Places

FooterPlan FooterModel::plan(double width, TextMeasurer& measurer) const {
    FooterPlan p;
    if (state_ == FooterState::Idle) return p;
    p.height = kHeight;
    p.close = {width - kCloseEdge - kClose, kCloseEdge, kClose, kClose};
    const double room = std::max(kNarrowest, width - 2 * kTextSide);
    const auto message = [&](std::string text, double size, Role role, std::string_view longest) {
        const double height = measurer.wrappedHeight(longest, Font{.size = size, .weight = 400}, room, kMostLines);
        p.message = FooterText{.text = std::move(text), .box = {(width - room) / 2, 0, room, height}, .size = size, .role = role, .most = kMostLines};
        return height;
    };
    switch (state_) {
        case FooterState::Idle: break;
        case FooterState::Searching: {
            const std::string text = message_.value_or(kFooterSearching);
            const double lines = message(text + std::string(dots_ % 4, '.'), kMessageSize, Role::SecondaryText, text + "...");   // the dots don't move the rest
            const double all = lines + kCancelTop + kCancel.h;
            p.height = std::max(p.height, all + 2 * kMessageEdge);
            p.message->box.y = (p.height - all) / 2;
            p.cancel = {(width - kCancel.w) / 2, p.message->box.bottom() + kCancelTop, kCancel.w, kCancel.h};
            break;
        }
        case FooterState::Error: {
            const std::string text = message_.value_or(kFooterFailed);
            const double lines = message(text, kMessageSize, Role::Red, text);
            p.height = std::max(p.height, lines + 2 * kMessageEdge);
            p.message->box.y = (p.height - lines) / 2;
            break;
        }
        case FooterState::Thumbnails: {
            if (thumbnails_.empty()) break;
            std::string text = imagesFound(thumbnails_.size());
            if (!note_.empty()) {
                text += ". " + note_;
                if (measurer.measure(text, Font{.size = kCountSize, .weight = 400}).width > room) text = note_;   // the pictures can be counted
            }
            const double lines = message(text, kCountSize, Role::SecondaryText, text);
            p.message->box.y = kCountTop;
            p.strip = {0, kCountTop + lines, width, kThumbnailTop + kThumbnail + kLabelTop + kLabelHeight};
            p.height = std::max(p.height, p.strip.bottom());
            const double n = static_cast<double>(thumbnails_.size()), all = n * kThumbnail + (n - 1) * kGap;
            p.row = std::max(width, all + 2 * kRowSide);
            Rect box{(p.row - all) / 2, kThumbnailTop, kThumbnail, kThumbnail};
            for (const FooterThumbnail& t : thumbnails_) {
                FooterPlan::Thumbnail out{.picture = t.picture, .box = box, .fitted = aspectFit(t.size, box), .label = {}, .spoken = t.spoken};
                if (t.label) out.label = FooterText{.text = *t.label, .box = {box.x - kLabelWider, box.bottom() + kLabelTop, kThumbnail + 2 * kLabelWider, kLabelHeight}, .size = kLabelSize};
                p.thumbnails.push_back(std::move(out));
                box.x += kThumbnail + kGap;
            }
            break;
        }
    }
    return p;
}

JL_COMPONENT_END
