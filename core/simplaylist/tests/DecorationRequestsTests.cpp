//
//  DecorationRequestsTests.cpp
//  foo_simplaylist_mac
//

#include "TestHarness.h"
#include "simplaylist/DecorationRequests.h"

using namespace jl::simplaylist;

int main() {
    {
        g_context = "handles";
        DecorationRequests asked;
        const uint64_t before = asked.generation();
        CHECK(asked.ask(1) && asked.ask(2) && !asked.ask(1), "asked once");
        CHECK(asked.answered({1, 2}, before), "an answer that counts");
        CHECK(asked.ask(1), "and asked again");
        asked.answersChanged();
        CHECK(!asked.ask(1), "a change doesn't take back what is out");
        CHECK(!asked.answered({1}, before), "but its answer doesn't count");
        CHECK(asked.ask(1), "and it may be asked again");
        asked.groupsChanged();
        CHECK(!asked.ask(1), "nor does another content");
    }
    {
        g_context = "groups";
        DecorationRequests asked;
        const uint64_t before = asked.generation();
        CHECK(asked.askGroup(7) && !asked.askGroup(7) && asked.isAskingGroup(7), "asked once");
        CHECK(asked.groupAnswered(7, before) && !asked.isAskingGroup(7), "an answer that counts");
        asked.askGroup(7);
        asked.answersChanged();
        CHECK(asked.isAskingGroup(7) && !asked.groupAnswered(7, before), "changed tags: still out, and dropped");
        asked.askGroup(7);
        asked.groupsChanged();
        CHECK(!asked.isAskingGroup(7), "another group has that number now");
        // Not what it should do: the request out now loses its mark, so the provider may be asked twice.
        const uint64_t earlier = asked.generation();
        asked.askGroup(7);
        asked.groupsChanged();
        asked.askGroup(7);
        CHECK(!asked.groupAnswered(7, earlier), "an answer from before the change doesn't count");
        CHECK(!asked.isAskingGroup(7), "but takes the newer request's mark");
    }
    {
        g_context = "several providers";
        FirstAnswers answers(4);
        RowDecorationData red, blue, colourOnly;
        red.tintRGBA = 1;
        blue.tintRGBA = 2;
        colourOnly.iconRGBA = 5;
        answers.add(0, false, red);
        answers.add(1, true, red);
        answers.add(2, false, colourOnly);
        answers.add(0, false, blue);
        answers.add(1, false, blue);
        answers.add(2, false, blue);
        const auto &merged = answers.merged();
        CHECK(merged[0].tintRGBA == 1, "the first wins");
        CHECK(merged[1].tintRGBA == 2, "a pending one doesn't");
        CHECK(merged[2].tintRGBA == 2 && merged[2].iconRGBA == 0, "nor one with no effect");
        CHECK(answers.count() == 4 && merged[3].isEmpty(), "none: an empty one");
    }
    TEST_MAIN_END();
}
