//
//  LinkPickerModel.cpp
//  foo_plorg
//

#include "plorg/LinkPickerModel.h"

#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(plorg)

namespace {

std::unique_ptr<PickerItem> makeItem(const std::string &name, bool isFolder, PickerItem *parent, const RemoteNode *node) {
    auto item = std::make_unique<PickerItem>();
    item->name = name;
    item->isFolder = isFolder;
    item->parent = parent;
    item->node = node;
    return item;
}

void showChildren(PickerItem &item) {
    item.shown.clear();
    for (const auto &child : item.children) item.shown.push_back(child.get());
}

void showAll(PickerItem &item) {
    showChildren(item);
    for (const auto &child : item.children) showAll(*child);
}

// Shows only what matches, and the folders that is in. False: nothing does.
bool showMatching(PickerItem &item, const std::string &text) {
    item.shown.clear();
    for (const auto &child : item.children) {
        const bool matches = text::find(child->name, text, text::FoldCase | text::FoldDiacritics).has_value();
        if (matches) showAll(*child);
        if (matches || showMatching(*child, text)) item.shown.push_back(child.get());
    }
    return !item.shown.empty();
}

std::string inQuotes(const std::string &s) {
    return "\u201C" + s + "\u201D";
}

} // namespace

std::vector<std::string> PickerItem::inside() const {
    if (!parent) return {};
    std::vector<std::string> out = parent->inside();
    out.push_back(name);
    return out;
}

std::string LinkPickerModel::heading() const {
    if (!importing()) return (purpose_.relinking ? "Relink " : "Link ") + inQuotes(purpose_.title) + " to a Traktor playlist";
    if (purpose_.folder.empty()) return "New playlist from Traktor";
    return "New playlist from Traktor in " + inQuotes(purpose_.folder.back());
}

void LinkPickerModel::load() {
    status_ = Status{"Reading Traktor's collection...", true};
    services_.links.loadRemote(life_.guard([this](std::shared_ptr<const RemoteNode> root, const std::optional<std::string> &problem) { loaded(std::move(root), problem); }));
}

void LinkPickerModel::loaded(std::shared_ptr<const RemoteNode> root, const std::optional<std::string> &problem) {
    if (!root) {
        status_ = Status{problem.value_or("Traktor's collection can't be read."), false};
        return view_.loaded();
    }
    remote_ = std::move(root);
    root_ = makeItem(remote_->name, true, nullptr, remote_.get());
    root_->expanded = true;
    addChildren(remote_->children, *root_, services_.links.links());
    showAll(*root_);
    // Something new can be put at the top, so that must be there to select.
    top_ = {root_.get()};
    status_.reset();
    if (root_->children.empty()) status_ = Status{"There are no playlists in Traktor.", false};
    view_.loaded();
    selectionChanged();
}

// foobar2000's playlist of this link is gone. (One whose Traktor playlist is
// gone does not show up here.)
bool LinkPickerModel::isGone(const LinkInfo &link) const {
    if (link.state != LinkState::Broken || !services_.ids->available()) return false;
    const auto id = Uuid::parse(link.playlistId);
    return !id || !services_.ids->find(*id);
}

void LinkPickerModel::addChildren(const std::vector<RemoteNode> &nodes, PickerItem &parent, const std::vector<LinkInfo> &links) {
    for (const RemoteNode &node : nodes) {
        parent.children.push_back(makeItem(node.name, node.isFolder, &parent, &node));
        PickerItem &item = *parent.children.back();
        if (node.isFolder) {
            addChildren(node.children, item, links);
            continue;
        }
        if (node.problem && !node.problem->empty()) {
            const size_t first = text::nextCharacter(*node.problem, 0);
            item.problem = text::upper(node.problem->substr(0, first)) + node.problem->substr(first);
        }
        for (const LinkInfo &link : links) {
            if (link.remoteId != node.remoteId) continue;
            item.deadLink.reset();
            item.linkedTo.reset();
            if (isGone(link)) item.deadLink = link.id;
            else item.linkedTo = link.playlistName;
        }
        if (item.linkedTo && !importing() && !item.problem) item.problem = "Linked already";
    }
}

const std::vector<PickerItem *> &LinkPickerModel::top() const {
    return root_ && importing() ? root_->shown : top_;
}

std::optional<LinkPickerModel::Found> LinkPickerModel::search(const std::string &typed) {
    if (!root_) return std::nullopt;
    const std::string text(text::trim(typed, text::TrimSet::Whitespace));
    searching_ = !text.empty();
    bool any = true;
    if (searching_) any = showMatching(*root_, text);
    else showAll(*root_);
    status_.reset();
    if (!any) status_ = Status{"No playlist has that name.", false};
    // With no row selected, the down arrow goes to the first playlist found.
    return Found{!searching_, searching_ && selected_ && selected_->isFolder ? nullptr : selected_};
}

PickerItem *LinkPickerModel::firstPick(std::span<PickerItem *const> rows) {
    const auto found = std::ranges::find_if(rows, [](const PickerItem *item) { return !item->isFolder && !item->problem; });
    return found == rows.end() ? nullptr : *found;
}

