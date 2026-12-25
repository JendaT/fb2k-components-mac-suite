//
//  TagRead.mm
//  foo_simplaylist_mac
//
//  See TagRead.h.
//

#include "TagRead.h"
#include "simplaylist/SearchFold.h"
#include "simplaylist/TagValues.h"
#include "../Core/CoreNames.h"

namespace simplaylist {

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
    TagTexts out;
    if (track.is_empty()) return out;
    metadb_info_container::ptr info, browse;
    track->get_browse_info_ref(info, browse);
    const file_info *const infos[2] = {info.is_valid() ? &info->info() : nullptr,
                                       browse.is_valid() ? &browse->info() : nullptr};
    std::vector<std::string> dates = valuesOf(infos, "date");
    for (const std::string &date : dates) {
        if (TagValues::yearOf(date) == 0) continue;
        out.date = date;
        break;
    }
    if (out.date.empty() && !dates.empty()) out.date = std::move(dates.front());
    std::vector<std::string> bpms = valuesOf(infos, "bpm");
    if (!bpms.empty()) out.bpm = std::move(bpms.front());
    out.genres = valuesOf(infos, "genre");
    return out;
}

TagFacts tagFactsOf(const TagTexts &texts) {
    TagFacts out;
    out.year = TagValues::yearOf(texts.date);
    out.bpm = TagValues::bpmOf(texts.bpm);
    for (const std::string &genre : TagValues::genresOf(texts.genres)) out.genreKeys.push_back(tagKey(genre));
    return out;
}

}  // namespace simplaylist
