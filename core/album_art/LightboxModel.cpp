#include "album_art/LightboxModel.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

std::shared_ptr<LightboxModel> LightboxModel::create(std::vector<RemoteArtwork> results, std::size_t first, std::shared_ptr<PictureLoader> loader,
                                                     std::shared_ptr<Client> client) {
    return std::shared_ptr<LightboxModel>(new LightboxModel(std::move(results), first, std::move(loader), std::move(client)));
}

LightboxModel::LightboxModel(std::vector<RemoteArtwork> results, std::size_t first, std::shared_ptr<PictureLoader> loader, std::shared_ptr<Client> client)
    : results_(std::move(results)), loader_(std::move(loader)), client_(std::move(client)) {
    first = std::min(first, results_.size() - 1);
    withOthers_ = results_[first].match.level == MatchLevel::Wrong;
    list();
    at_ = static_cast<std::size_t>(std::ranges::find(shown_, first) - shown_.begin());
}

// shown_ and the button for the others.
void LightboxModel::list() {
    shown_.clear();
    for (std::size_t i = 0; i < results_.size(); ++i) if (listed(results_[i]) && (!filter_ || results_[i].type == *filter_)) shown_.push_back(i);
    const auto hidden = std::ranges::count_if(results_, [this](const RemoteArtwork& a) { return !listed(a); });
    view_.others = hidden ? "Show other albums (" + std::to_string(hidden) + ")" : "";
    view_.canStep = shown_.size() > 1;
}

void LightboxModel::start() {
    following_ = shown().type;
    client_->filtersChanged();
    show();
}

std::vector<LightboxModel::Filter> LightboxModel::filters() const {
    const auto label = [](const char* name, std::size_t count) { return std::string(name) + " (" + std::to_string(count) + ")"; };
    std::vector<Filter> all{{.type = std::nullopt, .label = label("All", static_cast<std::size_t>(std::ranges::count_if(results_, [this](const RemoteArtwork& a) { return listed(a); }))), .selected = !filter_}};
    for (const RemoteType type : {RemoteType::Front, RemoteType::Back, RemoteType::Disc, RemoteType::Booklet, RemoteType::Artist, RemoteType::Icon, RemoteType::Other}) {
        const auto count = std::count_if(results_.begin(), results_.end(), [this, type](const RemoteArtwork& a) { return a.type == type && listed(a); });
        if (count > 0) all.push_back({.type = type, .label = label(remoteTypeName(type), static_cast<std::size_t>(count)), .selected = filter_ == type});
    }
    return all;
}

void LightboxModel::showFilter(std::size_t which) {
    const std::vector<Filter> all = filters();
    if (which >= all.size()) return;
    filter_ = all[which].type;
    list();
    at_ = 0;
    client_->filtersChanged();
    show();
}

void LightboxModel::showOthers() {
    if (withOthers_) return;
    const std::size_t here = shown_[at_];
    withOthers_ = true;
    list();
    at_ = static_cast<std::size_t>(std::ranges::find(shown_, here) - shown_.begin());
    client_->filtersChanged();
    updateInfo();
    client_->changed();
}

void LightboxModel::step(int by) {
    at_ = (at_ + (by < 0 ? shown_.size() - 1 : 1)) % shown_.size();
    show();
}

void LightboxModel::show() {
    const RemoteArtwork& a = shown();
    if (following_ == a.type && !shownIsTicked()) {
        ticked_[a.type] = shown_[at_];
        pictures_.erase(a.type);
    }
    load();
}

void LightboxModel::updateInfo() {
    const RemoteArtwork& a = shown();
    view_.reason = a.match.reason;
    const auto size = [](Size s) { return num::fixed(s.w, 0) + " x " + num::fixed(s.h, 0); };
    if (loaded_ && loaded_->file.thumbnail) {
        view_.info = "Only a small preview could be loaded (" + size(loaded_->file.pixels) + ")";
        return;
    }
    std::vector<std::string> parts{std::to_string(at_ + 1) + " of " + std::to_string(shown_.size()), remoteTypeName(a.type)};
    if (!a.variants.empty()) parts.back() += " (" + text::join(a.variants, ", ") + ")";
    if (loaded_) parts.push_back(size(loaded_->file.pixels));      // what the service says of it isn't always true
    parts.push_back(a.sourceName);
    view_.info = text::join(parts, " \xC2\xB7 ");
}

