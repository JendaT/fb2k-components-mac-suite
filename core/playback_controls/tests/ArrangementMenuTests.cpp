#include "common/tests/Check.h"
#include "playback_controls/ArrangementMenu.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
const std::vector<ArrangementInfo> kAll = {{"a", "Classic", true}, {"b", "Compact", true}, {"c", "Mine"}, {"d", "Newer", false, false}};

// "Classic*" is checked, "Newer!" can't be chosen.
std::string titles(const std::vector<MenuItem>& items) {
    std::string s;
    for (const MenuItem& i : items) {
        s += i.kind == MenuItem::Kind::Separator ? "-;" : i.title + (i.checked ? "*" : "") + (i.enabled ? "" : "!") + ";";
    }
    return s;
}
}

TEST(aLayoutPanel) {
    const ArrangementMenu menu = arrangementMenu({"main"}, kAll, "c");
    CHECK_EQ(titles(menu.items), "Customize Controls...;Arrangement;Use a Separate Arrangement for This Panel...;-;Playback Controls Settings...;");
    CHECK_EQ(menu.items.at(2).id, int{MenuSeparate});
    CHECK_EQ(menu.items.at(4).id, int{MenuSettings});
    const std::vector<MenuItem>& choices = menu.items.at(1).children;
    CHECK_EQ(menu.items.at(0).id, int{MenuCustomize});
    CHECK(menu.items.at(1).kind == MenuItem::Kind::Submenu);
    CHECK_EQ(titles(choices), "Classic;Compact;-;Mine*;Newer!;-;Save as New...;");
    CHECK_EQ(choices.back().id, int{MenuSaveAsNew});
    const std::string ids[] = {"a", "b", "", "c", "d"};
    for (std::size_t i = 0; i < std::size(ids); i++) {
        if (!ids[i].empty()) CHECK_EQ(menu.arrangements.at(static_cast<std::size_t>(choices.at(i).id - MenuFirstArrangement)), ids[i]);
    }
}

TEST(withoutOnesOfTheUser) {
    const ArrangementMenu menu = arrangementMenu({"main"}, {{"a", "Classic", true}, {"b", "Compact", true}}, "a");
    CHECK_EQ(titles(menu.items.at(1).children), "Classic*;Compact;-;Save as New...;");
}

TEST(otherPanels) {
    for (const char* key : {"shell.pane", "shell.other", "id.controls-2"}) {
        CHECK_EQ(titles(arrangementMenu({key}, kAll, "a").items), "Customize Controls...;Arrangement;-;Playback Controls Settings...;");
    }
    for (const char* key : {"shell.bar", "shell.top"}) CHECK(arrangementMenu({key}, kAll, "a").items.empty());
}

TEST(theFirstFreeLine) {
    CHECK_EQ(separateLine({}), "playback_controls instance_id=controls-2");
    CHECK_EQ(separateLine({{"main"}, {"id.controls-3"}, {"shell.controls-2"}}), "playback_controls instance_id=controls-2");
    CHECK_EQ(separateLine({{"id.controls-3"}, {"id.controls-2"}}), "playback_controls instance_id=controls-4");
    const Prompt prompt = separatePrompt("the line");
    CHECK(prompt.message.ends_with("\n\nthe line"));
    CHECK_EQ(prompt.buttons.at(kCopyLine), "Copy Line");
    CHECK_EQ(prompt.buttons.at(static_cast<std::size_t>(prompt.cancel)), "Cancel");
}
