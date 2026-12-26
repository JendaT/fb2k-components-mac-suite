//
//  ReviewCasesTests.cpp
//  foo_plorg
//
//  LinkReviewModel against tests/fixtures/link_review.txt: a hash of all that a sequence of ReviewCases.h showed.
//

#include "common/tests/Check.h"
#include "plorg/LinkReviewModel.h"
#include "plorg/tests/FakeLinks.h"
#include "plorg/tests/Fixture.h"
#include "plorg/tests/ReviewCases.h"

#include <functional>
#include <memory>
#include <string>
#include <utility>

using namespace jl::plorg;
using namespace review_cases;

namespace {

struct WorldLinks final : FakeLinks {
    explicit WorldLinks(World &w) : world(w) {}
    bool active() override { return world.active; }
    WhyNot problem() override { return world.problem; }
    std::vector<LinkInfo> links() override {
        std::vector<LinkInfo> out;
        for (const Link &link : world.links) out.push_back(link.info);
        return out;
    }
    LinkLines waitingLines(const std::string &linkId) override {
        for (const Link &link : world.links) {
            if (link.info.id == linkId) return std::make_shared<const std::vector<LinkLine>>(link.waiting);
        }
        return std::make_shared<const std::vector<LinkLine>>();
    }
    std::vector<LinkReviewPtr> reviews() override {
        std::vector<LinkReviewPtr> out;
        for (const Link &link : world.links) {
            if (!link.review) continue;
            LinkReviewPtr &made = made_[link.info.id + ' ' + std::to_string(link.version)];
            if (!made) made = std::make_shared<LinkReview>(*link.review);
            out.push_back(made);
        }
        return out;
    }
    void apply(std::vector<LinkChoice> choices, std::function<void(const std::vector<LinkResult> &)> done) override {
        for (const LinkChoice &choice : choices) {
            std::string version;
            for (const auto &[key, review] : made_) {
                if (review == choice.review) version = key;
            }
            world.updating.push_back(choice.review->linkId);
            world.note("apply " + version + ' ' + std::to_string(static_cast<int>(choice.mode)) + ' ' + std::to_string(static_cast<int>(choice.order)));
        }
        answer = std::move(done);
    }
    void skip(const std::string &linkId) override { world.note("skip " + linkId); }
    void checkNow() override { world.note("check"); }

    World &world;
    std::function<void(const std::vector<LinkResult> &)> answer;

private:
    std::map<std::string, LinkReviewPtr> made_;
};

const char *name(LinkReviewModel::Icon icon) {
    switch (icon) {
        case LinkReviewModel::Icon::None: return "none";
        case LinkReviewModel::Icon::Link: return "link";
        case LinkReviewModel::Icon::Done: return "done";
        case LinkReviewModel::Icon::Clock: return "clock";
        case LinkReviewModel::Icon::Warning: return "warning";
    }
    return "";
}

struct Subject final : ReviewSubject {
    explicit Subject(World &w) : world(w), links(w) {}
    void open(const std::optional<std::string> &linkId) override {
        model.open(linkId, isOpen);
        isOpen = true;
    }
    void linksChanged() override { model.linksChanged(isOpen); }
    void close() override {
        isOpen = false;
        model.closed();
    }
    void select(size_t row) override { model.select(row); }
    void tick(size_t row) override {
        if (row < model.count() && model.row(row).canTick) model.setTicked(row, !model.row(row).ticked);
    }
    void space() override { model.toggleSelected(); }
    void mode(LinkMode mode) override { model.setMode(mode); }
    void order(LinkOrder order) override { model.setOrder(order); }
    void skip() override {
        if (model.buttons().skip) model.skip();
    }
    void update() override {
        if (model.buttons().update) model.update();
    }
    void answer(const std::vector<LinkResult> &results) override { std::exchange(links.answer, nullptr)(results); }
    bool canDecide() override { return model.count() > 0 && model.details().undecided && model.details().canDecide; }
    bool asksOrder() override { return model.details().askOrder; }

    std::string screen() override {
        Screen out;
        const auto buttons = model.buttons();
        out.part("later", buttons.later);
        out.text += std::string(buttons.skip ? "skip " : "") + (buttons.update ? "update " : "") + (model.busy() ? "busy\n" : "\n");
        if (model.count() == 0) {
            out.part("nothing", model.whyNothing());
            return out.text;
        }
        for (size_t i = 0; i < model.count(); i++) {
            const auto row = model.row(i);
            out.row(i == model.selected(), row.name, row.detail, row.toolTip, row.canTick ? std::optional(row.ticked) : std::nullopt, row.tickLabel, name(row.icon));
        }
        const auto d = model.details();
        out.part("name", d.name);
        out.part("path", d.path);
        if (!d.notes.empty()) out.part("notes", d.notes);
        if (d.warning) out.part("warning", *d.warning);
        if (d.undecided) {
            Strings titles;
            std::string selected;
            for (const auto &[mode, title] : d.modes) {
                titles.push_back(title);
                if (mode == d.mode) selected = title;
            }
            out.choice("mode", titles, selected, d.canDecide);
        }
        if (d.undecided && d.askOrder) {
            Strings titles;
            std::string selected;
            for (const auto &[order, title] : d.orders) {
                titles.push_back(title);
                if (order == d.order) selected = title;
            }
            out.choice("order", titles, selected, d.canDecide);
        }
        for (const LinkLine &line : *d.lines) {
            out.line(line.inFoobar ? "foobar2000" : d.remoteName, std::string(kindText(line.kind)), line.text, d.reasons ? std::optional(line.reason) : std::nullopt,
                     line.kind == LinkRow::Kind::Waiting);
        }
        if (d.noChanges) out.text += "no changes\n";
        return out.text;
    }

    World &world;
    WorldLinks links;
    LinkReviewModel model{links, [] {}};
    bool isOpen = false;
};

} // namespace

TEST(recordedSequences) {
    checkFixture("link_review.txt", kSeeds, [](uint32_t seed) {
        World world;
        Subject subject(world);
        return run(seed, world, subject);
    });
}

// The answer to an update belongs to that update only, also when links were off meanwhile.
TEST(lateAnswerAfterLinksWereOff) {
    World world;
    Link link;
    link.info.id = "a";
    link.info.playlistName = "Jazz";
    link.review.emplace();
    link.review->linkId = "a";
    world.links.push_back(link);
    Subject subject(world);
    subject.open(std::nullopt);
    subject.update();
    const auto first = std::exchange(subject.links.answer, nullptr);
    CHECK(first != nullptr);
    world.active = false;
    subject.linksChanged();
    CHECK(!subject.model.busy());
    world.active = true;
    subject.linksChanged();
    subject.update();
    CHECK(subject.links.answer != nullptr);
    first({{"a", LinkOutcome::Failed, "Too late."}});
    CHECK(subject.model.busy());
    CHECK_EQ(subject.model.row(0).detail, "Updating...");
    subject.answer({{"a", LinkOutcome::Failed, "In time."}});
    CHECK(!subject.model.busy());
    CHECK_EQ(subject.model.row(0).detail, "In time.");
}
