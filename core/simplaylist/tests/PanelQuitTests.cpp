//
//  PanelQuitTests.cpp
//  foo_simplaylist_mac
//
//  A panel at the quit, asked by its window, by the panels' callbacks, or by both.
//

#include "common/tests/Check.h"
#include "simplaylist/PanelQuit.h"

#include <stdexcept>
#include <string>
#include <vector>

using namespace jl;
using namespace jl::simplaylist;

namespace {

using Lines = std::vector<std::string>;

struct Panel {
    Lines done;
    bool saveFails = false;
    PanelQuit quit{[this] {
                       done.push_back("save");
                       if (saveFails) throw std::runtime_error("disk full");
                   },
                   [this] { done.push_back("stop"); }};

    // The error's text, empty for none.
    std::string windowQuits() {
        try {
            quit.saveAndStop();
        } catch (const std::exception &e) {
            return e.what();
        }
        return {};
    }
};

}  // namespace

TEST(callbacks_alone_save_and_stop) {
    Panel panel;
    panel.quit.save();
    panel.quit.stop();
    CHECK(panel.done == Lines({"save", "stop"}));
}

TEST(window_first_leaves_the_callbacks_nothing) {
    Panel panel;
    CHECK_EQ(panel.windowQuits(), std::string());
    CHECK(panel.done == Lines({"save", "stop"}));
    panel.quit.save();
    panel.quit.stop();
    CHECK_EQ(panel.windowQuits(), std::string());
    CHECK(panel.done == Lines({"save", "stop"}));
}

TEST(save_that_throws_still_stops_and_says_so) {
    Panel panel;
    panel.saveFails = true;
    CHECK_EQ(panel.windowQuits(), std::string("disk full"));
    CHECK(panel.done == Lines({"save", "stop"}));
    panel.quit.save();
    panel.quit.stop();
    CHECK(panel.done == Lines({"save", "stop"}));
}

TEST(save_that_throws_from_the_callbacks_leaves_the_stop_to_them) {
    Panel panel;
    panel.saveFails = true;
    bool threw = false;
    try {
        panel.quit.save();
    } catch (const std::exception &) {
        threw = true;
    }
    CHECK(threw);
    panel.quit.stop();
    CHECK(panel.done == Lines({"save", "stop"}));
}
