//
//  FindIndex.cpp
//  foo_simplaylist_mac
//

#include "FindIndex.h"

JL_COMPONENT_BEGIN(simplaylist)

template void buildPlaylistFindIndex(Executor &executor, Lane &lane, ShutdownGate &gate, FindIndexRequest request);

JL_COMPONENT_END
