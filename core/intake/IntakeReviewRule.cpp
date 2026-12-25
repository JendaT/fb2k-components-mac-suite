//
//  IntakeReviewRule.cpp
//  foo_jl_intake
//

#include "intake/IntakeReviewRule.h"

#include "intake/IntakeStatusModel.h"

JL_COMPONENT_BEGIN(intake)

bool recordNeedsReview(const IntakeRecord &record) {
    if (!record.needsReview) return false;
    return record.status == IntakeStatus::Resolved || record.status == IntakeStatus::Proposed;
}

JL_COMPONENT_END
