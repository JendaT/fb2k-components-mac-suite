//
//  GroupCacheStore.mm
//  foo_simplaylist_mac
//
//  See GroupCacheStore.h.
//

#import "GroupCacheStore.h"

#include "OpenPathTimers.h"
#include "Services.h"

namespace simplaylist {

namespace {

// Never destroyed, as a write may outlast the waits at quit.
jl::Files &files() {
    static auto *const made = new std::shared_ptr<jl::Files>(jl::makeFiles());
    return **made;
}

CachedLayouts::Host host(ShutdownGate &gate, std::function<void(const std::string &)> log) {
    CachedLayouts::Host host;
    host.files = std::shared_ptr<jl::Files>(std::shared_ptr<void>(), &files());
    host.executor = jl::makeExecutor();
    host.clock = jl::makeClock();
    host.enter = CachedLayouts::entering(gate);
    host.log = std::move(log);
    return host;
}

}  // namespace

GroupCacheStore::GroupCacheStore(std::string directory, Limits limits, ShutdownGate &gate,
                                 std::function<void(const std::string &)> log)
    : m_layouts(std::move(directory), limits, host(gate, std::move(log)), watch()) {}

CachedLayouts::Watch GroupCacheStore::watch() {
    CachedLayouts::Watch watch;
    watch.readBegins = [] { SPL_BEGIN(cache_get); };
    watch.readEnds = []([[maybe_unused]] size_t bytes) { SPL_END(cache_get, (int32_t)bytes); };
    watch.parseBegins = [] { SPL_BEGIN(cache_parse); };
    watch.parseEnds = [] { SPL_END(cache_parse); };
    watch.beforeWrite = [this] { if (m_beforeWrite) m_beforeWrite(); };
    watch.afterBuiltRename = [this](const std::string &path) { if (m_afterBuiltRename) m_afterBuiltRename(path); };
    watch.builtEnds = []([[maybe_unused]] size_t bytes, [[maybe_unused]] BuiltWrite outcome) {
        SPL_MARK(bld_write, (int32_t)bytes, (int32_t)outcome);
    };
    return watch;
}

size_t GroupCacheStore::layoutBytes(const std::string &directory) { return CachedLayouts::layoutBytes(files(), directory); }

}  // namespace simplaylist
