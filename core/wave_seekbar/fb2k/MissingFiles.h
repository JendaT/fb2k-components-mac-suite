//
//  MissingFiles.h
//  foo_wave_seekbar_mac
//
//  Clear Missing Files, for the preferences. It runs in the background and
//  may outlive the page that started it (a page is built again when it gets
//  wider, and made anew when it is shown again): the result goes to the page
//  showing then. Main thread only.
//

#pragma once

#include "wave_seekbar/fb2k/WaveformStore.h"

#include <functional>

JL_COMPONENT_BEGIN(wave_seekbar)

class MissingFiles {
public:
    using Result = WaveformStore::MissingFilesResult;
    static MissingFiles &shared();

    // Whom to tell, in place of the page before
    void setPage(std::function<void(const Result &)> page) { _page = std::move(page); }
    bool clearing() const { return _clearing; }
    void clear();           // nothing while it runs already

private:
    std::function<void(const Result &)> _page;
    bool _clearing = false;
};

JL_COMPONENT_END
