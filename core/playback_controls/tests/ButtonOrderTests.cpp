#include "common/tests/Check.h"
#include "playback_controls/ButtonOrder.h"

using namespace jl::playback_controls;

namespace {
using Numbers = std::vector<std::int64_t>;

std::string text(const Numbers& numbers) {
    std::string s;
    for (const std::int64_t n : numbers) s += (s.empty() ? "" : ",") + std::to_string(n);
    return s;
}
std::string shown(const ButtonOrder& order) {
    Numbers numbers;
    for (const Button b : order.shown()) numbers.push_back(static_cast<std::int64_t>(b));
    return text(numbers);
}
}

TEST(whatIsShown) {
    struct { Numbers saved; const char *full, *compact; } const rows[] = {
        {{0, 1, 2, 3, 4, 5}, "0,1,2,3,4,5", "0,2,3,4"},
        {{5, 4, 3, 2, 1, 0}, "5,4,3,2,1,0", "4,3,2,0"},
        {{2, 0}, "2,0", "2,0"},
        {{}, "", ""},
        {{0, 1, 0, 2, 1}, "0,2,1", "0,2"},                     // twice: at the last place
        {{-1, 6, 99, 3, INT64_MIN, INT64_MAX}, "3", "3"},
        {{1, 5}, "1,5", ""},
    };
    CHECK_EQ(shown(ButtonOrder(false)), "0,1,2,3,4,5");
    CHECK_EQ(shown(ButtonOrder(true)), "0,2,3,4");
    for (const auto& r : rows) {
        for (const bool compact : {false, true}) {
            ButtonOrder order(compact);
            order.set(r.saved);
            CHECK_EQ(shown(order), compact ? r.compact : r.full);
            CHECK_EQ(text(order.saved()), text(r.saved));
        }
    }
}

TEST(moves) {
    struct { std::int64_t from, to; const char* after; std::size_t place; } const rows[] = {
        {0, 0, "0,1,2,3,4,5", 0}, {0, 1, "0,1,2,3,4,5", 0}, {0, 2, "1,0,2,3,4,5", 1}, {0, 6, "1,2,3,4,5,0", 5},
        {0, 99, "1,2,3,4,5,0", 5}, {5, 0, "5,0,1,2,3,4", 0}, {5, -1, "5,0,1,2,3,4", 0}, {3, 1, "0,3,1,2,4,5", 1},
        {2, 5, "0,1,3,4,2,5", 4},
    };
    for (const auto& r : rows) {
        ButtonOrder order(false);
        const auto place = order.move(r.from, r.to);
        CHECK(place.has_value());
        CHECK_EQ(place.value_or(99), r.place);
        CHECK_EQ(shown(order), r.after);
        CHECK_EQ(text(order.saved()), r.after);
    }
    for (const std::int64_t from : {std::int64_t{-1}, std::int64_t{6}, INT64_MAX}) {
        ButtonOrder order(false);
        CHECK(!order.move(from, 0));
        CHECK_EQ(text(order.saved()), "0,1,2,3,4,5");
    }
}

TEST(aMoveTidiesWhatWasSaved) {
    ButtonOrder order(false);
    order.set({1, 9, 0, 0, 3});
    CHECK_EQ(order.move(2, 0).value_or(99), std::size_t{0});
    CHECK_EQ(text(order.saved()), "3,1,0");
}

// Defect 2: a move in the compact view saves the order without the two items it doesn't show.
TEST(compactMoveLosesStopAndTrackInfo) {
    ButtonOrder compact(true);
    CHECK_EQ(text(compact.saved()), "0,1,2,3,4,5");
    CHECK_EQ(compact.move(3, 0).value_or(99), std::size_t{0});
    CHECK_EQ(text(compact.saved()), "4,0,2,3");

    ButtonOrder full(false);
    full.set(compact.saved());
    CHECK_EQ(shown(full), "4,0,2,3");
}

TEST(savedText) {
    struct { const char *json, *numbers, *written; } const rows[] = {
        {"[0,1,2,3,4,5]", "0,1,2,3,4,5", "[0,1,2,3,4,5]"},
        {" [ 5 , 0 ] ", "5,0", "[5,0]"},
        {"[]", "", "[]"},
        {"[3,1,]", "3,1", "[3,1]"},
        {"[1.7,\"2\",true,4]", "1,2,1,4", "[1.7,\"2\",true,4]"},
        {"[1.0,2e0,-0.5]", "1,2,0", "[1,2,-0.5]"},
        {"[\" 3 x\",\"x\",\"\"]", "3,0,0", "[\" 3 x\",\"x\",\"\"]"},
        {"[9,-1,0,0]", "9,-1,0,0", "[9,-1,0,0]"},
    };
    for (const auto& r : rows) {
        ButtonOrder order(false);
        CHECK(order.read(r.json));
        CHECK_EQ(text(order.saved()), r.numbers);
        CHECK_EQ(order.json(), r.written);
    }
}

TEST(textThatIsNoOrder) {
    for (const char* json : {"", "x", "{}", "{\"0\":1}", "1", "\"[0]\"", "null", "[0,1", "[null]", "[0,[1]]", "[{}]", "[\xff]"}) {
        ButtonOrder order(true);
        order.set({3, 0});
        CHECK(!order.read(json));
        CHECK_EQ(shown(order), "3,0");
        CHECK_EQ(order.json(), "[3,0]");
    }
}

TEST(aMoveReplacesTheTextRead) {
    ButtonOrder order(false);
    CHECK_EQ(order.json(), "[0,1,2,3,4,5]");
    CHECK(order.read("[1.7,9,0,0,3]"));
    CHECK(!order.move(7, 0));
    CHECK_EQ(order.json(), "[1.7,9,0,0,3]");
    CHECK_EQ(order.move(2, 0).value_or(99), std::size_t{0});
    CHECK_EQ(order.json(), "[3,1,0]");
}
