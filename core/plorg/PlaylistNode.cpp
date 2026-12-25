//
//  PlaylistNode.cpp
//  foo_plorg
//

#include "plorg/PlaylistNode.h"

#include "common/Text.h"
#include "plorg/PathCodec.h"
#include "plorg/PlainSearch.h"

#include <algorithm>
#include <cstddef>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

// Quotes only delimit literal text; there is no escape for one in it.
std::string_view withoutQuotes(std::string_view s) {
    s = text::trim(s, text::TrimSet::Whitespace);
    return s.size() >= 2 && s.front() == '\'' && s.back() == '\'' ? s.substr(1, s.size() - 2) : s;
}

struct Call {
    std::vector<std::string> arguments;
    size_t end = 0;
    bool closed = false;
};

// The arguments of a call whose first one begins at start. Commas and
// parentheses between quotes are text.
Call parsedCall(std::string_view s, size_t start) {
    Call call;
    size_t argument = start, at = start;
    int depth = 1;
    bool quoted = false;
    for (; at < s.size() && depth > 0; at++) {
        const char c = s[at];
        if (c == '\'') quoted = !quoted;
        if (c == '\'' || quoted) continue;
        if (c == '(') depth++;
        if (c == ')') depth--;
        if (depth == 0 || (c == ',' && depth == 1)) {
            call.arguments.emplace_back(s.substr(argument, at - argument));
            argument = at + 1;
        }
    }
    call.end = at;
    call.closed = depth == 0;
    return call;
}

std::string evaluated(std::string s) {
    static constexpr std::string_view kIf = "$if(";
    size_t from = 0;
    for (int pass = 0; pass < 10; pass++) {
        const auto found = text::find(s, kIf, 0, from);
        if (!found) break;
        Call call = parsedCall(s, found->at + kIf.size());
        if (!call.closed || call.arguments.size() < 2) {
            from = found->at + kIf.size();  // stays as text
            continue;
        }
        call.arguments.resize(std::max<size_t>(call.arguments.size(), 3));
        std::string condition(withoutQuotes(call.arguments[0]));
        if (contains(condition, kIf)) condition = evaluated(std::move(condition));
        const std::string_view result = withoutQuotes(call.arguments[condition.empty() ? 2 : 1]);
        s.replace(found->at, call.end - found->at, result);
    }
    return s;
}

} // namespace

PlaylistNode::~PlaylistNode() {
    for (const NodePtr &child : children_) {
        if (child->parent_ == this) child->parent_ = nullptr;
    }
}

void PlaylistNode::add(const NodePtr &child) {
    insert(child, static_cast<int64_t>(children_.size()));
}

void PlaylistNode::insert(const NodePtr &child, int64_t index) {
    if (!isFolder() || !child) return;
    child->parent_ = this;
    children_.insert(children_.begin() + std::clamp<int64_t>(index, 0, static_cast<int64_t>(children_.size())), child);
}

void PlaylistNode::remove(const NodePtr &child) {
    if (!isFolder() || !child) return;
    const NodePtr kept = child;  // the argument may be the one in children_
    kept->parent_ = nullptr;
    std::erase(children_, kept);
}

void PlaylistNode::removeAt(int64_t index) {
    const NodePtr child = childAt(index);
    if (!child) return;
    child->parent_ = nullptr;
    children_.erase(children_.begin() + index);
}

NodePtr PlaylistNode::childAt(int64_t index) const {
    return index < 0 || index >= static_cast<int64_t>(children_.size()) ? nullptr : children_[static_cast<size_t>(index)];
}

Nodes PlaylistNode::takeChildren() {
    for (const NodePtr &child : children_) child->parent_ = nullptr;
    return std::exchange(children_, {});
}

std::string PlaylistNode::displayName() const {
    return isFolder() || !parent_ ? name : splitAt(name, kPathSeparator).back();
}

std::string PlaylistNode::path() const {
    return parent_ ? parent_->path() + '/' + name : name;
}

std::string PlaylistNode::formatted(std::string_view format, int64_t itemCount) const {
    if (format.empty()) return name;
    std::string out = replaced(format, "%node_name%", displayName());
    out = replaced(out, "%is_folder%", isFolder() ? "1" : "");
    out = replaced(out, "%count%", std::to_string(isFolder() ? static_cast<int64_t>(children_.size()) : itemCount));
    return evaluated(std::move(out));
}

NodePtr makeNode(PlaylistNode::Kind kind, std::string name) {
    return std::make_shared<PlaylistNode>(kind, std::move(name));
}

JL_COMPONENT_END
