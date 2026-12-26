#include "simplaylist/SearchField.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::simplaylist;

namespace {
struct Field final : SearchFieldEvents {
    std::vector<std::string> log; std::string text; bool takes = true;
    SearchFieldModel model{*this};
    void textChanged(const std::string& t) override { log.push_back("text " + t); }
    void composingChanged() override { log.push_back("composing"); }
    void clearText() override { text.clear(); log.push_back("clear"); }
    void returnPressed() override { log.push_back("return"); }
    void escapeWhenEmpty() override { log.push_back("escape"); }
    bool step(int d, SourceKey how) override { log.push_back("step " + std::to_string(d) + (how.held ? " held" : "")); return takes; }
    bool tab() override { log.push_back("tab"); return takes; }
    bool sourceKey(int d) override { log.push_back("source " + std::to_string(d)); return takes; }
    bool key(SearchFieldKey k, SourceKey how = {}, bool atEnd = true) { return model.key(k, how, text, atEnd); }
    std::vector<std::string> take() { return std::exchange(log, {}); }
};
using Log = std::vector<std::string>;
}

TEST(aTextIsToldOnce) {
    Field f;
    f.model.edited("a", false);
    f.model.edited("a", false);
    CHECK(!f.model.changed("a") && f.model.changed("ab"));
    CHECK((f.take() == Log{"text a", "text ab"}));
    f.model.setText("set");
    CHECK(!f.model.changed("set") && f.take().empty());
    f.model.changed("");
    CHECK(f.take() == Log{"text "});
}
TEST(composing) {
    Field f;
    CHECK(!f.model.caretMoved(false));
    CHECK(f.model.caretMoved(true) && !f.model.caretMoved(true));   // one read at a time
    f.model.read("", true);
    CHECK(f.take() == Log{"composing"});
    CHECK(f.model.caretMoved(true));
    f.model.read("", true);
    CHECK(f.take().empty());
    f.model.edited("\u732B", false);                                // the commit
    CHECK(f.take() == Log{"text \u732B"});
    f.model.edited("\u732B", true);
    CHECK(f.take() == Log{"composing"});
    CHECK(f.model.caretMoved(false));                              // abandoned
    f.model.read("\u732B", false);
    CHECK(f.take() == Log{"composing"});
    f.model.caretMoved(true);
    f.model.read("\u732B", true);
    f.take();
    f.model.caretMoved(false);
    f.model.read("\u732Bx", false);                                // it ended in another text and no edit told
    CHECK(f.take() == Log{"text \u732Bx"});
}
TEST(returnAndEscape) {
    Field f;
    f.text = "new";
    CHECK(f.key(SearchFieldKey::Return) && (f.take() == Log{"text new", "return"}));
    CHECK(f.key(SearchFieldKey::Return) && f.take() == Log{"return"});
    CHECK(f.key(SearchFieldKey::Escape) && (f.take() == Log{"clear", "text "}));
    CHECK(f.key(SearchFieldKey::Escape) && f.take() == Log{"escape"});
}
TEST(keysForTheElement) {
    Field f;
    CHECK(f.key(SearchFieldKey::Right) && f.key(SearchFieldKey::Left) && (f.take() == Log{"source 1", "source -1"}));
    CHECK(!f.key(SearchFieldKey::Right, {}, false) && !f.key(SearchFieldKey::Right, {.held = true}) && !f.key(SearchFieldKey::Left, {.composing = true}) && f.take().empty());
    CHECK(f.key(SearchFieldKey::Down, {.held = true}, false) && f.key(SearchFieldKey::Up) && (f.take() == Log{"step 1 held", "step -1"}));
    CHECK(f.key(SearchFieldKey::Tab) && !f.key(SearchFieldKey::Tab, {.modified = true}) && !f.key(SearchFieldKey::Tab, {.held = true}) && f.take() == Log{"tab"});
    f.takes = false;
    for (const auto k : {SearchFieldKey::Right, SearchFieldKey::Left, SearchFieldKey::Down, SearchFieldKey::Up, SearchFieldKey::Tab}) CHECK(!f.key(k));
}
TEST(characters) {
    const auto has = SearchFieldModel::hasCharacters;
    CHECK(has("", 0) && !has("", 1) && !has(" \t\n", 1) && has(" ab ", 2) && !has(" a ", 2) && has("a b", 3));
    CHECK(has("\u732B", 1) && !has("\u732B", 2) && !has("e\u0301", 2) && !has("\U0001F468\u200D\U0001F469\u200D\U0001F467", 2));
}
TEST(theFieldsPlace) {
    CHECK((SearchFieldModel::place({300, 32}, 22) == Rect{8, 5, 284, 22}));
    CHECK((SearchFieldModel::place({300, 32}, 0) == Rect{8, 5, 284, 22}));
    CHECK((SearchFieldModel::place({300, 32}, 21) == Rect{8, 5, 284, 21}));
    CHECK((SearchFieldModel::place({10, 12}, 22) == Rect{8, 0, 0, 12}));
}
