//
//  DecorationCache.h
//  foo_simplaylist_mac
//
//  Cache and index of what row decorator providers answered (intake doc 04 Part A). Handles are opaque keys (the SDK layer
//  passes metadb_handle pointers); it binds playlist indices to them while preparing what's about to be drawn.
//
//  A template over the two decorations, since the Mac keeps them as the objects its views take. Main thread only: the
//  coordinator asks providers on a background queue, and commits the answers here on the main thread. No SDK and no
//  drawing. Tested by tests/DecorationCacheTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <unordered_map>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

// As jl_row_decoration. All defaults: the provider answered, with no decoration.
struct RowDecorationData {
    uint32_t tintRGBA = 0;  // 0xRRGGBBAA, 0 for none
    uint32_t iconId = 0;    // jl_icon_id, 0 for none
    uint32_t iconRGBA = 0;  // 0 for the default colour
    std::string tooltip;
    bool strikethrough = false;

    // No visible effect. An icon's colour alone has none.
    static bool isEmpty(uint32_t tintRGBA, uint32_t iconId, bool strikethrough, bool hasTooltip) {
        return tintRGBA == 0 && iconId == 0 && !strikethrough && !hasTooltip;
    }
    bool isEmpty() const { return isEmpty(tintRGBA, iconId, strikethrough, !tooltip.empty()); }
};

// As jl_group_decoration.
struct GroupDecorationData {
    std::string badgeText;
    uint32_t badgeRGBA = 0;  // 0 for the default colour
    uint32_t iconId = 0;
};

struct IsEmptyDecoration {
    bool operator()(const RowDecorationData &row) const { return row.isEmpty(); }
};

template <class Row = RowDecorationData, class Group = GroupDecorationData, class IsEmpty = IsEmptyDecoration>
class DecorationCache {
public:
    // Per handle, the source of truth. An empty decoration is kept too, so that its handle isn't asked about again;
    // hasEntry says what still has to be asked.
    void set(uintptr_t handle, Row decoration) { m_byHandle.insert_or_assign(handle, std::move(decoration)); }
    bool hasEntry(uintptr_t handle) const { return m_byHandle.contains(handle); }

    void bind(int64_t index, uintptr_t handle) { m_handles.insert_or_assign(index, handle); }
    bool isBound(int64_t index) const { return m_handles.contains(index); }
    std::optional<uintptr_t> handle(int64_t index) const {
        const auto bound = m_handles.find(index);
        return bound == m_handles.end() ? std::nullopt : std::optional(bound->second);
    }

    // Runs for each visible row of each frame. Null for an unbound index, a handle not answered yet and an empty
    // decoration. Valid until the next change.
    const Row *row(int64_t index) const {
        const auto bound = m_handles.find(index);
        if (bound == m_handles.end()) return nullptr;
        const auto entry = m_byHandle.find(bound->second);
        return entry == m_byHandle.end() || IsEmpty()(entry->second) ? nullptr : &entry->second;
    }

    // Per group index. nullopt: answered, with nothing.
    void setGroup(int64_t group, std::optional<Group> decoration) { m_groups.insert_or_assign(group, std::move(decoration)); }
    bool isGroupResolved(int64_t group) const { return m_groups.contains(group); }
    const Group *group(int64_t group) const {
        const auto entry = m_groups.find(group);
        return entry == m_groups.end() || !entry->second ? nullptr : &*entry->second;
    }

    // The playlist's content or order changed: indices and groups mean other tracks, the handles' answers still hold.
    void clearBindings() {
        m_handles.clear();
        m_groups.clear();
    }
    // Bindings stay: their rows show nothing until they are prepared again.
    void invalidate(const uintptr_t *handles, size_t count) {
        for (size_t i = 0; i < count; i++) m_byHandle.erase(handles[i]);
    }
    void invalidateAll() { m_byHandle.clear(); }
    void clearGroups() { m_groups.clear(); }

    size_t entryCount() const { return m_byHandle.size(); }
    size_t bindingCount() const { return m_handles.size(); }

private:
    std::unordered_map<uintptr_t, Row> m_byHandle;
    std::unordered_map<int64_t, uintptr_t> m_handles;
    std::unordered_map<int64_t, std::optional<Group>> m_groups;
};

JL_COMPONENT_END
