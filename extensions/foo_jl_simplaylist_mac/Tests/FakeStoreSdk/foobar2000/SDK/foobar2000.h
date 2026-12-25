//
//  foobar2000.h
//  foo_simplaylist_mac
//
//  The SDK's names that the column and preset stores use, over core/simplaylist/tests/StoreScript.h's stand-ins, for
//  Tests/ColumnDefinitionStoreTests.mm and Tests/GroupPresetStoreTests.mm. A read that can't be answered and a write
//  that's refused throw, as the host's do.
//

#pragma once

#include "simplaylist/tests/StoreScript.h"

#include <cstdint>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t Data4[8];
};
inline bool operator==(const GUID &a, const GUID &b) { return std::memcmp(&a, &b, sizeof(GUID)) == 0; }
inline bool operator!=(const GUID &a, const GUID &b) { return !(a == b); }

namespace pfc {
class string8 {
public:
    string8(std::string text) : m_text(std::move(text)) {}
    const char *c_str() const { return m_text.c_str(); }

private:
    std::string m_text;
};
inline constexpr GUID guid_null = {};
inline GUID GUID_from_text(const char *text) {
    unsigned a, b, c, d[8];
    if (std::sscanf(text, "%8x-%4x-%4x-%2x%2x-%2x%2x%2x%2x%2x%2x", &a, &b, &c, d, d + 1, d + 2, d + 3, d + 4, d + 5, d + 6, d + 7) != 11) return {};
    GUID guid = {a, (uint16_t)b, (uint16_t)c, {}};
    for (int i = 0; i < 8; i++) guid.Data4[i] = (uint8_t)d[i];
    return guid;
}
inline string8 print_guid(const GUID &guid) {
    char text[37];
    const uint8_t *d = guid.Data4;
    std::snprintf(text, sizeof(text), "%08X-%04X-%04X-%02X%02X-%02X%02X%02X%02X%02X%02X", guid.Data1, guid.Data2, guid.Data3, d[0],
                  d[1], d[2], d[3], d[4], d[5], d[6], d[7]);
    return std::string(text);
}
}  // namespace pfc

struct FB2K_console_formatter {
    ~FB2K_console_formatter() { store_script::host().note("console: " + m_line); }
    FB2K_console_formatter &operator<<(const char *text) {
        m_line += text;
        return *this;
    }

private:
    std::string m_line;
};

namespace fb2k {
template <class T>
struct FakeRef {
    std::shared_ptr<T> object;
    bool is_valid() const { return object != nullptr; }
    T *get_ptr() const { return object.get(); }
    T *operator->() const { return object.get(); }
    template <class U>
    bool operator&=(const FakeRef<U> &other) {
        object = std::dynamic_pointer_cast<T>(other.object);
        return object != nullptr;
    }
};
struct string {
    std::string text;
    virtual ~string() = default;
    const char *c_str() const { return text.c_str(); }
};
using stringRef = FakeRef<string>;
inline stringRef refTo(const std::string &text) {
    auto made = std::make_shared<string>();
    made->text = text;
    return {made};
}
struct array {
    size_t count() const { return 0; }
    stringRef itemAt(size_t) const { return {}; }
};
using arrayRef = FakeRef<array>;

struct configStore {
    static std::string bare(const char *key) { return std::strncmp(key, "foo_simplaylist_mac.", 20) == 0 ? key + 20 : key; }
    static FakeRef<configStore> get() {
        if (store_script::host().gone) return {};
        return {std::make_shared<configStore>()};
    }
    int64_t getConfigInt(const char *key, int64_t value) { return store_script::host().readNumber(bare(key), value); }
    void setConfigInt(const char *key, int64_t value) { store_script::host().writeNumber(bare(key), value); }
    stringRef getConfigString(const char *key, const char *) {
        const std::string text = store_script::host().readText(bare(key));
        return text.empty() ? stringRef{} : refTo(text);
    }
    void setConfigString(const char *key, const char *value) { store_script::host().writeText(bare(key), value); }
    void deleteConfigString(const char *key) { store_script::host().texts.erase(bare(key)); }
    arrayRef listDomainValues(const char *, bool) { return {}; }
};
}  // namespace fb2k

#include "playlistColumnProvider.h"
