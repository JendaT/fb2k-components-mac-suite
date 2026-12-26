//
//  LinkReviewModel.cpp
//  foo_plorg
//

#include "plorg/LinkReviewModel.h"

#include "common/Text.h"
#include "plorg/PathCodec.h"

#include <algorithm>
#include <map>
#include <set>

JL_COMPONENT_BEGIN(plorg)

namespace {

std::string longName(const std::string &playlistName) {
    return text::join(splitEncodedName(playlistName), " / ");
}

const LinkLines &noLines() {
    static const LinkLines none = std::make_shared<const std::vector<LinkLine>>();
    return none;
}

} // namespace

// Much to be removed is something the user has to agree to.
void LinkReviewModel::Item::decisionChanged() {
    const std::optional<std::string> before = preview_ ? preview_->removalWarning : std::nullopt;
    preview_.reset();
    const LinkPreview *now = preview();
    if (now && now->removalWarning && now->removalWarning != before) ticked = false;
}

void LinkReviewModel::Item::take(const LinkReviewPtr &taken) {
    if (taken == review) return;
    const bool first = !review;
    review = taken;
    if (!review) {
        preview_.reset();
        return;
    }
    if (result && (result->outcome == LinkOutcome::Done || result->outcome == LinkOutcome::Later)) result.reset();
    if (!first) return decisionChanged();
    mode = review->suggestedMode;
    order = LinkOrder::Remote;
    preview_.reset();
    ticked = !preview()->removalWarning;
}

const LinkPreview *LinkReviewModel::Item::preview() {
    if (!preview_ && review) {
        preview_ = review->preview(mode, LinkOrder::Auto);
        if (preview_->orderConflict) preview_ = review->preview(mode, order);
    }
    return preview_ ? &*preview_ : nullptr;
}

std::optional<std::string> LinkReviewModel::Item::message() const {
    if (updating) return "Updating...";
    if (!result) return review ? std::nullopt : std::optional(link.sentence);
    if (!result->message.empty()) return result->message;
    return result->outcome == LinkOutcome::Done ? "Updated." : link.sentence;
}

void LinkReviewModel::open(const std::optional<std::string> &linkId, bool wasOpen) {
    if (linkId) wanted_ = linkId;
    takeReviews(linkId);
    if (linkId || !wasOpen) links_.checkNow();
}

void LinkReviewModel::linksChanged(bool open) {
    if (open || busy_) takeReviews();
}

void LinkReviewModel::closed() {
    wanted_.reset();
    std::erase_if(items_, [](const Item &item) { return !item.updating; });
    refresh();
}

// The links' present reviews, without losing what the user chose.
void LinkReviewModel::takeReviews(const std::optional<std::string> &show) {
    if (!links_.active()) {  // what was asked of it gets no answer any more
        life_.renew();
        busy_ = false;
        items_.clear();
        return refresh();
    }
    std::map<std::string, LinkReviewPtr> reviews;
    for (const LinkReviewPtr &review : links_.reviews()) reviews[review->linkId] = review;

    std::set<std::string> there;
    for (LinkInfo &link : links_.links()) {
        there.insert(link.id);
        const auto found = reviews.find(link.id);
        const LinkReviewPtr review = found == reviews.end() ? nullptr : found->second;
        auto item = std::ranges::find(items_, link.id, [](const Item &i) { return i.link.id; });
        if (item == items_.end()) {
            if (!review && link.id != wanted_) continue;
            item = items_.insert(item, Item());
        }
        item->link = std::move(link);
        // What is being updated keeps showing what that is.
        if (review || !item->updating) item->take(review);
    }
    std::erase_if(items_, [&](const Item &item) {
        if (!there.contains(item.link.id)) return true;
        return !item.review && !item.updating && !item.result && item.link.id != wanted_;
    });
    refresh(show);
}

void LinkReviewModel::selectLink(const std::string &linkId) {
    const auto item = std::ranges::find(items_, linkId, [](const Item &i) { return i.link.id; });
    if (item != items_.end()) selected_ = static_cast<size_t>(item - items_.begin());
}

// The link that was selected stays so; if it is gone, the first one is.
void LinkReviewModel::refresh(const std::optional<std::string> &show) {
    selected_.reset();
    selectLink(shown_);
    if (!selected_ && !items_.empty()) selected_ = 0;
    if (show) selectLink(*show);
    shown_ = selected_ ? items_[*selected_].link.id : "";
    changed_();
}

void LinkReviewModel::select(size_t index) {
    if (index >= items_.size()) return;
    selected_ = index;
    shown_ = items_[index].link.id;
}

std::string LinkReviewModel::whyNothing() {
    if (auto problem = links_.problem()) return *problem;
    if (!links_.active()) return "Linking with Traktor is off in the preferences.";
    const std::vector<LinkInfo> links = links_.links();
    if (links.empty()) return "No playlist is linked.";
    if (std::ranges::any_of(links, [](const LinkInfo &link) { return link.state == LinkState::NotChecked; })) return "The playlists are being compared...";
    return "There is nothing to update.";
}

