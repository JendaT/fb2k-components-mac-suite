//
//  DesignList.h
//  foo_wave_seekbar_mac
//
//  The GPU designs as core knows them: what is stored of them, and what the
//  preferences say about them, is core's DesignChoice.
//

#pragma once

#include "wave_seekbar/DesignChoice.h"

JL_COMPONENT_BEGIN(wave_seekbar)

// All by number. Main thread.
const std::vector<DesignInfo> &designInfos();
const DesignInfo *designInfo(const std::string &slug);

JL_COMPONENT_END
