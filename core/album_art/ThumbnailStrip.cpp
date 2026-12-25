#include "album_art/ThumbnailStrip.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

std::optional<std::string> keyOf(const RemoteArtwork& a) { return a.thumbnailUrl && !a.thumbnailUrl->empty() ? a.thumbnailUrl : a.fullUrl; }

}  // namespace

void ThumbnailStrip::setResults(std::vector<RemoteArtwork> results) {
    results_.clear();
    for (RemoteArtwork& a : results) results_.push_back(std::make_shared<const RemoteArtwork>(std::move(a)));
    if (results_.empty()) return;
    const std::vector<Found> first(results_.begin(), results_.begin() + static_cast<std::ptrdiff_t>(std::min(results_.size(), kMost)));
    for (const Found& result : first) fetch(result);
    show();
}

void ThumbnailStrip::fetch(const Found& result) {
    const std::optional<std::string> key = keyOf(*result);
    if (!key || pictures_.contains(*key) || !asked_.insert(*key).second) return;
    HttpRequest request;
    request.url = result->thumbnailUrl ? *result->thumbnailUrl : *result->fullUrl;
    request.idleTimeout = kIdleTimeout;
    const auto done = std::make_shared<std::function<void(SharedBytes)>>(life_.guard([this, result, key = *key](SharedBytes bytes) { landed(result, key, std::move(bytes)); }));
    http_->send(std::move(request), cancel_, [done, executor = executor_](jl::Result<HttpResponse> r) {
        SharedBytes bytes = r ? std::make_shared<const Bytes>(std::move(r.value().body)) : nullptr;   // whatever the status is
        executor->postMain([done, bytes = std::move(bytes)] { (*done)(bytes); });
    });
}

// Of a cancelled one too, which then counts as failed.
void ThumbnailStrip::landed(const Found& result, const std::string& key, SharedBytes bytes) {
    asked_.erase(key);
    if (!placeOf(result)) return;
    pictures_[key] = client_.thumbnail(std::move(bytes));
    show();
}

void ThumbnailStrip::show() {
    std::vector<Item> items;
    std::vector<Found> shown;
    for (std::size_t i = 0; i < results_.size() && i < kMost; ++i) {
        const std::optional<std::string> key = keyOf(*results_[i]);
        const auto picture = key ? pictures_.find(*key) : pictures_.end();
        if (picture == pictures_.end()) continue;
        items.push_back({picture->second, i});
        shown.push_back(results_[i]);
    }
    if (items.empty()) return;
    shown_ = std::move(shown);
    client_.showThumbnails(items);
}

void ThumbnailStrip::cancel() {
    cancel_.cancel();
    cancel_ = CancelToken();
    asked_.clear();
}

void ThumbnailStrip::forget() {
    results_.clear();
    shown_.clear();
    pictures_.clear();
}

std::optional<std::size_t> ThumbnailStrip::placeOf(const Found& result) const {
    for (std::size_t i = 0; i < results_.size(); ++i) if (results_[i] == result || *results_[i] == *result) return i;
    return std::nullopt;
}

std::optional<std::size_t> ThumbnailStrip::resultAt(std::ptrdiff_t item) const {
    if (item < 0 || static_cast<std::size_t>(item) >= shown_.size()) return std::nullopt;
    return placeOf(shown_[static_cast<std::size_t>(item)]);
}

JL_COMPONENT_END
