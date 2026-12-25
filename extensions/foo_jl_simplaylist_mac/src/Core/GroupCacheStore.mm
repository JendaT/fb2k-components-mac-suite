//
//  GroupCacheStore.mm
//  foo_simplaylist_mac
//
//  See GroupCacheStore.h.
//

#import "GroupCacheStore.h"

#import "GroupCacheCodec.h"

#include "OpenPathTimers.h"
#include "Services.h"
#include "common/Text.h"

namespace simplaylist {

namespace {

// A GroupLayout as the store has it.
struct HeldLayout final : CachedLayout {
    explicit HeldLayout(GroupLayoutPtr held) : layout(std::move(held)) {}
    const std::string &spec() const override { return layout->specKey; }
    size_t itemCount() const override { return layout->itemCount; }
    size_t groupCount() const override { return layout->groupStarts.size(); }
    bool isFull() const override { return layout->isFull(); }

    // Boxed numbers are pointers, a header is an object and its text.
    size_t memoryBytes() const override {
        size_t bytes = 256 + layout->groupStarts.size() * 80 + layout->subgroupStarts.size() * 64;
        for (const std::string &header : layout->groupHeaders) bytes += jl::text::utf16Length(header);
        for (const std::string &header : layout->subgroupHeaders) bytes += jl::text::utf16Length(header);
        return bytes;
    }
    bool sameMemoryAs(const CachedLayout &other) const override {
        const GroupLayout &a = *layout, &b = *held(other);
        return a.groupHeaders.same(b.groupHeaders) && a.subgroupHeaders.same(b.subgroupHeaders) &&
               a.groupStarts.size() == b.groupStarts.size() && a.subgroupStarts.size() == b.subgroupStarts.size();
    }
    bool sameContentsAs(const CachedLayout &other) const override {
        const GroupLayout &a = *layout, &b = *held(other);
        return a.fingerprint == b.fingerprint && a.specKey == b.specKey && equalRaw(a, b) &&
               a.groupDurations == b.groupDurations;
    }
    std::optional<std::string> file() const override { return groupCacheText(*layout); }

    // The store has only layouts that this file gave it.
    static const GroupLayoutPtr &held(const CachedLayout &any) { return static_cast<const HeldLayout &>(any).layout; }

    const GroupLayoutPtr layout;
};

CachedLayoutPtr held(GroupLayoutPtr layout) {
    return layout ? std::make_shared<const HeldLayout>(std::move(layout)) : nullptr;
}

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
    host.decode = [](std::string_view file) { return held(decodeGroupCache(file)); };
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

std::optional<GroupCacheStore::Hit> GroupCacheStore::lookup(const PlaylistRef &ref, const std::string &specKey,
                                                            size_t itemCount, uint64_t epoch) {
    const std::optional<CachedLayouts::Hit> hit = m_layouts.lookup(ref, specKey, itemCount, epoch);
    if (!hit) return std::nullopt;
    return Hit{HeldLayout::held(*hit->layout), (LayoutFreshness)hit->freshness};
}

void GroupCacheStore::put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch, uint64_t readMarks) {
    m_layouts.put(ref, held(std::move(full)), validatedEpoch, readMarks);
}

size_t GroupCacheStore::layoutBytes(const std::string &directory) { return CachedLayouts::layoutBytes(files(), directory); }

bool GroupCacheStore::writeBuilt(const PlaylistRef &ref, GroupLayoutPtr full, size_t directoryBudget) {
    return m_layouts.writeBuilt(ref, held(std::move(full)), directoryBudget);
}

}  // namespace simplaylist
