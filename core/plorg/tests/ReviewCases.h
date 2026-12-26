//
//  ReviewCases.h
//
//  What tests/fixtures/link_review.txt was recorded from: the window that asks what to do with linked playlists, while the
//  links change and the user decides. A ReviewSubject takes what the user does and gives what the window shows.
//

#pragma once

#include "plorg/LinkModel.h"
#include "plorg/tests/TreeCases.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace review_cases {

using jl::plorg::LinkInfo;
using jl::plorg::LinkLine;
using jl::plorg::LinkMode;
using jl::plorg::LinkOrder;
using jl::plorg::LinkOutcome;
using jl::plorg::LinkResult;
using jl::plorg::LinkReview;
using jl::plorg::LinkRow;
using jl::plorg::LinkState;
using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Strings;

struct Link {
    LinkInfo info;
    std::optional<LinkReview> review;
    int version = 0;  // of the review
    std::vector<LinkLine> waiting;
};
struct World {
    bool active = true;
    std::optional<std::string> problem;
    std::vector<Link> links;
    Strings updating;  // by link id: apply() has not answered yet
    std::string log;

    void note(const std::string &line) { log += line + '\n'; }
};

// As it is on the screen; hidden parts are left out.
struct ReviewSubject {
    virtual ~ReviewSubject() = default;
    virtual void open(const std::optional<std::string> &linkId) = 0;  // suggested by the links, or asked for
    virtual void linksChanged() = 0;
    virtual void close() = 0;
    virtual void select(size_t row) = 0;
    virtual void tick(size_t row) = 0;
    virtual void space() = 0;
    virtual void mode(LinkMode mode) = 0;
    virtual void order(LinkOrder order) = 0;
    virtual void skip() = 0;                // goes to World::note as "skip <id>", as the next one
    virtual void update() = 0;              // "apply <id> <mode> <order> <version>" for each
    virtual void answer(const std::vector<LinkResult> &results) = 0;
    virtual std::string screen() = 0;
    virtual bool canDecide() = 0;           // the pop-up buttons for modes and orders
    virtual bool asksOrder() = 0;
};

// The screen, one part a line.
struct Screen {
    std::string text;
    void row(bool selected, const std::string &name, const std::string &detail, const std::string &toolTip, std::optional<bool> tick,
             const std::string &tickLabel, const std::string &icon) {
        text += std::string(selected ? "> " : "  ") + shown(name) + ' ' + shown(detail) + ' ' + shown(toolTip) + (tick ? *tick ? " [x] " : " [ ] " : " - ") +
                shown(tickLabel) + ' ' + icon + '\n';
    }
    void part(const std::string &name, const std::string &value) { text += name + ' ' + shown(value) + '\n'; }
    void choice(const std::string &name, const Strings &titles, const std::string &selected, bool enabled) {
        text += name;
        for (const std::string &title : titles) text += (title == selected ? " *" : " ") + shown(title);
        text += enabled ? "\n" : " off\n";
    }
    void line(const std::string &side, const std::string &kind, const std::string &track, const std::optional<std::string> &reason, bool grey) {
        text += "  " + shown(side) + ' ' + kind + ' ' + shown(track) + (reason ? ' ' + shown(*reason) : "") + (grey ? " grey\n" : "\n");
    }
};

inline Strings ids(Random &r, size_t most) {
    Strings out;
    const size_t count = r.below(most + 1);
    for (size_t i = 0; i < count; i++) {
        out.push_back("/m/" + std::string(1, static_cast<char>('a' + r.below(26))));
        if (r.oneIn(9)) out.back() += '/';
    }
    return out;
}

// A list like another: some gone, some new, maybe in another order.
inline Strings changed(Random &r, Strings list, bool much) {
    std::erase_if(list, [&](const std::string &) { return much ? !r.oneIn(4) : r.oneIn(8); });
    const Strings more = ids(r, 3);
    list.insert(list.begin() + static_cast<std::ptrdiff_t>(r.below(list.size() + 1)), more.begin(), more.end());
    if (r.oneIn(2) && list.size() > 1) std::swap(list[r.below(list.size())], list[r.below(list.size())]);
    if (r.oneIn(3)) std::ranges::reverse(list);
    return list;
}

