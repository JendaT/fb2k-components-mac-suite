//
//  IntakeNames.h
//  foo_jl_intake
//
//  The names of core/intake (jl::intake) under this component's own
//  namespace, for the files that include one of its headers.
//
//  JL_HIDDEN stands at every opening of `namespace intake` in src: the
//  attribute holds for that block alone, and an exported function would
//  export the core types in its signature with it. The Mac loader merges
//  such names between components.
//

#pragma once

#include "common/Base.h"
#include "common/Json.h"

JL_COMPONENT_BEGIN(intake)
JL_COMPONENT_END

namespace intake JL_HIDDEN {
using namespace jl::intake;
using jl::Json;
}
