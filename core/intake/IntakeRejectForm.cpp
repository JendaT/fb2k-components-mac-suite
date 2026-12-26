//
//  IntakeRejectForm.cpp
//  foo_jl_intake
//

#include "intake/IntakeRejectForm.h"

#include "intake/IntakeRejectReason.h"

JL_COMPONENT_BEGIN(intake)

RejectForm::RejectForm(const std::vector<ActionRoot> &roots, std::size_t lastChoice, path::Style style)
    : title_(roots.size() == 1 ? "Reject this album?" : "Reject " + std::to_string(roots.size()) + " albums?"),
      message_(affectedAlbumsText(roots, style) + "\n\nReject only changes the intake state. No files are deleted."),
      choice_(rejectInitialChoice(lastChoice)) {}

bool RejectForm::freeText() const {
    return rejectChoiceIsOther(choice_);
}

std::string RejectForm::text() const {
    return freeText() ? typed_ : rejectReasonChoices()[choice_];
}

void RejectForm::type(const std::string &text) {
    if (freeText()) typed_ = text;
}

std::string RejectForm::reason() const {
    return rejectReasonFor(choice_, typed_);
}

JL_COMPONENT_END
