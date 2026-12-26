//
//  IntakeRejectForm.h
//  foo_jl_intake
//
//  The question of "Reject…": the albums, and a reason from a pop-up of
//  presets above a text field (IntakeRejectReason). A preset shows its text in
//  the field, disabled; "Other…" enables it, and what was typed there stays
//  while the pop-up goes to a preset and back. Return rejects, Escape cancels.
//
//  Main thread only.
//

#pragma once

#include <cstddef>
#include <string>
#include <vector>

#include "common/Base.h"
#include "intake/IntakeActionTable.h"

JL_COMPONENT_BEGIN(intake)

struct RejectFormLayout {
    static constexpr double kWidth = 320, kPopupHeight = 26, kGap = 8, kFieldHeight = 22;
};

inline constexpr const char *kRejectButton = "Reject";
inline constexpr const char *kRejectPopupName = "Reason";
inline constexpr const char *kRejectFieldName = "Reason for rejecting";
inline constexpr const char *kRejectPlaceholder = "Reason (optional)";

class RejectForm {
public:
    // `lastChoice`: rejectInitialChoice's.
    RejectForm(const std::vector<ActionRoot> &roots, std::size_t lastChoice, path::Style style);

    const std::string &title() const { return title_; }
    const std::string &message() const { return message_; }

    std::size_t choice() const { return choice_; }
    // "Other…" is chosen: the field is enabled, and has the keys.
    bool freeText() const;
    // What the field shows.
    std::string text() const;

    // Before choose() and reason(): what the field holds now.
    void type(const std::string &text);
    void choose(std::size_t choice) { choice_ = choice; }

    // For the CLI; "" for none.
    std::string reason() const;

private:
    std::string title_, message_;
    std::size_t choice_ = 0;
    std::string typed_;  // under "Other…"
};

JL_COMPONENT_END
