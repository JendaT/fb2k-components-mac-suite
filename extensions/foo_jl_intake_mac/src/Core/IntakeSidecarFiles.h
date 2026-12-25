//
//  IntakeSidecarFiles.h
//  foo_jl_intake
//
//  The Mac's file access for sidecars (SidecarFileAccess) and which errno
//  says that a share is gone.
//
//  Thread-safety: the access is stateless and may be shared.
//

#pragma once

#include "IntakeNames.h"
#include "intake/IntakeSidecarMembers.h"

namespace intake JL_HIDDEN {

// opendir/readdir and open/read; files over 16 MB fail to read. Stateless,
// so the one instance may serve any thread.
SidecarFileAccess &posixSidecarFileAccess();

// An errno that says the share itself is unreachable (a stalled or dropped
// network mount), not that one entry is missing: ETIMEDOUT, ENOTCONN, EIO,
// EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH, ECONNRESET, ECONNABORTED,
// ESTALE.
bool isShareUnreachableError(int error);

// The errno as SidecarFileAccess reports it.
jl::Error sidecarFileError(int error);

} // namespace intake
