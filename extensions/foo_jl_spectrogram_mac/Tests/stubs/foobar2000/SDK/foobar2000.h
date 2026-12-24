#pragma once

//
// The part of the SDK that src/Core/SpectrogramConfig.h uses, with settings
// in memory: enough to compile the panel's view and the themes in a test.
//

#include <cstdint>
#include <map>
#include <string>

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t  Data4[8];
};

namespace pfc {
class string8 {
public:
    string8& operator<<(const char* s) { _text += s; return *this; }
    const char* c_str() const { return _text.c_str(); }
private:
    std::string _text;
};
}

namespace fb2k {
class configStore {
public:
    static configStore* get() { static configStore store; return &store; }
    int64_t getConfigInt(const char* key, int64_t fallback) {
        const auto found = values.find(key);
        return found == values.end() ? fallback : found->second;
    }
    void setConfigInt(const char* key, int64_t value) { values[key] = value; }
    std::map<std::string, int64_t> values;
};
}
