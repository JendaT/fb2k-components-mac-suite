//
//  playlistColumnProvider.h
//  foo_simplaylist_mac
//
//  See foobar2000.h beside this file: the columns a script provides.
//

#pragma once

namespace fb2k {
struct playlistColumnProvider {
    static constexpr unsigned flag_alignLeft = 0, flag_alignRight = 1 << 0, flag_alignCenter = 1 << 1, flag_positionDependant = 1 << 3;

    static std::vector<std::shared_ptr<playlistColumnProvider>> enumerate() {
        std::vector<std::shared_ptr<playlistColumnProvider>> all;
        for (size_t i = 0; i < store_script::host().providers.size(); i++) {
            all.push_back(std::make_shared<playlistColumnProvider>());
            all.back()->m_service = i;
        }
        return all;
    }
    size_t numColumns() { return columns().size(); }
    GUID columnID(size_t col) { return columns()[col].guid.empty() ? GUID{} : pfc::GUID_from_text(columns()[col].guid.c_str()); }
    stringRef columnFormatSpec(size_t col) { return text(columns()[col].pattern); }
    stringRef columnSortScript(size_t col) { return text(columns()[col].sort); }
    stringRef columnName(size_t col) {
        if (m_service == 0 && (int)col == store_script::host().providerThrowsAt) throw std::runtime_error("provider failed");
        return text(columns()[col].name);
    }
    unsigned columnFlags(size_t col) { return columns()[col].flags; }

private:
    size_t m_service = 0;
    const std::vector<store_script::ProvidedColumn> &columns() const { return store_script::host().providers[m_service]; }
    static stringRef text(const std::optional<std::string> &value) { return value ? refTo(*value) : stringRef{}; }
};
}  // namespace fb2k