// Loading

void LightboxModel::load() {
    stopDownload();
    loaded_.reset();                                               // it may be another result's
    view_.picture = nullptr;
    view_.loading = false;
    view_.error.reset();
    updateInfo();
    const std::vector<PictureAddress> addresses = pictureAddresses(shown());
    if (addresses.empty()) {
        fail("No image URL available");
        return;
    }
    // The ticked one is what is saved. Asked for again, it could come back as the small one that stands in.
    if (const auto held = pictures_.find(shown().type); shownIsTicked() && held != pictures_.end() && !held->second.file.thumbnail) {
        take(held->second);
        return;
    }
    if (const Loaded* known = cache_.get(addresses.front().url)) {
        take(*known);
        return;
    }
    download_ = std::make_shared<CancelToken>();
    view_.loading = true;
    updateTick();
    updateConfirm();
    loader_->load(shown(), *download_, [self = shared_from_this(), download = download_](const Result<Picture>& r) { self->landed(download, r); });
    client_->changed();
}

// The loader tells of its end all the same, maybe late: landed() goes by download_.
void LightboxModel::stopDownload() {
    if (const auto download = std::exchange(download_, nullptr)) download->cancel();
}

void LightboxModel::landed(const std::shared_ptr<CancelToken>& download, const Result<Picture>& picture) {
    if (download != download_) return;
    download_ = nullptr;
    view_.loading = false;
    if (!picture) {
        fail(picture.error().kind == ErrorKind::Malformed ? "Invalid image data" : "Failed to load image");
        return;
    }
    const Decoded decoded = client_->decode(picture.value().bytes);
    if (!decoded.picture) {
        fail("Invalid image data");
        return;
    }
    Loaded loaded{picture.value(), decoded.picture};
    const std::vector<PictureAddress> addresses = pictureAddresses(shown());
    // A small one that only stands in isn't kept: the whole one may come the next time.
    if (!loaded.file.thumbnail || addresses.size() == 1) cache_.put(addresses.front().url, loaded, decoded.bytes + loaded.file.bytes->size());
    take(std::move(loaded));
}

void LightboxModel::take(Loaded picture) {
    loaded_ = std::move(picture);
    view_.picture = loaded_->shown;
    if (shownIsTicked()) pictures_.insert_or_assign(shown().type, *loaded_);
    updateInfo();
    updateTick();
    updateConfirm();
    client_->changed();
}

void LightboxModel::fail(const char* message) {
    view_.error = message;
    updateTick();
    updateConfirm();
    client_->changed();
}

// The choice

bool LightboxModel::shownIsTicked() const {
    const auto ticked = ticked_.find(shown().type);
    return ticked != ticked_.end() && (ticked->second == shown_[at_] || results_[ticked->second] == shown());   // without a link it doesn't equal itself
}

void LightboxModel::updateTick() {
    view_.ticked = shownIsTicked();
    view_.canTick = loaded_.has_value();
}

void LightboxModel::updateConfirm() {
    view_.confirm = pictures_.empty() ? kConfirm : std::string(kConfirm) + " (" + std::to_string(pictures_.size()) + ")";
    view_.canConfirm = !pictures_.empty();
}

void LightboxModel::setTicked(bool on) {
    if (!loaded_) return;
    const RemoteType type = shown().type;
    if (following_ == type) following_.reset();
    if (on) {
        ticked_[type] = shown_[at_];
        pictures_.insert_or_assign(type, *loaded_);
    } else {
        ticked_.erase(type);
        pictures_.erase(type);
    }
    updateTick();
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
    if (pictures_.empty()) return;
    const auto self = shared_from_this();
    told_ = true;
    stopDownload();
    client_->close();
    std::vector<ChosenPicture> chosen;
    for (const auto& [type, picture] : pictures_) chosen.push_back({results_[ticked_.at(type)], picture.file, picture.shown});
    client_->chosen(std::move(chosen));
}

void LightboxModel::windowClosed() {
    const auto self = shared_from_this();
    stopDownload();
    if (!std::exchange(told_, true)) client_->cancelled();
}

JL_COMPONENT_END