inline LinkReview review(Random &r, const LinkInfo &link) {
    LinkReview out;
    out.linkId = link.id;
    out.remoteName = link.remoteName;
    if (r.oneIn(3)) out.notes.push_back("This is the first sync.");
    if (r.oneIn(4)) out.notes.push_back("Traktor saved over plorg's last change.");
    out.suggestedMode = static_cast<LinkMode>(r.oneIn(3) ? r.below(3) : 0);
    out.remoteIsNew = r.oneIn(8);
    jl::plorg::LinkPlanInput &in = out.input;
    const Strings base = ids(r, 14);
    in.baseHub = in.baseRemote = base;
    in.hub = changed(r, base, r.oneIn(5));
    in.remote = changed(r, base, r.oneIn(5));
    in.firstSync = r.oneIn(4);
    in.remoteDuplicates = !r.oneIn(4);
    for (const std::string &id : in.hub) {
        if (r.oneIn(3)) out.labels[id] = "Artist - " + id;
        if (!r.oneIn(9)) continue;
        in.notInRemote.insert(id);
        if (!r.oneIn(4)) out.notInRemote[id] = "It is on no disk of Traktor.";
    }
    for (const std::string &id : in.remote) {
        if (!r.oneIn(9)) continue;
        in.notInHub.insert(id);
        if (!r.oneIn(4)) out.notInHub[id] = "The file isn't there.";
    }
    return out;
}

inline void setReview(Random &r, Link &link) {
    link.version++;
    link.review.reset();
    link.info.state = static_cast<LinkState>(r.below(5));
    if (link.info.state == LinkState::Suggested || r.oneIn(3)) link.review = review(r, link.info);
    link.info.sentence = r.of(Strings{"Not checked yet.", "In sync.", "There are changes to look at.", "The Traktor playlist is gone."});
    link.waiting.clear();
    for (size_t i = r.below(3); i > 0; i--) {
        link.waiting.push_back({.kind = LinkRow::Kind::Waiting, .inFoobar = r.oneIn(2), .text = "Track " + std::to_string(i), .reason = r.oneIn(2) ? "Not found." : ""});
    }
}

inline void addLink(Random &r, World &world, int number) {
    Link link;
    link.info.id = "link" + std::to_string(number);
    link.info.remoteName = r.oneIn(9) ? "Other" : "Traktor";
    link.info.playlistName = r.of(Strings{"Jazz", "Rock \u00BB 80s", "A \u00BB B \u00BB C", "\u0158eka", ""});
    link.info.remotePath = "Folder / P" + std::to_string(number);
    setReview(r, link);
    world.links.push_back(link);
}

inline std::string run(uint32_t seed, World &world, ReviewSubject &t) {
    Random r(seed);
    int made = 0;
    for (size_t i = r.below(6); i > 0; i--) addLink(r, world, made++);
    if (r.oneIn(15)) world.active = false;
    if (!world.active && r.oneIn(2)) world.problem = "Links are off: it is damaged.";

    const auto someLink = [&] { return world.links.empty() ? std::string("gone") : r.of(world.links).info.id; };
    bool open = true;
    const auto after = [&](const std::string &what) { world.note(what + '\n' + (open ? t.screen() : "closed")); };
    t.open(r.oneIn(2) ? std::optional(someLink()) : std::nullopt);
    after("open");
    const size_t steps = 5 + r.below(16);
    for (size_t step = 0; step < steps; step++) {
        const size_t kind = r.below(20);
        const size_t row = r.below(4);
        if (!open && kind < 13) continue;
        if (kind < 3) {
            t.select(row);
        } else if (kind < 5) {
            t.tick(row);
        } else if (kind == 5) {
            t.space();
        } else if (kind < 9) {
            const auto mode = static_cast<LinkMode>(r.below(3));
            if (t.canDecide()) t.mode(mode);
        } else if (kind == 9) {
            const LinkOrder order = r.oneIn(2) ? LinkOrder::Hub : LinkOrder::Remote;
            if (t.canDecide() && t.asksOrder()) t.order(order);
        } else if (kind == 10) {
            t.skip();
            t.linksChanged();  // the links tell
        } else if (kind < 13) {
            t.update();
        } else if (kind == 13) {
            open = !open || !r.oneIn(3);
            if (!open) t.close();
            else t.open(r.oneIn(2) ? std::optional(someLink()) : std::nullopt);
        } else if (kind == 14) {
            if (r.oneIn(4)) world.active = !world.active;
            if (!world.active) world.updating.clear();
            t.linksChanged();
        } else if (!world.updating.empty() && kind < 18) {
            std::vector<LinkResult> results;
            for (const std::string &id : std::exchange(world.updating, {})) {
                if (r.oneIn(8)) continue;
                results.push_back({id, static_cast<LinkOutcome>(r.below(4)), r.oneIn(2) ? "Traktor is running." : ""});
                for (Link &link : world.links) {
                    if (link.info.id == id && !r.oneIn(4)) setReview(r, link);
                }
            }
            t.answer(results);
        } else {
            if (!world.links.empty() && r.oneIn(3)) world.links.erase(world.links.begin() + static_cast<std::ptrdiff_t>(r.below(world.links.size())));
            else if (world.links.empty() || r.oneIn(3)) addLink(r, world, made++);
            else setReview(r, world.links[r.below(world.links.size())]);
            t.linksChanged();
        }
        after("step " + std::to_string(kind));
    }
    return world.log;
}

inline constexpr uint32_t kSeeds = 600;

} // namespace review_cases
