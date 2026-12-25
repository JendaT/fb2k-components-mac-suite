//
//  TagRead.cpp
//  foo_simplaylist_mac
//
//  See TagRead.h.
//

#include "TagRead.h"

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// The field's values, from the first of the two infos that has it.
std::vector<std::string> valuesOf(const file_info *const (&infos)[2], const char *field) {
    std::vector<std::string> out;
    for (const file_info *info : infos) {
        const t_size count = info ? info->meta_get_count_by_name(field) : 0;
        for (t_size i = 0; i < count; i++) {
            const char *value = info->meta_get(field, i);
            out.emplace_back(value ? value : "");
        }
        if (count > 0) break;
    }
    return out;
}

}  // namespace

TagTexts tagTextsOf(const metadb_handle_ptr &track) {
    if (track.is_empty()) return {};
    metadb_info_container::ptr info, browse;
    track->get_browse_info_ref(info, browse);
    const file_info *const infos[2] = {info.is_valid() ? &info->info() : nullptr,
                                       browse.is_valid() ? &browse->info() : nullptr};
    return tagTextsFrom(valuesOf(infos, "date"), valuesOf(infos, "bpm"), valuesOf(infos, "genre"));
}

JL_COMPONENT_END
