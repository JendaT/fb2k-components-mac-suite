//
//  NoticesTests.cpp
//
//  The component's notices (Notices.h): who hears which, in what order, what a post from inside one does, and a platform's
//  relay, which each goes through once.
//

#include "simplaylist/Notices.h"
#include "TestHarness.h"

#include <optional>
#include <string>
#include <vector>

using namespace jl::simplaylist;
using Kind = Notice::Kind;
using Set = Notice::Columns;

namespace {

std::string g_log;
void note(const std::string &line) { g_log += (g_log.empty() ? "" : ", ") + line; }
void expect(const std::string &want, const char *what) {
    CHECK(g_log == want, (std::string(what) + ": got \"" + g_log + "\"").c_str());
    g_log.clear();
}

void testKinds() {
    g_context = "kinds";
    Notices hub;
    const char *names[] = {"settings", "redraw", "columns", "art", "browsing", "browser kind"};
    std::vector<Notices::Token> tokens;
    for (int i = 0; i < 6; i++) tokens.push_back(hub.observe((Kind)i, [name = names[i]](const Notice &) { note(name); }));
    for (int i = 0; i < 6; i++) hub.post({.kind = (Kind)i});
    expect("settings, redraw, columns, art, browsing, browser kind", "each to its own");
    tokens.clear();
    hub.post({.kind = Kind::Settings});
    expect("", "nobody after they have gone");

    int me = 0;
    const Notices::Token token = hub.observe(Kind::Art, [&](const Notice &notice) {
        note(notice.cover + (notice.from == &me ? " mine" : ""));
    });
    hub.post({.kind = Kind::Art, .cover = "o:/a", .from = &me});
    expect("o:/a mine", "with what it says");
}

void testColumns() {
    g_context = "columns";
    const Notice both{.kind = Kind::Columns}, list{.kind = Kind::Columns, .columns = Set::List}, rows{.kind = Kind::Columns, .columns = Set::Rows};
    CHECK(both.about(Set::List) && both.about(Set::Rows), "both");
    CHECK(list.about(Set::List) && !list.about(Set::Rows), "List's");
    CHECK(!rows.about(Set::List) && rows.about(Set::Rows), "Rows'");
}

void testOrder() {
    g_context = "order";
    Notices hub;
    std::optional<Notices::Token> second, late;
    const Notices::Token first = hub.observe(Kind::Settings, [&](const Notice &) {
        note("first");
        second.reset();
        if (!late) late = hub.observe(Kind::Settings, [](const Notice &) { note("late"); });
    });
    second = hub.observe(Kind::Settings, [](const Notice &) { note("second"); });
    const Notices::Token third = hub.observe(Kind::Settings, [&](const Notice &) { note("third"); });
    hub.post({});
    expect("first, third", "as they came, but not one that went meanwhile, nor one that came");
    hub.post({});
    expect("first, third, late", "who hears the next");

    const Notices::Token outer = hub.observe(Kind::Columns, [&](const Notice &) {
        note("columns");
        hub.post({.kind = Kind::Browsing});
        note("columns end");
    });
    const Notices::Token inner = hub.observe(Kind::Browsing, [](const Notice &) { note("browsing"); });
    hub.post({.kind = Kind::Columns});
    expect("columns, browsing, columns end", "one posted inside another is told at once");
}

void testRelay() {
    g_context = "relay";
    Notices hub;
    const Notices::Token token = hub.observe(Kind::Settings, [](const Notice &) { note("heard"); });
    hub.setRelay([&](const Notice &notice) {
        note("out");
        hub.deliver(notice);
        note("back");
    });
    hub.post({});
    expect("out, heard, back", "a post goes by the platform, and is heard once");
    hub.deliver({});
    expect("heard", "one of the platform's own");
}

}  // namespace

int main() {
    testKinds();
    testColumns();
    testOrder();
    testRelay();
    TEST_MAIN_END();
}
