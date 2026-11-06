//
//  ArtBudgetTests.cpp
//  foo_simplaylist_mac
//
//  Which covers stay in memory: the cases by name, and a seeded sweep against a naive oracle that
//  goes through a plain vector.
//

#include "TestHarness.h"
#include "../src/Core/ArtBudget.h"

#include <random>
#include <set>

using simplaylist::art::ArtBudget;

namespace {

std::vector<std::string> admit(ArtBudget &budget, const std::string &key, size_t bytes, bool expected = true) {
    std::vector<std::string> evicted;
    const bool admitted = budget.admit(key, bytes, evicted);
    CHECK(admitted == expected, key.c_str());
    return evicted;
}

using Names = std::vector<std::string>;

// The same rules with nothing clever, oldest at the front.
class Oracle {
public:
    Oracle(size_t maxCount, size_t maxBytes) : m_maxCount(maxCount), m_maxBytes(maxBytes) {}

    bool admit(const std::string &key, size_t bytes, Names &evicted) {
        if (m_maxCount == 0 || bytes > m_maxBytes / 4) return false;
        remove(key);
        for (;;) {
            size_t total = 0;
            for (const auto &entry : m_entries) total += entry.second;
            if (m_entries.empty() || (m_entries.size() < m_maxCount && total + bytes <= m_maxBytes)) break;
            evicted.push_back(m_entries.front().first);
            m_outOfDate.erase(m_entries.front().first);
            m_entries.erase(m_entries.begin());
        }
        m_entries.emplace_back(key, bytes);
        return true;
    }

    bool markOutOfDate(const std::string &key) {
        for (const auto &entry : m_entries) {
            if (entry.first == key) {
                m_outOfDate.insert(key);
                return true;
            }
        }
        return false;
    }

    bool isOutOfDate(const std::string &key) const { return m_outOfDate.count(key) > 0; }

    bool clearOutOfDate(const std::string &key) { return m_outOfDate.erase(key) > 0; }

    void touch(const std::string &key) {
        for (size_t i = 0; i < m_entries.size(); i++) {
            if (m_entries[i].first == key) {
                const auto entry = m_entries[i];
                m_entries.erase(m_entries.begin() + (long)i);
                m_entries.push_back(entry);
                return;
            }
        }
    }

    void remove(const std::string &key) {
        m_outOfDate.erase(key);
        for (size_t i = 0; i < m_entries.size(); i++) {
            if (m_entries[i].first == key) {
                m_entries.erase(m_entries.begin() + (long)i);
                return;
            }
        }
    }

    size_t count() const { return m_entries.size(); }
    size_t bytes() const {
        size_t total = 0;
        for (const auto &entry : m_entries) total += entry.second;
        return total;
    }

private:
    size_t m_maxCount;
    size_t m_maxBytes;
    std::vector<std::pair<std::string, size_t>> m_entries;
    std::set<std::string> m_outOfDate;
};

}  // namespace

