//
//  foobar2000.h (stub)
//  foo_jl_levelmeter_mac
//
//  The few SDK names that the preferences page uses, so that it can be tested
//  without foobar2000.
//

#pragma once

#include <cstdint>

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t Data4[8];
};

struct service_base {};
using service_ptr = service_base *;
struct preferences_page {
    static constexpr GUID guid_display = {};
    virtual service_ptr instantiate() = 0;
    virtual const char *get_name() = 0;
    virtual GUID get_guid() = 0;
    virtual GUID get_parent_guid() = 0;
};
#define FB2K_SERVICE_FACTORY(type) [[maybe_unused]] static type g_##type
#ifdef __OBJC__
namespace fb2k { inline service_ptr wrapNSObject(id) { return nullptr; } }
#endif
