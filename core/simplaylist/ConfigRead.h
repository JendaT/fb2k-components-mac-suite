//
//  ConfigRead.h
//  foo_simplaylist_mac
//
//  What a config read found. On its own, with no SDK, so pure code can take its reads
//  as parameters.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace simplaylist_config {

// Missing is a stored nothing, and a caller may act on it. Unreadable says nothing about
// what is stored, so it is never to be taken for Missing, and nothing may be decided or
// written on the strength of it.
enum class ConfigRead { Missing, Value, Unreadable };

}  // namespace simplaylist_config
JL_COMPONENT_END