int main() {
    {
        g_context = "the count";
        ArtBudget budget(3, 1000);
        CHECK(admit(budget, "a", 1).empty(), "room for a");
        CHECK(admit(budget, "b", 1).empty(), "room for b");
        CHECK(admit(budget, "c", 1).empty(), "room for c");
        CHECK((admit(budget, "d", 1) == Names{"a"}), "the oldest goes");
        CHECK(budget.count() == 3, "three held");
    }
    {
        g_context = "a hit is a use";
        ArtBudget budget(3, 1000);
        (void)admit(budget, "a", 1);
        (void)admit(budget, "b", 1);
        (void)admit(budget, "c", 1);
        budget.touch("a");
        CHECK((admit(budget, "d", 1) == Names{"b"}), "first in isn't first out once it's been drawn");
        budget.touch("not held");
        CHECK(budget.count() == 3, "touching a stranger adds nothing");
    }
    {
        g_context = "the bytes";
        ArtBudget budget(100, 100);
        (void)admit(budget, "a", 25);
        (void)admit(budget, "b", 25);
        (void)admit(budget, "c", 25);
        (void)admit(budget, "d", 25);
        CHECK(budget.bytes() == 100, "full to the byte");
        CHECK((admit(budget, "e", 1) == Names{"a"}), "one byte over evicts the oldest");
        CHECK(budget.bytes() == 76, "and the sum follows");
        CHECK((admit(budget, "f", 25) == Names{"b"}), "as much as it takes to fit, and no more");
    }
    {
        g_context = "too big";
        ArtBudget budget(100, 100);
        (void)admit(budget, "a", 25);
        CHECK(admit(budget, "whale", 26, false).empty(), "over a quarter is refused and evicts nothing");
        CHECK(budget.count() == 1 && budget.bytes() == 25, "nothing changed");
        (void)admit(budget, "whale", 25);
        CHECK(budget.count() == 2, "a quarter exactly fits");
        admit(budget, "whale", 26, false);
        CHECK(budget.count() == 2 && budget.bytes() == 50, "a refused new size leaves the old one");
    }
    {
        g_context = "a key held already";
        ArtBudget budget(2, 100);
        (void)admit(budget, "a", 10);
        (void)admit(budget, "b", 10);
        CHECK(admit(budget, "a", 20).empty(), "its own place, with no eviction");
        CHECK(budget.bytes() == 30 && budget.count() == 2, "the size is the new one");
        CHECK((admit(budget, "c", 10) == Names{"b"}), "and it's the most recent now");
    }
    {
        g_context = "never itself";
        ArtBudget budget(1, 100);
        (void)admit(budget, "a", 10);
        CHECK(admit(budget, "a", 20).empty(), "a budget of one can hold what it holds");
        CHECK((admit(budget, "b", 10) == Names{"a"}), "and swap it");
    }
    {
        g_context = "remove and clear";
        ArtBudget budget(10, 100);
        (void)admit(budget, "a", 10);
        (void)admit(budget, "b", 10);
        budget.remove("a");
        budget.remove("not held");
        CHECK(budget.count() == 1 && budget.bytes() == 10, "the bytes go with it");
        budget.clear();
        CHECK(budget.count() == 0 && budget.bytes() == 0, "all gone");
        CHECK(admit(budget, "a", 10).empty(), "and it starts over");
    }
    {
        g_context = "out of date";
        ArtBudget budget(3, 100);
        CHECK(!budget.markOutOfDate("not held"), "a stranger has nothing to go out of date");
        CHECK(!budget.isOutOfDate("not held"), "and isn't");
        (void)admit(budget, "a", 10);
        (void)admit(budget, "b", 10);
        CHECK(!budget.isOutOfDate("a"), "up to date on arrival");
        CHECK(budget.markOutOfDate("a"), "held, so marked");
        CHECK(budget.isOutOfDate("a"), "marked");
        CHECK(!budget.isOutOfDate("b"), "and only that one");
        CHECK(budget.count() == 2 && budget.bytes() == 20, "still held, at its size");

        budget.touch("a");
        CHECK(budget.isOutOfDate("a"), "drawing it changes nothing");
        CHECK(budget.markOutOfDate("a"), "and a second change is no harm");
        CHECK(budget.isOutOfDate("a"), "still marked");
        CHECK(admit(budget, "a", 200, false).empty(), "an image refused");
        CHECK(budget.isOutOfDate("a"), "leaves the old one out of date");
        CHECK(budget.bytes() == 20, "and held");
        CHECK(admit(budget, "a", 15).empty(), "a new image");
        CHECK(!budget.isOutOfDate("a"), "ends it");
        CHECK(budget.bytes() == 25, "at the new size");

        budget.markOutOfDate("a");
        budget.remove("a");
        CHECK(!budget.isOutOfDate("a"), "removing it ends it");
        (void)admit(budget, "a", 10);
        CHECK(!budget.isOutOfDate("a"), "and it doesn't come back with the key");

        budget.markOutOfDate("b");
        (void)admit(budget, "c", 10);
        CHECK((admit(budget, "d", 10) == Names{"b"}), "out of date goes in its turn, not sooner or later");
        CHECK(!budget.isOutOfDate("b"), "and with it the mark");
        budget.markOutOfDate("c");
        budget.clear();
        CHECK(!budget.isOutOfDate("c"), "a clear ends it");
    }
    {
        g_context = "out of date, and no new image coming";
        ArtBudget budget(3, 100);
        CHECK(!budget.clearOutOfDate("not held"), "a stranger has nothing to end");
        (void)admit(budget, "a", 10);
        (void)admit(budget, "b", 10);
        CHECK(!budget.clearOutOfDate("a"), "up to date has nothing to end");
        budget.markOutOfDate("a");
        budget.markOutOfDate("b");
        CHECK(budget.clearOutOfDate("a"), "out of date, so ended");
        CHECK(!budget.isOutOfDate("a"), "and it isn't any more");
        CHECK(budget.isOutOfDate("b"), "and only that one");
        CHECK(!budget.clearOutOfDate("a"), "a second time there's nothing to end");
        CHECK(budget.count() == 2 && budget.bytes() == 20, "still held, at its size");
        (void)admit(budget, "c", 10);
        CHECK((admit(budget, "d", 10) == Names{"a"}), "and in the same place in the order");
        CHECK(!budget.clearOutOfDate("a"), "once it's gone there's nothing to end");
        CHECK(budget.markOutOfDate("b"), "a later change can mark it again");
    }
    {
        g_context = "no room at all";
        ArtBudget noCount(0, 100);
        CHECK(admit(noCount, "a", 1, false).empty(), "a count of zero refuses");
        ArtBudget noBytes(10, 0);
        CHECK(admit(noBytes, "a", 1, false).empty(), "bytes of zero refuse");
        CHECK(admit(noBytes, "b", 0).empty(), "a cover of no bytes fits, as nothing rules it out");
    }
    {
        g_context = "the default";
        ArtBudget budget;
        CHECK(admit(budget, "a", ArtBudget::kDefaultBytes / 4).empty(), "a quarter of the default");
        CHECK(admit(budget, "b", ArtBudget::kDefaultBytes / 4 + 1, false).empty(), "and no more");
    }
    {
        g_context = "against the oracle";
        const struct {
            size_t count;
            size_t bytes;
        } kShapes[] = {{1, 40}, {3, 40}, {8, 40}, {8, 1000}, {50, 400}, {1000, 100}};
        for (const auto &shape : kShapes) {
            for (unsigned seed = 1; seed <= 20; seed++) {
                std::mt19937 random(seed);
                ArtBudget budget(shape.count, shape.bytes);
                Oracle oracle(shape.count, shape.bytes);
                std::uniform_int_distribution<int> keyOf(0, 60);
                std::uniform_int_distribution<int> what(0, 11);
                std::uniform_int_distribution<size_t> sizeOf(0, shape.bytes / 3);
                for (int step = 0; step < 2000; step++) {
                    const std::string key = "k" + std::to_string(keyOf(random));
                    const int action = what(random);
                    if (action < 5) {
                        const size_t size = sizeOf(random);
                        Names evicted, expected;
                        const bool admitted = budget.admit(key, size, evicted);
                        const bool shouldAdmit = oracle.admit(key, size, expected);
                        CHECK(admitted == shouldAdmit, "admits the same");
                        CHECK(evicted == expected, "evicts the same, in the same order");
                    } else if (action < 9) {
                        budget.touch(key);
                        oracle.touch(key);
                    } else if (action < 10) {
                        budget.remove(key);
                        oracle.remove(key);
                    } else if (action < 11) {
                        CHECK(budget.markOutOfDate(key) == oracle.markOutOfDate(key), "marks the same");
                    } else {
                        CHECK(budget.clearOutOfDate(key) == oracle.clearOutOfDate(key), "ends the same");
                    }
                    CHECK(budget.isOutOfDate(key) == oracle.isOutOfDate(key), "the same mark");
                    for (int other = 0; step % 20 == 0 && other <= 60; other++) {
                        const std::string name = "k" + std::to_string(other);
                        CHECK(budget.isOutOfDate(name) == oracle.isOutOfDate(name), "the same are out of date");
                    }
                    CHECK(budget.count() == oracle.count(), "holds the same number");
                    CHECK(budget.bytes() == oracle.bytes(), "holds the same bytes");
                    CHECK(budget.count() <= shape.count, "within the count");
                    CHECK(budget.bytes() <= shape.bytes, "within the bytes");
                }
            }
        }
    }

    TEST_MAIN_END();
}
