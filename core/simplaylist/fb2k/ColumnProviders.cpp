//
//  ColumnProviders.cpp
//  foo_simplaylist_mac
//

#include "ColumnProviders.h"

#include "common/Text.h"

#include <SDK/foobar2000.h>
#include <SDK/playlistColumnProvider.h>

#include <set>

JL_COMPONENT_BEGIN(simplaylist)
namespace columns {
namespace {

using fb2k::playlistColumnProvider;

// Nothing for a null text, and for one that isn't UTF-8.
std::optional<std::string> textOf(const fb2k::stringRef &text) {
    if (!text.is_valid()) return std::nullopt;
    std::string out = text->c_str();
    return text::isValidUtf8(out) ? std::optional<std::string>(std::move(out)) : std::nullopt;
}

// A provider may answer with a null GUID, which would name every such column the same. It stays id-less, and goes by name.
std::string idOf(const GUID &guid) {
    return guid == pfc::guid_null ? std::string() : std::string(kSdkPrefix) + pfc::print_guid(guid).c_str();
}

}  // namespace

Provided providedColumns(const Guard &guard) {
    Provided out;
    std::set<std::string> seen;
    out.complete = guard("Column provider enumeration", [&] {
        for (auto provider : playlistColumnProvider::enumerate()) {
            const size_t count = provider->numColumns();
            for (size_t i = 0; i < count; i++) {
                const std::optional<std::string> name = textOf(provider->columnName(i));
                const std::optional<std::string> pattern = textOf(provider->columnFormatSpec(i));
                const unsigned flags = provider->columnFlags(i);
                if (!name || name->empty() || !pattern || pattern->empty() || !seen.insert(*name).second) continue;

                const Alignment alignment = (flags & playlistColumnProvider::flag_alignRight)    ? Alignment::Right
                                            : (flags & playlistColumnProvider::flag_alignCenter) ? Alignment::Center
                                                                                                 : Alignment::Left;
                const ColumnPtr column = std::make_shared<Column>(*name, *pattern, 100, alignment);
                column->setId(idOf(provider->columnID(i)));
                out.columns.push_back(column);
            }
        }
    });
    return out;
}

std::optional<ProvidedSort> providedSort(const std::string &id, const Guard &guard) {
    if (id.rfind(kSdkPrefix, 0) != 0) return std::nullopt;
    std::optional<ProvidedSort> found;
    const bool complete = guard("Column provider sort info", [&] {
        for (auto provider : playlistColumnProvider::enumerate()) {
            const size_t count = provider->numColumns();
            for (size_t i = 0; i < count && !found; i++) {
                if (idOf(provider->columnID(i)) != id) continue;
                ProvidedSort sort;
                sort.script = textOf(provider->columnSortScript(i));
                sort.positionDependent = (provider->columnFlags(i) & playlistColumnProvider::flag_positionDependant) != 0;
                found = sort;
            }
            if (found) break;
        }
    });
    return complete ? found : std::nullopt;
}

}  // namespace columns
JL_COMPONENT_END
