#include "common/Observers.h"
#include "common/tests/Check.h"

using namespace jl;

TEST(observersAreToldInOrderUntilTheirTokenGoes) {
    ObserverList<int, const std::string&> list;
    std::string seen;
    auto a = list.add([&](int i, const std::string& s) { seen += "a" + std::to_string(i) + s; });
    {
        const auto b = list.add([&](int, const std::string& s) { seen += "b" + s; });
        list.notify(1, "x");
    }
    list.notify(2, "y");
    a.reset();
    list.notify(3, "z");
    CHECK_EQ(seen, "a1xbxa2y");
}

TEST(tokenMoves) {
    ObserverList<> list;
    int calls = 0;
    ObserverList<>::Token a = list.add([&] { ++calls; }), b;
    b = std::move(a);
    a.reset();
    list.notify();
    CHECK_EQ(calls, 1);
    b = list.add([&] { calls += 10; });                            // the old one is gone
    list.notify();
    CHECK_EQ(calls, 11);
}

TEST(callbackChangesTheList) {
    ObserverList<> list;
    std::string seen;
    ObserverList<>::Token a, b, c;
    a = list.add([&] {
        seen += 'a';
        a.reset();
        b.reset();                                                 // not told any more, though this round had it
        c = list.add([&] { seen += 'c'; });                        // told next time
    });
    b = list.add([&] { seen += 'b'; });
    list.notify();
    CHECK_EQ(seen, "a");
    list.notify();
    CHECK_EQ(seen, "ac");
}

TEST(notifyInsideACallback) {
    ObserverList<int> list;
    std::string seen;
    const auto a = list.add([&](int depth) { seen += 'a'; if (depth < 2) list.notify(depth + 1); });
    const auto b = list.add([&](int) { seen += 'b'; });
    list.notify(0);
    CHECK_EQ(seen, "aaabbb");
}

TEST(listMayGoInsideACallback) {
    auto list = std::make_unique<ObserverList<>>();
    int calls = 0;
    const auto a = list->add([&] { ++calls; list.reset(); });
    const auto b = list->add([&] { ++calls; });
    list->notify();
    CHECK_EQ(calls, 2);
}