// What opens and closes in a search is not the user's doing.
void LinkPickerModel::expansionChanged(PickerItem &item, bool expanded) {
    if (!searching_) item.expanded = expanded;
}

void LinkPickerModel::select(PickerItem *item) {
    selected_ = item;
    selectionChanged();
}

void LinkPickerModel::setKeepLinked(bool on) {
    keepLinked_ = on;
    selectionChanged();
}

void LinkPickerModel::selectionChanged() {
    message_.clear();
    if (keepLinked_ && selected_ && selected_->linkedTo) message_ = "This Traktor playlist is linked already.";
    view_.refresh();
}

LinkPickerModel::Buttons LinkPickerModel::buttons() const {
    Buttons out;
    const bool linked = keepLinked_ && selected_ && selected_->linkedTo;
    out.pick = selected_ && !selected_->isFolder && !linked && !busy_ && !finished_;
    out.start = !selected_ || selected_->node;
    out.create = root_ != nullptr;
    out.list = out.keepLinked = !busy_ && !finished_;
    out.finished = finished_;
    out.busy = busy_;
    return out;
}

LinkPickerModel::Row LinkPickerModel::row(const PickerItem &item) const {
    Row out{.name = item.name, .note = {}, .toolTip = {}, .usable = !item.problem, .isNew = !item.node};
    if (item.linkedTo) out.toolTip = "Linked to " + inQuotes(*item.linkedTo);
    if (item.deadLink) out.toolTip = "The playlist it was linked to is gone.";
    if (out.isNew) {
        out.note = "New";
        out.toolTip = "It is made when Traktor's collection is next written.";
    } else if (item.linkedTo) {
        out.note = "Linked";
    } else if (item.problem) {
        out.note = *item.problem;
        out.toolTip = item.problem;
    } else if (!item.isFolder) {
        out.note = item.node->trackCount == 1 ? "1 track" : services_.number(item.node->trackCount) + " tracks";
    }
    return out;
}

LinkPickerModel::NameQuestion LinkPickerModel::question(bool isFolder) const {
    PickerItem *folder = !selected_ ? root_.get() : selected_->isFolder ? selected_ : selected_->parent;
    return {.title = isFolder ? "New folder in Traktor" : "New playlist in Traktor",
            .place = folder == root_.get() ? "At the top, outside of all folders." : "In the folder " + inQuotes(folder->name) + ".",
            .suggestion = isFolder ? "New Folder" : purpose_.title,
            .folder = folder,
            .isFolder = isFolder};
}

std::optional<std::string> LinkPickerModel::whyNotName(const std::string &name) const {
    return services_.links.whyNotName(std::string(text::trim(name)));
}

LinkPickerModel::Added LinkPickerModel::add(const NameQuestion &question, const std::string &typed) {
    const std::string name(text::trim(typed));
    PickerItem &folder = *question.folder;
    if (question.isFolder) {
        for (const auto &item : folder.children) {
            if (item->isFolder && item->name == name) return {*item, false};
        }
    }
    folder.children.insert(folder.children.begin(), makeItem(name, question.isFolder, &folder, nullptr));
    searching_ = false;
    showAll(*root_);
    status_.reset();
    return {*folder.children.front(), true};
}

bool LinkPickerModel::pick(LinkStart start) {
    if (!selected_ || selected_->isFolder) return true;
    if (importing()) {
        import(*selected_);
        return true;
    }
    if (const auto problem = linkTo(*selected_, start)) {
        message_ = *problem;
        view_.refresh();
        return false;
    }
    view_.close();
    return true;
}

std::optional<std::string> LinkPickerModel::linkTo(PickerItem &item, LinkStart start) {
    if (const auto dead = std::exchange(item.deadLink, std::nullopt)) services_.links.unlink(*dead);
    if (item.node && purpose_.relinking) return services_.links.relink(*purpose_.relinking, *item.node, start);
    if (item.node) return services_.links.link(*purpose_.playlistName, *item.node, start);
    // Only a Traktor playlist that is there can take over a link.
    if (const auto old = std::exchange(purpose_.relinking, std::nullopt)) services_.links.unlink(*old);
    return services_.links.linkToNew(*purpose_.playlistName, item.name, item.parent->inside());
}

void LinkPickerModel::import(PickerItem &item) {
    if (keepLinked_) {
        if (const auto dead = std::exchange(item.deadLink, std::nullopt)) services_.links.unlink(*dead);
    }
    busy_ = true;
    selectionChanged();
    services_.links.import(*item.node, purpose_.folder, keepLinked_,
                           life_.guard([this](const std::optional<std::string> &newName, const std::string &message) { imported(newName, message); }));
}

void LinkPickerModel::imported(const std::optional<std::string> &newName, const std::string &message) {
    busy_ = false;
    selectionChanged();
    if (newName && purpose_.imported) purpose_.imported(*newName);
    if (newName && message.empty()) return view_.close();
    message_ = message;
    // It is there, so all that is left is to read the message.
    finished_ = newName.has_value();
    view_.refresh();
}

JL_COMPONENT_END
