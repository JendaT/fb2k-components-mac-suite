//
//  FakePreferencesHost.h
//  foo_simplaylist_mac
//
//  What the preferences pages need of the SDK beyond Tests/FakeSdkHost. A suite includes it into each of its sources with
//  -include, as the pages find the SDK through fb2k_sdk.h.
//

#pragma once

#include <foobar2000/SDK/foobar2000.h>
#import <Cocoa/Cocoa.h>

#include <memory>
#include <string>
#include <vector>

using service_ptr = FakeServicePtr<service_base>;

struct preferences_page : service_base {
    static constexpr GUID guid_display = {0x11111111, 0x2222, 0x3333, {1, 2, 3, 4, 5, 6, 7, 8}};
};
struct preferences_page_v2 : preferences_page {
    using FakeEntryPoint = preferences_page_v2;
    virtual const char *get_name() = 0;
    virtual GUID get_guid() = 0;
    virtual GUID get_parent_guid() = 0;
    virtual double get_sort_priority() = 0;
    virtual service_ptr instantiate() = 0;
};
struct ui_control {
    static FakeServicePtr<ui_control> get() { return std::make_shared<ui_control>(); }
    void show_preferences(const GUID &page) {
        fake_host::state().log.push_back(std::string("preferences ") + pfc::print_guid(page).c_str());
    }
};
namespace fake_host {
struct Wrapped : service_base {
    id object;
    explicit Wrapped(id o) : object(o) {}
};
}  // namespace fake_host
namespace fb2k {
inline service_ptr wrapNSObject(id object) { return service_ptr(std::make_shared<fake_host::Wrapped>(object)); }
}  // namespace fb2k
