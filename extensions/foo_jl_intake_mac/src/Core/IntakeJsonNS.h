//
//  IntakeJsonNS.h
//  foo_jl_intake
//
//  A value of the CLI's JSON (core/intake/IntakeJson.h) for the parsers that
//  read Foundation objects.
//

#pragma once

#import <Foundation/Foundation.h>

#include "IntakeNames.h"
#include "intake/IntakeJson.h"

namespace intake JL_HIDDEN {

// What NSJSONSerialization makes of the same JSON; nil for null. Call inside
// an autorelease pool.
id _Nullable foundationValue(const Json &value);

} // namespace intake
