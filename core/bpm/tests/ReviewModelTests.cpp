//
//  ReviewModelTests.cpp
//  core/bpm
//
//  The review window's model against what the window showed before it had
//  one (fixtures/review.txt) and against the row orders recorded from it
//  (fixtures/sort_order.txt).
//

#include "bpm/BpmValue.h"
#include "bpm/ReviewModel.h"
#include "bpm/tests/ReviewScript.h"
#include "common/tests/Check.h"

#include <memory>

using namespace jl;
using namespace jl::bpm;

namespace {

ReviewColumn columnNamed(std::string_view id) {
    for (const ReviewColumnInfo &c : reviewColumns()) if (id == c.id) return c.column;
    CHECK(false);
    return ReviewColumn::Write;
}

struct ModelPlayer final : ReviewPlayer {
    std::unique_ptr<ReviewModel> model;
    std::vector<ScriptTrack> tracks;

    void open(const std::vector<ScriptTrack> &all) override {
        tracks = all;
        std::vector<ReviewInput> input;
        for (const ScriptTrack &t : all) {
            TrackRow row;
            row.currentTag = t.tag;
            row.currentBpm = parseBpm(t.tag);
            row.isTidalStream = t.place == "stream";
            row.isLocalFile = t.place == "file";
            row.source = t.source == "tidal" ? ResultSource::Tidal : t.source == "analysis" ? ResultSource::Analysis : ResultSource::None;
            row.bpm = t.bpm;
            row.strength = t.strength;
            row.problem = t.problem;
            input.push_back({ row, t.title, t.path });
        }
        model = std::make_unique<ReviewModel>(std::move(input));
    }
    void sort(const std::vector<std::pair<std::string, bool>> &columns) override {
        std::vector<ReviewSort> keys;
        for (const auto &[id, ascending] : columns) keys.push_back({ columnNamed(id), ascending });
        model->sort(keys);
    }
    void check(std::int64_t row, bool on) override { model->setChecked(static_cast<std::size_t>(row), on); }
    void scale(const std::vector<std::int64_t> &rows, double factor) override {
        IndexSet set;
        for (std::int64_t row : rows) set.add({ row, row + 1 });
        model->scale(set, factor);
    }
    std::vector<std::string> shown() override {
        std::vector<std::string> out{ "> " + model->windowTitle() };
        for (std::size_t row = 0; row < model->rowCount(); row++) {
            std::string line = std::string("> ") + (model->checked(row) ? "x" : "-") + (model->canCheck(row) ? "" : " off");
            for (const ReviewColumnInfo &c : reviewColumns()) {
                if (c.column == ReviewColumn::Write) continue;
                const ReviewCell cell = model->cell(row, c.column);
                line += "\t" + cell.text + "|" + cell.help + "|" + (cell.align == Align::Right ? "right" : "left") +
                        (cell.role == Role::Text ? "" : cell.role == Role::SecondaryText ? " grey" : cell.role == Role::Orange ? " orange" : " red");
            }
            out.push_back(line);
        }
        out.push_back("> " + model->summary());
        out.push_back("> [" + model->writeTitle() + "]" + (model->canWrite() ? "" : " off"));
        return out;
    }
    std::vector<std::string> write() override {
        std::vector<std::string> out;
        for (const ReviewModel::Tag &tag : model->tagsToWrite()) out.push_back("> " + tracks.at(tag.track).path + "\t" + tag.value);
        return out;
    }
};

TEST(recordedWindow) {
    ModelPlayer player;
    int shown = 0;
    for (const ScriptStep &step : playReview(std::string(JL_FIXTURES) + "/review.txt", player)) {
        CHECK_EQ(step.got.size(), step.expected.size());
        for (std::size_t i = 0; i < std::min(step.got.size(), step.expected.size()); i++) CHECK_EQ(step.got[i], step.expected[i]);
        if (!step.expected.empty()) shown++;
    }
    CHECK_EQ(shown, 15);
}

TEST(recordedOrders) {
    std::ifstream in(std::string(JL_FIXTURES) + "/sort_order.txt", std::ios::binary);
    std::vector<ReviewInput> input;
    std::vector<std::string> comparisons, sources;
    int orders = 0;
    for (std::string line; std::getline(in, line);) {
        const std::vector<std::string_view> f = text::split(line, "\t");
        if (f[0] == "row") {
            TrackRow row;
            row.currentBpm = num::parseDouble(f[2]);
            row.source = num::parseDouble(f[3]) ? (f[5].starts_with("TIDAL") ? ResultSource::Tidal : ResultSource::Analysis) : ResultSource::None;
            row.bpm = num::parseDouble(f[3]).value_or(0);
            row.isLocalFile = !f[5].starts_with("TIDAL (stream");
            row.strength = f[5].ends_with("(uncertain)") ? 0.1 : 0.9;
            row.problem = f[5];
            // The path is the row's number
            input.push_back({ row, std::string(f[1]), std::to_string(input.size()) });
            comparisons.emplace_back(f[4]);
            sources.emplace_back(f[5]);
        } else if (f[0] == "order") {
            ReviewModel model(input);
            for (std::size_t i = 0; i < input.size(); i++) {
                CHECK_EQ(model.cell(i, ReviewColumn::Compare).text, comparisons[i]);
                CHECK_EQ(model.cell(i, ReviewColumn::Source).text, sources[i]);
            }
            std::vector<ReviewSort> keys;
            for (std::string_view key : text::split(f[1], " ")) {
                const std::string_view name = key.substr(0, key.size() - 1);
                const ReviewColumn column = name == "title"            ? ReviewColumn::Track
                                            : name == "currentSortKey" ? ReviewColumn::Tag
                                            : name == "valueSortKey"   ? ReviewColumn::New
                                            : name == "comparisonText" ? ReviewColumn::Compare
                                                                       : ReviewColumn::Source;
                keys.push_back({ column, key.ends_with("+") });
            }
            model.sort(keys);
            std::string order;
            for (std::size_t i = 0; i < input.size(); i++) order += (i ? " " : "") + model.cell(i, ReviewColumn::Track).help;
            CHECK_EQ(order, f[2]);
            orders++;
        }
    }
    CHECK_EQ(input.size(), 36u);
    CHECK_EQ(orders, 12);
}

ReviewInput analysed(const char *title, const char *tag, double bpm, double strength = 0.9) {
    TrackRow row;
    row.currentTag = tag;
    row.currentBpm = parseBpm(tag);
    row.isLocalFile = true;
    row.source = ResultSource::Analysis;
    row.bpm = bpm;
    row.strength = strength;
    return { row, title, "/Music/a.flac" };
}

IndexSet rows(std::int64_t begin, std::int64_t end) {
    IndexSet out;
    out.add({ begin, end });
    return out;
}

TEST(checkedWhereTheTagWouldChange) {
    const ReviewModel m({ analysed("a", "128", 128.49), analysed("b", "128", 128.5), analysed("c", "128.5", 128.2), analysed("d", "128.4", 128.2),
                          analysed("e", "", 128), analysed("f", "", 128, 0.29) });
    const bool expected[] = { false, true, true, false, true, false };
    for (std::size_t i = 0; i < 6; i++) {
        CHECK_EQ(m.checked(i), expected[i]);
        CHECK(m.canCheck(i));
    }
}

TEST(scalingTrustsTheUser) {
    ReviewModel m({ analysed("a", "", 87, 0.1), analysed("b", "174", 87, 0.1) });
    CHECK(!m.canWrite());
    CHECK_EQ(m.writeTitle(), "Write Tags");
    m.scale(rows(0, 2), 2);
    CHECK(m.checked(0));
    CHECK(!m.checked(1));
    CHECK_EQ(m.writeTitle(), "Write 1 Tag");
    CHECK_EQ(m.cell(0, ReviewColumn::Source).text, "Analysis (uncertain)");
    CHECK_EQ(m.cell(1, ReviewColumn::Compare).text, "same");
}

// Unlike the menu's Double BPM, the window has no upper limit
TEST(noUpperLimit) {
    ReviewModel m({ analysed("a", "", 600) });
    m.scale(rows(0, 1), 2);
    CHECK_EQ(m.tagsToWrite().at(0).value, "1200");
}

TEST(rowsOutsideAreIgnored) {
    ReviewModel m({ analysed("a", "", 100) });
    m.scale(rows(-3, 9), 0.5);
    CHECK_EQ(m.cell(0, ReviewColumn::New).text, "50");
    m.scale(IndexSet(), 0.5);
    CHECK_EQ(m.cell(0, ReviewColumn::New).text, "50");
}

TEST(unreadableText) {
    const ReviewModel m({ analysed("\xEF\xBB\xBF" "Marked", "\xEF\xBB\xBF" "90", 100), analysed("broken \xC3", "9\xFF", 100) });
    CHECK_EQ(m.cell(0, ReviewColumn::Track).text, "Marked");
    CHECK_EQ(m.cell(0, ReviewColumn::Tag).text, "90");
    CHECK_EQ(m.cell(1, ReviewColumn::Track).text, "");
    CHECK_EQ(m.cell(1, ReviewColumn::Tag).text, "");
}

TEST(oneTrack) {
    CHECK_EQ(ReviewModel({ analysed("a", "", 100) }).windowTitle(), "BPM Analysis: 1 track");
    CHECK_EQ(ReviewModel({ analysed("a", "", 100) }).summary(), "0 from TIDAL, 1 analyzed, 0 without result.");
}

// By the characters of the decomposed text. NSString's compare: puts the other
// title of each pair first, one of the few cases where the two differ.
TEST(titlesWithCombiningMarks) {
    const std::pair<const char *, const char *> pairs[] = {
        { "\u0916\u0936\u0916\u093C\u0935\u0943", "\u0916\u0936\u093C\u0902" },      // Hindi
        { "\u0E01\u0E38\u0E4C", "\u0E01\u0E4B" },                                      // Thai
        { "\u0637\u0651\u064D\u0628\u0650", "\u0637\u0651" },                          // Arabic: 064D goes before 0651
        { "\u05D5\u05BC\u05BA", "\u05D5\u05BC" },                                      // Hebrew: 05BA goes before 05BC
    };
    const ReviewSort key[] = { { ReviewColumn::Track } };
    for (const auto &[first, second] : pairs) {
        ReviewModel m({ { {}, second, "second" }, { {}, first, "first" } });
        m.sort(key);
        CHECK_EQ(m.cell(0, ReviewColumn::Track).help, "first");
    }
}

TEST(sortWithoutKeysKeepsTheOrder) {
    ReviewModel m({ analysed("b", "", 1), analysed("a", "", 2) });
    m.sort({});
    CHECK_EQ(m.cell(0, ReviewColumn::Track).text, "b");
}

TEST(columns) {
    CHECK_EQ(reviewColumns().size(), 6u);
    double width = 0;
    for (const ReviewColumnInfo &c : reviewColumns()) width += c.width;
    CHECK_EQ(width, 764.0);
    CHECK(!reviewColumns()[0].sortable && reviewColumns()[1].sortable);
}

} // namespace
