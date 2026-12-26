//
//  LinkModel.cpp
//  foo_plorg
//

#include "plorg/LinkModel.h"

#include "common/Path.h"
#include "common/Text.h"

JL_COMPONENT_BEGIN(plorg)

namespace {

const std::string *found(const std::map<std::string, std::string> &texts, const std::string &id) {
    const auto it = texts.find(id);
    return it == texts.end() ? nullptr : &it->second;
}

std::string removal(size_t removed, size_t all, const std::string &side) {
    return "This removes " + std::to_string(removed) + " of " + std::to_string(all) + " tracks from the " + side + " playlist.";
}

} // namespace

LinkMode suggestedMode(const LinkRecord &link) {
    return link.firstSync == "remote" ? LinkMode::TakeRemote : link.firstSync == "hub" ? LinkMode::TakeHub : LinkMode::Merge;
}

LinkPlan LinkReview::plan(LinkMode mode, LinkOrder order) const {
    LinkPlanInput chosen = input;
    // A playlist that does not exist yet has no version to take.
    chosen.mode = remoteIsNew && mode == LinkMode::TakeRemote ? LinkMode::Merge : mode;
    chosen.order = order;
    return planLink(chosen);
}

LinkLines LinkReview::lines(const LinkPlan &plan) const {
    std::vector<LinkLine> out;
    for (const LinkRow &row : reviewRows(plan)) {
        LinkLine line{.kind = row.kind, .inFoobar = row.onHub, .text = "The order of the tracks", .reason = {}};
        if (row.kind != LinkRow::Kind::Moved) {
            const std::string *label = found(labels, row.id);
            line.text = label ? *label : std::string(path::fileName(row.id, path::Style::Posix));  // an id's separators are Posix
        }
        if (row.kind == LinkRow::Kind::Waiting) {
            if (const std::string *why = found(row.onHub ? notInHub : notInRemote, row.id)) line.reason = *why;
        }
        out.push_back(std::move(line));
    }
    return std::make_shared<const std::vector<LinkLine>>(std::move(out));
}

LinkPreview LinkReview::preview(LinkMode mode, LinkOrder order) const {
    static const std::string kFoobar = "foobar2000";
    const LinkPlan p = plan(mode, order);
    std::vector<std::string> parts, warnings;
    const auto side = [&](const std::string &name, size_t added, size_t removed, bool reordered) {
        std::string text;
        if (added > 0) text += " +" + std::to_string(added);
        if (removed > 0) text += " -" + std::to_string(removed);
        if (text.empty() && reordered) text = ": new order";
        if (!text.empty()) parts.push_back(name + text);
    };
    side(remoteName, p.addRemote.size(), p.removeRemote.size(), p.remoteReordered);
    side(kFoobar, p.addHub.size(), p.removeHub.size(), p.hubReordered);
    if (p.bigRemovalRemote) warnings.push_back(removal(p.removeRemote.size(), input.remote.size(), remoteName));
    if (p.bigRemovalHub) warnings.push_back(removal(p.removeHub.size(), input.hub.size(), kFoobar));

    LinkPreview out{.lines = lines(p), .summary = parts.empty() ? "No changes" : text::join(parts, ", "), .orderConflict = p.orderConflict, .removalWarning = {}};
    if (!warnings.empty()) out.removalWarning = text::join(warnings, " ");
    return out;
}

JL_COMPONENT_END
