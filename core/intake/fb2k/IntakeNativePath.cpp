//
//  IntakeNativePath.cpp
//  foo_jl_intake
//

#include "intake/fb2k/IntakeNativePath.h"

#include "intake/IntakeItemPath.h"
#include "intake/fb2k/IntakePlatform.h"

JL_COMPONENT_BEGIN(intake)

namespace {

// Leaked on purpose: decorate() may still run while static destructors do.
SlowVolumeGuard &slowVolumes() {
    static SlowVolumeGuard *guard = new SlowVolumeGuard();
    return *guard;
}

} // anonymous namespace

const char *intakeNativePath(const char *path, pfc::string_base &scratch, NativePathMenuBudget *menuBudget,
                             bool *refused) {
    if (refused != nullptr) *refused = false;
    if (path == nullptr) return nullptr;
    const ItemPathKind kind = itemPathKind(path, path::kNative);
    if (kind != ItemPathKind::MacVolume) return kind == ItemPathKind::Native ? path : nullptr;

    SlowVolumeGuard &guard = slowVolumes();
    const std::string_view uuid = macVolumeUuid(path);
    if (!mayConvert(guard, menuBudget, uuid)) {
        if (refused != nullptr) *refused = true;
        return nullptr;
    }
    const uint64_t generation = guard.generation();
    const auto start = steadyNow();
    // g_get_native_path catches the filesystem service's exceptions itself
    // and returns false (leaving the input in `scratch`) when it cannot
    // convert; the guard keeps any other throw off the host's queue.
    bool converted = false;
    try {
        converted = filesystem::g_get_native_path(path, scratch);
    } catch (...) {
        converted = false;
    }
    const auto took = std::chrono::duration_cast<std::chrono::microseconds>(steadyNow() - start);
    noteConversion(guard, menuBudget, uuid, static_cast<uint64_t>(took.count()), generation);
    if (!converted) return nullptr;
    const char *native = scratch.get_ptr();
    return native[0] == '/' ? native : nullptr;
}

bool resetSlowVolumes(const char *why) {
    return forgetSlowVolumes(slowVolumes(), why);
}

JL_COMPONENT_END
