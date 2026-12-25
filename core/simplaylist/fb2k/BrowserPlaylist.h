//
//  BrowserPlaylist.h
//  foo_simplaylist_mac
//
//  The Browser playlist's focus and selection, as the search element reads and sets them. Main thread.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <functional>
#include <optional>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

class BrowserPlaylist {
public:
    // The playlist's number now, asked at each call; none while there isn't one, and then nothing below does anything.
    using Find = std::function<std::optional<size_t>()>;
    explicit BrowserPlaylist(Find find) : m_find(std::move(find)) {}

    bool hasFocusItem() const;
    bool hasTracks() const;
    void focusFirst() const;             // nothing for an empty one
    // The focus and the whole selection at one track; the playlist's panels scroll to it. Nothing past the end.
    void select(size_t place) const;

private:
    Find m_find;
};

JL_COMPONENT_END
