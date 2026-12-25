//
//  IntakePathNS.h
//  foo_jl_intake
//
//  IntakePath (core/intake) for NSString callers.
//

#pragma once

#import <Foundation/Foundation.h>

#include <string>

#include "IntakeNames.h"
#include "intake/IntakePath.h"

namespace intake JL_HIDDEN {

// Copies the UTF-8 bytes of `string` into `out` without autoreleasing
// anything. A nil string yields an empty `out`.
void copyUTF8(NSString *_Nullable string, std::string &out);

} // namespace intake

NS_ASSUME_NONNULL_BEGIN

/// Foundation convenience for callers holding NSStrings (e.g. root paths from
/// parsed status JSON): the normalised match key, or nil unless the status is
/// Ok. A lookup key only: never use it for filesystem access (see the top of
/// IntakePath.h). `status` (optional) receives the status either way.
JL_HIDDEN NSString *_Nullable IntakeNormalizedPath(NSString *_Nullable path,
                                         intake::PathStatus *_Nullable status);

NS_ASSUME_NONNULL_END
