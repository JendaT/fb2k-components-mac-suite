//
//  IntakeItemPath.h
//  foo_jl_intake
//
//  Which foobar2000 item paths can lie on a disk, and when the path of one on
//  a network share may be asked for: the rules behind fb2k/IntakeNativePath,
//  which makes the call.
//
//  Thread-safety: reentrant; the guard is thread-safe, a budget belongs to
//  the main thread.
//

#pragma once

#include <cstdint>
#include <string_view>

#include "common/Base.h"
#include "common/Path.h"
#include "intake/IntakeSlowVolumeGuard.h"

JL_COMPONENT_BEGIN(intake)

enum class ItemPathKind {
    None,       // another scheme (a stream, an archive, ...), empty or relative: matches nothing
    Native,     // an absolute path or file://, for IntakePath as it is
    MacVolume,  // mac-volume://<UUID>/...: foobar2000 on the Mac knows the path. Never on Windows
};
ItemPathKind itemPathKind(std::string_view path, path::Style style);

// Whether to ask for the path of a row on `uuid`: not while the volume is
// marked slow, and not when the pass (`budget`, null: none) refuses it.
bool mayConvert(const SlowVolumeGuard &guard, const NativePathMenuBudget *budget, std::string_view uuid);

// One conversion for `uuid` took `micros` and began at the guard's
// `generation`. One log line when the pass refuses the volume from now on,
// and one when the guard marks it.
void noteConversion(SlowVolumeGuard &guard, NativePathMenuBudget *budget, std::string_view uuid, uint64_t micros,
                    uint64_t generation);

// Forgets every slow volume. True, with a log line that `why` starts, when
// one was marked.
bool forgetSlowVolumes(SlowVolumeGuard &guard, const char *why);

JL_COMPONENT_END
