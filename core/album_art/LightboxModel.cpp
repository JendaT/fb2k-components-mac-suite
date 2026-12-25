#include "album_art/LightboxModel.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

std::shared_ptr<LightboxModel> LightboxModel::create(std::vector<RemoteArtwork> results, std::size_t first, std::shared_ptr<HttpClient> http,
                                                     std::shared_ptr<Executor> executor, std::shared_ptr<Client> client) {
    return std::shared_ptr<LightboxModel>(new LightboxModel(std::move(results), first, std::move(http), std::move(executor), std::move(client)));
}

LightboxModel::LightboxModel(std::vector<RemoteArtwork> results, std::size_t first, std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor,
                             std::shared_ptr<Client> client)
    : results_(std::move(results)), http_(std::move(http)), executor_(std::move(executor)), client_(std::move(client)), at_(std::min(first, results_.size() - 1)) {
    for (std::size_t i = 0; i < results_.size(); ++i) shown_.push_back(i);
}

// Only the picture that the user has clicked on is ticked, not one of each type: the button would promise pictures that never
// were loaded.
void LightboxModel::start() {
    ticked_[shown().type] = shown_[at_];
    preticked_ = shown().type;
    client_->filtersChanged();
    show();
}

std::vector<LightboxModel::Filter> LightboxModel::filters() const {
    const auto label = [](const char* name, std::size_t count) { return std::string(name) + " (" + std::to_string(count) + ")"; };
    std::vector<Filter> all{{.type = std::nullopt, .label = label("All", results_.size()), .selected = !filter_}};
    for (const RemoteType type : {RemoteType::Front, RemoteType::Back, RemoteType::Disc, RemoteType::Booklet, RemoteType::Artist, RemoteType::Other}) {
        const auto count = std::count_if(results_.begin(), results_.end(), [type](const RemoteArtwork& a) { return a.type == type; });
        if (count > 0) all.push_back({.type = type, .label = label(remoteTypeName(type), static_cast<std::size_t>(count)), .selected = filter_ == type});
    }
    return all;
}

void LightboxModel::showFilter(std::size_t which) {
    const std::vector<Filter> all = filters();
    if (which >= all.size()) return;
    filter_ = all[which].type;
    shown_.clear();
    for (std::size_t i = 0; i < results_.size(); ++i) if (!filter_ || results_[i].type == *filter_) shown_.push_back(i);
    at_ = 0;
    client_->filtersChanged();
    show();
}

void LightboxModel::step(int by) {
    at_ = (at_ + (by < 0 ? shown_.size() - 1 : 1)) % shown_.size();
    show();
}

void LightboxModel::show() {
    const RemoteArtwork& a = shown();
    view_.canStep = shown_.size() > 1;
    view_.info = std::to_string(at_ + 1) + " of " + std::to_string(shown_.size()) + " - " + remoteTypeName(a.type);
    if (!a.variants.empty()) view_.info += " (" + text::join(a.variants, ", ") + ")";
    if (a.resolution.w > 0) view_.info += " - " + num::fixed(a.resolution.w, 0) + "x" + num::fixed(a.resolution.h, 0);
    view_.info += " from " + a.sourceName;
    updateTick();
    load(false);
}

// Loading

void LightboxModel::load(bool thumbnail) {
    const RemoteArtwork& a = shown();
    std::optional<std::string> url = thumbnail ? a.thumbnailUrl : a.fullUrl;
    if (!url) url = a.thumbnailUrl ? a.thumbnailUrl : a.fullUrl;
    if (!url) {
        fail("No image URL available");
        return;
    }
    if (const AnyPicture* known = cache_.get(*url)) {              // what is under way goes on, and its spinner too
        take(AnyPicture(*known));
        return;
    }

    stopDownload();
    download_ = std::make_shared<Download>(Download{.result = shown_[at_], .url = *url, .thumbnail = thumbnail});
    view_.picture = nullptr;
    view_.loading = true;
    view_.error.reset();
    view_.canConfirm = false;
    HttpRequest request;
    request.url = *url;
    http_->send(std::move(request), download_->token, [self = shared_from_this(), download = download_](jl::Result<HttpResponse> r) mutable {
        SharedBytes bytes = r ? std::make_shared<const Bytes>(std::move(r.value().body)) : nullptr;   // whatever the status is
        const auto executor = self->executor_;                     // self goes along, to end on the main thread
        executor->postMain([self = std::move(self), download, bytes = std::move(bytes)] { self->landed(*download, bytes); });
    });
    client_->changed();
}

