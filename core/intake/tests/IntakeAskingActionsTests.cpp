// Reject... and Assign to other collection... (IntakeAskingActions) and their questions (IntakeRejectForm,
// IntakeCollectionPicker), against the sessions recorded from the Mac's component: tests/ActionScenario.h.
#include "intake/tests/ActionsMenu.h"

using namespace jl::intake;

TEST(sessions) {
    actions::asRecorded({"reject", "assign to another collection", "no picker", "quit while the collections load", "quit with the picker open",
                         "quit with Reject open"});
}

TEST(besideTheRows) {
    g_context = "picker";
    ActionRoot root;
    root.targetCollection = "[Dub]";
    CollectionPicker picker({root}, {"[Dub]", "[Goa]"}, "", kPosix);
    picker.type("goa");
    CHECK_EQ(picker.choice(), std::string("[Goa]"), "the first match");
    picker.click(-1);
    CHECK_EQ(picker.highlighted(), std::int64_t(-1), "a click beside the rows takes the highlight away");
    CHECK(picker.text() == "goa" && !picker.canAssign(), "and leaves the field, which holds no whole name");
    picker.type("[Goa]");
    picker.click(-1);
    CHECK_EQ(picker.choice(), std::string("[Goa]"), "a whole name needs no highlight");
}

TEST(everySessionIsReplayed) {
    // Those of tests/IntakeLaneRunsTests.cpp and of this file.
    CHECK_EQ(actions::Script::sessions().size(), size_t(17 + 6), "sessions");
}