LinkReviewModel::Row LinkReviewModel::row(size_t index) {
    Item &item = items_.at(index);
    const LinkPreview *preview = item.preview();
    Row out;
    out.name = splitEncodedName(item.link.playlistName).back();
    out.detail = item.message().value_or(preview ? preview->summary : "");
    out.toolTip = longName(item.link.playlistName) + '\n' + out.detail;
    out.canTick = item.review && !item.updating;
    out.ticked = item.ticked;
    out.tickLabel = "Update " + out.name;
    if (item.review || item.updating) return out;
    out.icon = Icon::Link;
    if (item.result) {
        switch (item.result->outcome) {
            case LinkOutcome::Done: out.icon = Icon::Done; break;
            case LinkOutcome::Later: out.icon = Icon::Clock; break;
            case LinkOutcome::Changed:
            case LinkOutcome::Failed: out.icon = Icon::Warning; break;
        }
    }
    return out;
}

LinkReviewModel::Details LinkReviewModel::details() {
    Details out;
    out.lines = noLines();
    Item *item = current();
    if (!item) return out;
    const std::string &remote = out.remoteName = item->link.remoteName;
    const LinkPreview *preview = item->preview();
    out.name = longName(item->link.playlistName);
    out.path = remote + ": " + item->link.remotePath;
    std::vector<std::string> notes;
    if (auto message = item->message()) notes.push_back(*message);
    if (!item->updating && item->review) notes.insert(notes.end(), item->review->notes.begin(), item->review->notes.end());
    out.notes = text::join(notes, " ");

    out.undecided = item->review != nullptr;
    out.canDecide = !item->updating;
    out.modes = {{LinkMode::Merge, "Merge"}, {LinkMode::TakeRemote, "Take " + remote + "'s"}, {LinkMode::TakeHub, "Take foobar2000's"}};
    out.orders = {{LinkOrder::Remote, remote + "'s"}, {LinkOrder::Hub, "foobar2000's"}};
    out.mode = item->mode;
    out.order = item->order;
    out.lines = preview ? preview->lines : links_.waitingLines(item->link.id);
    if (preview) {
        out.warning = preview->removalWarning;
        out.askOrder = preview->orderConflict;
        out.noChanges = out.lines->empty();
    }
    out.reasons = std::ranges::any_of(*out.lines, [](const LinkLine &line) { return !line.reason.empty(); });
    return out;
}

LinkReviewModel::Buttons LinkReviewModel::buttons() const {
    bool open = false, ticked = false;
    for (const Item &item : items_) {
        if (!item.review || item.updating) continue;
        open = true;
        if (item.ticked) ticked = true;
    }
    const Item *item = selected_ ? &items_[*selected_] : nullptr;
    return {.skip = item && item->review && !item->updating, .update = ticked && !busy_, .later = open ? "Later" : "Close"};
}

void LinkReviewModel::setTicked(size_t index, bool on) {
    if (index < items_.size()) items_[index].ticked = on;
}

bool LinkReviewModel::toggleSelected() {
    Item *item = current();
    if (!item || !item->review || item->updating) return false;
    item->ticked = !item->ticked;
    return true;
}

void LinkReviewModel::setMode(LinkMode mode) {
    if (Item *item = current()) {
        item->mode = mode;
        item->decisionChanged();
    }
}

void LinkReviewModel::setOrder(LinkOrder order) {
    if (Item *item = current()) {
        item->order = order;
        item->decisionChanged();
    }
}

void LinkReviewModel::skip() {
    Item *item = current();
    if (!item || !item->review || item->updating) return;
    item->result.reset();
    const std::string linkId = item->link.id;
    if (linkId == wanted_) wanted_.reset();
    links_.skip(linkId);
}

void LinkReviewModel::update() {
    if (busy_) return;
    std::vector<LinkChoice> choices;
    for (Item &item : items_) {
        if (!item.review || !item.ticked) continue;
        choices.push_back({item.review, item.mode, item.preview()->orderConflict ? item.order : LinkOrder::Auto});
        item.updating = true;
        item.result.reset();
    }
    if (choices.empty()) return;
    busy_ = true;
    refresh();
    links_.apply(std::move(choices), life_.guard([this](const std::vector<LinkResult> &results) { updated(results); }));
}

void LinkReviewModel::updated(const std::vector<LinkResult> &results) {
    busy_ = false;
    for (Item &item : items_) {
        item.updating = false;
        for (const LinkResult &result : results) {
            if (result.linkId != item.link.id) continue;
            item.result = result;
            // What the user agreed to is not what there is now.
            if (result.outcome == LinkOutcome::Changed) item.ticked = false;
        }
    }
    takeReviews();
}

std::string_view kindText(LinkRow::Kind kind) {
    switch (kind) {
        case LinkRow::Kind::Added: return "Added";
        case LinkRow::Kind::Removed: return "Removed";
        case LinkRow::Kind::Moved: return "New order";
        case LinkRow::Kind::Waiting: return "Waiting";
    }
    return "";
}

JL_COMPONENT_END
