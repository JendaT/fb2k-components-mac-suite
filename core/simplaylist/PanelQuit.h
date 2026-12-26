//
//  PanelQuit.h
//  foo_simplaylist_mac
//
//  A panel's part in the quit: it saves, then stops. On Windows its window asks first and the panels' callbacks after it, on
//  the Mac the callbacks alone (PanelEvents::quitPanels). Each half happens once, whoever asks for it. A save that throws
//  isn't tried again, and never keeps the panel from letting go of its tracks, which have to be gone before the host is.
//

#pragma once

#include "common/Base.h"

#include <functional>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

class PanelQuit {
public:
    PanelQuit(std::function<void()> save, std::function<void()> stop) : m_save(std::move(save)), m_stop(std::move(stop)) {}

    void save() {
        if (!std::exchange(m_saved, true)) m_save();
    }
    void stop() {
        if (!std::exchange(m_stopped, true)) m_stop();
    }
    // What the save threw comes out once the panel has stopped.
    void saveAndStop() {
        try {
            save();
        } catch (...) {
            stop();
            throw;
        }
        stop();
    }

private:
    std::function<void()> m_save, m_stop;
    bool m_saved = false, m_stopped = false;
};

JL_COMPONENT_END