// A cancelled download lands too, and counts as failed. It does so at once: a client may tell of it so late that the same
// picture is shown and loading again, and the failure would be taken for the new download's.
void LightboxModel::stopDownload() {
    if (!download_) return;
    download_->token.cancel();
    executor_->postMain([self = shared_from_this(), download = download_] { self->landed(*download, nullptr); });
}

void LightboxModel::landed(Download& download, SharedBytes bytes) {
    if (std::exchange(download.ended, true)) return;
    view_.loading = false;
    if (shown_[at_] != download.result) {
        client_->changed();
        return;
    }
    const char* failure = "Failed to load image";
    if (bytes) {
        const Decoded decoded = client_->decode(std::move(bytes));
        if (decoded.picture) {
            cache_.put(download.url, decoded.picture, decoded.bytes);
            take(decoded.picture);
            return;
        }
        failure = "Invalid image data";
    }
    if (!download.thumbnail && shown().thumbnailUrl) load(true);
    else fail(failure);
}

void LightboxModel::take(const AnyPicture& picture) {
    picture_ = picture;
    view_.picture = picture;
    view_.error.reset();
    const RemoteType type = shown().type;
    const auto ticked = ticked_.find(type);
    if (preticked_ == type && ticked != ticked_.end() && results_[ticked->second] == shown()) pictures_[type] = picture;
    updateTick();
    updateConfirm();
    client_->changed();
}

void LightboxModel::fail(const char* message) {
    view_.error = message;
    picture_ = nullptr;
    updateTick();
    updateConfirm();
    client_->changed();
}

// The choice

void LightboxModel::updateTick() {
    const auto ticked = ticked_.find(shown().type);
    view_.ticked = ticked != ticked_.end() && results_[ticked->second] == shown();
    view_.canTick = picture_ != nullptr;
}

void LightboxModel::updateConfirm() {
    view_.confirm = ticked_.empty() ? kConfirm : std::string(kConfirm) + " (" + std::to_string(ticked_.size()) + ")";
    view_.canConfirm = !ticked_.empty();
}

void LightboxModel::setTicked(bool on) {
    if (!picture_) return;
    const RemoteType type = shown().type;
    view_.ticked = on;
    if (on) {
        ticked_[type] = shown_[at_];
        pictures_[type] = picture_;
    } else {
        ticked_.erase(type);
        pictures_.erase(type);
    }
    updateConfirm();
    client_->changed();
}

bool LightboxModel::key(const KeyInput& key) {
    switch (key.key) {
        case Key::Left:  step(-1); return true;
        case Key::Right: step(1); return true;
        case Key::Space: setTicked(!view_.ticked); return true;
        case Key::Character:
            if (key.text.size() != 1 || key.text[0] < '1' || key.text[0] > '9') return false;
            showFilter(static_cast<std::size_t>(key.text[0] - '1'));
            return true;
        default: return false;
    }
}

// The end

void LightboxModel::cancel() {
    const auto self = shared_from_this();                          // the client may let go of it
    stopDownload();
    const bool tell = !std::exchange(told_, true);
    client_->close();
    if (tell) client_->cancelled();
}

void LightboxModel::confirm() {
    std::erase_if(ticked_, [this](const auto& t) { return !pictures_.contains(t.first); });   // those that never came
    if (ticked_.empty()) {
        updateConfirm();
        client_->changed();
        return;
    }
    const auto self = shared_from_this();
    told_ = true;
    stopDownload();
    client_->close();
    std::vector<ChosenPicture> chosen;
    for (const auto& [type, result] : ticked_) chosen.push_back({results_[result], pictures_.at(type)});
    client_->chosen(std::move(chosen));
}

void LightboxModel::windowClosed() {
    if (!std::exchange(told_, true)) client_->cancelled();
}

JL_COMPONENT_END
