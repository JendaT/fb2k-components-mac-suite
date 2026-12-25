//
//  SelectionHost.h
//  foo_simplaylist_mac
//
//  The list view, as far as every display style's input needs it (ListInput.h, GridViewModel.h).
//

#pragma once

#include "common/Geometry.h"
#include "simplaylist/LayoutModel.h"
#include "simplaylist/SelectionModel.h"

#include <cstdint>
#include <functional>

JL_COMPONENT_BEGIN(simplaylist)

class SelectionHost {
public:
    virtual ~SelectionHost() = default;
    virtual const LayoutModel &rows() const = 0;
    virtual PressedTrackPtr trackAt(int64_t index) const = 0;

    virtual const SelectionModel &selection() const = 0;
    virtual void changeSelection(const std::function<void(SelectionModel &)> &change) = 0;
    virtual void selectionChanged() = 0;        // after the last of an input's changes: tells whoever listens
    virtual void reveal(const Rect &item) = 0;  // scrolls as little as it takes
    virtual void redraw() = 0;
    virtual void redraw(const Rect &area) = 0;
};

JL_COMPONENT_END
