//
//  PaginationPolicy.h
//
//  Pure decision logic for paging through Tidal collection endpoints.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

enum class PageAction {
    Done,         // Last page
    Continue,     // More to come: fetch next page at offset == accumulated
    FailCeiling,  // Too many items: fail the whole fetch
};

/// Decide what to do after receiving one page. `accumulated` includes the
/// page just received. A short page (pageCount < limit) completes the
/// collection. A full page with accumulated >= ceiling fails the entire
/// fetch: a truncated list must never be returned as if complete, because
/// the sync engine would plan destructive changes against the missing tail.
PageAction actionAfterPage(std::int64_t pageCount, std::int64_t accumulated, std::int64_t limit, std::int64_t ceiling);

/// The same with the total the server states (-1: none). Below it a short page
/// is not the last one; only an empty page is, and then the collection is
/// incomplete: Done with accumulated < total.
PageAction actionAfterPage(std::int64_t pageCount, std::int64_t accumulated, std::int64_t total, std::int64_t limit,
                           std::int64_t ceiling);

JL_COMPONENT_END
