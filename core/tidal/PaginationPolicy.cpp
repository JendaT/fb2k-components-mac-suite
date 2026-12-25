#include "tidal/PaginationPolicy.h"

JL_COMPONENT_BEGIN(tidal)

PageAction actionAfterPage(std::int64_t pageCount, std::int64_t accumulated, std::int64_t limit, std::int64_t ceiling) {
    // Defensive: a non-positive limit cannot page; treat the single
    // response as the whole collection.
    if (limit <= 0) return PageAction::Done;
    if (pageCount < limit) return PageAction::Done;
    if (accumulated >= ceiling) return PageAction::FailCeiling;
    return PageAction::Continue;
}

PageAction actionAfterPage(std::int64_t pageCount, std::int64_t accumulated, std::int64_t total, std::int64_t limit,
                           std::int64_t ceiling) {
    if (limit <= 0 || pageCount <= 0 || accumulated == total) return PageAction::Done;
    if (accumulated < total) return accumulated >= ceiling ? PageAction::FailCeiling : PageAction::Continue;
    return actionAfterPage(pageCount, accumulated, limit, ceiling);
}

JL_COMPONENT_END
