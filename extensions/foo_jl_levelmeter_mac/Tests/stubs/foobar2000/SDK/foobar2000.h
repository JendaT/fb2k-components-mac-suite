//
//  foobar2000.h (stub)
//  foo_jl_levelmeter_mac
//
//  The few SDK names that LevelMeterConfig.h uses, over a store in memory,
//  so that the settings can be tested without foobar2000.
//

#pragma once

#include <cstdint>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t Data4[8];
};

namespace pfc {
class string8 {
public:
    string8 &operator<<(const char *s) { _s += s; return *this; }
    const char *c_str() const { return _s.c_str(); }
private:
    std::string _s;
};
}

namespace fb2k {
class configStore {
public:
    std::map<std::string, int64_t> values;
    // What was asked for, "key=default", in order.
    std::vector<std::string> reads;

    static inline bool unavailable = false;
    static configStore &instance() { static configStore store; return store; }
    static configStore *get() {
        if (unavailable) throw std::runtime_error("no store");
        return &instance();
    }
    int64_t getConfigInt(const char *key, int64_t defaultVal) {
        reads.push_back(std::string(key) + "=" + std::to_string(defaultVal));
        const auto it = values.find(key);
        return it == values.end() ? defaultVal : it->second;
    }
    void setConfigInt(const char *key, int64_t value) { values[key] = value; }
};
}
