//
//  TidalSaverTests.cpp
//
//  The scenarios of SaveScenarios.h, on a disk in memory
//

#include "SaverRig.h"
#define JL_TEST_SAVE_ACTIONS  // below
#include "NoMenuActions.h"
#include "WindowsImports.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::saving;

JL_COMPONENT_BEGIN(tidal)

// The scenario answers.
FolderPick pickSaveFolder(std::size_t count, bool isFlat, const std::string &start) {
    FolderPick out{.isFlat = isFlat};
    out.folder = saving::pick(pickFolderMessage(count, isFlat), kPickFolderButton, kPickFolderFlat, isFlat, start, [&] {
        out.isFlat = !out.isFlat;
        return pickFolderMessage(count, out.isFlat);
    });
    return out;
}

GenreAnswer askForCollection(const GenreQuestion &question) {
    if (!executor()->onMain()) note("!! asked off the main thread");
    const std::string filled = question.collections.empty() ? "" : question.collections.front();
    const Answered answer = saving::ask(question.title, GenreQuestion::kDetails, {GenreQuestion::kSave, GenreQuestion::kSkip, GenreQuestion::kCancelRemaining},
                                        question.collections, filled);
    return {static_cast<GenreAnswer::Button>(answer.button), answer.value.value_or(filled)};
}

JL_COMPONENT_END

TEST(scenarios) {
    disk() = {std::make_shared<MemoryFiles>(), "C:\\disk", "C:\\temporary"};
    beginSaving();
    foobar2000_get_interface(&player::program(), nullptr)->services_init(true);
    // Never destroyed: what a scenario left running points to it.
    CoreRig &rig = *new CoreRig([](const std::string &a, const std::string &b) { return text::lower(a) < text::lower(b); });
    const auto recorded = player::readRecorded(JL_FIXTURES "/save_scenarios.txt");
    const std::vector<Scenario> all = saving::scenarios();
    for (const Scenario &scenario : all) CHECK_EQ(differenceFrom(recorded, rig, scenario), "");
    CHECK_EQ(recorded.size(), all.size());
    for (const Check &check : checks()) CHECK_EQ(check.got(rig), check.wanted);
    CHECK_EQ(waysOfWriting(rig), kWaysOfWriting);
    CHECK_EQ(accents(rig), wantedAccents("\u00e9", "\u00ef", "\u00f6"));
}
