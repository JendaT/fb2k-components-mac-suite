//
//  BCRefreshCore.h
//  What a finished refresh means for the status text and the "last refreshed" time (pure).
//

#pragma once

#include <cstddef>

namespace bcrefresh {

struct Outcome {
    bool recordSuccess;  // set the last-refresh time (otherwise the next page open retries)
    bool showError;      // set the status text to "Can't reach Bandcamp"
};

// `skipped`: albums whose song fetch failed. `albumsShown`: albums in the catalogue at the end.
inline Outcome outcomeForFinish(size_t skipped, size_t albumsShown) {
    if (skipped == 0) return { true, false };
    return { false, albumsShown == 0 };
}

}  // namespace bcrefresh
