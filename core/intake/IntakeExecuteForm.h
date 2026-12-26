//
//  IntakeExecuteForm.h
//  foo_jl_intake
//
//  Execute placement… (IntakeExecutePlan) before the run: the question, and
//  the two checkboxes that say what follows it (IntakeExecuteFollowUp). The
//  second is indented under the first: it is on only with it, and shown
//  unticked while it can't be clicked; ticking the first again brings its tick
//  back. It starts unticked every time.
//
//  The buttons, in this order: Execute, which Return presses, and "Cancel",
//  which Escape presses.
//
//  Main thread only.
//

#pragma once

#include <string>

#include "common/Base.h"
#include "common/Path.h"
#include "intake/IntakeExecuteFollowUp.h"
#include "intake/IntakeExecutePlan.h"

JL_COMPONENT_BEGIN(intake)

inline constexpr const char *kExecuteButton = "Execute";
inline constexpr const char *kExecuteSwapBox = "Swap playlist rows to the library copies when done";
inline constexpr const char *kExecuteDeleteBox = "Then delete the local copies";

struct ExecuteFormLayout {
    static constexpr int kIndent = 18;  // of the second checkbox
    static constexpr int kGap = 6;
};

class ExecuteForm {
public:
    ExecuteForm(const ExecutePlan &plan, bool swap, path::Style style)
        : title_(executeSheetTitle(plan)), message_(executeSheetText(plan, 10, style)), swap_(swap) {}

    const std::string &title() const { return title_; }
    const std::string &message() const { return message_; }

    FollowUpCheckboxes boxes() const { return followUpCheckboxes(swap_, delete_); }
    void tickSwap(bool on) { swap_ = on; }
    void tickDelete(bool on) {
        if (boxes().deleteEnabled) delete_ = on;
    }

    RunFollowUps choice() const { return chosenFollowUps(swap_, boxes().deleteOn); }

private:
    std::string title_;
    std::string message_;
    bool swap_;
    bool delete_ = false;  // as last ticked, kept while the first is unticked
};

JL_COMPONENT_END
