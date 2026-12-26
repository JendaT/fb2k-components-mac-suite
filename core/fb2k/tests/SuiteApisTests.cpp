#include "../../../shared/jl_beatgrid_api.h"
#include "../../../shared/jl_decorator_api.h"
#include "../../../shared/jl_source_api.h"
#include "../../../shared/jl_tidal_api.h"
#include "common/tests/Check.h"
#include "fb2k/tests/FakeHost.h"
#include <type_traits>
// The services components give each other also compile on Windows, and keep their GUIDs.
static_assert(std::is_same_v<::jl_grid_section, jl::jl_grid_section> && std::is_same_v<::jl_icon_id, jl::jl_icon_id>);

TEST(guids) {
    CHECK_EQ(std::string(pfc::print_guid(jl_beatgrid::class_guid).get_ptr()), "1B84E3AD-93C9-47DE-8A71-8583CDD3DD1B");
    CHECK_EQ(std::string(pfc::print_guid(jl_beatgrid_notify::class_guid).get_ptr()), "B8EA142D-CC4A-4CC7-9C3B-840E6C15197D");
    CHECK_EQ(std::string(pfc::print_guid(jl_tidal_lookup::class_guid).get_ptr()), "8BEF8639-95F0-46DA-8E87-FBF177FEA7B9");
    CHECK_EQ(std::string(pfc::print_guid(jl_tidal_lookup_notify::class_guid).get_ptr()), "5E4DEFE0-ACC3-4692-ADE1-628DED7125FE");
    CHECK_EQ(std::string(pfc::print_guid(jl_row_decorator_provider::class_guid).get_ptr()), "26655126-2913-4846-96C6-30AEE51ACB2B");
    CHECK_EQ(std::string(pfc::print_guid(jl_source_task::class_guid).get_ptr()), "E4A3EE36-EAB6-40E6-87C6-A1D57DB1ADC3");
    CHECK_EQ(std::string(pfc::print_guid(jl_search_sink::class_guid).get_ptr()), "6DDFFC6C-221C-4EAB-9BA3-FDD05DC1CB36");
    CHECK_EQ(std::string(pfc::print_guid(jl_resolve_notify::class_guid).get_ptr()), "D8C6DC2E-B4B8-4B69-8C1E-A29B14BAC30E");
    CHECK_EQ(std::string(pfc::print_guid(jl_source_provider::class_guid).get_ptr()), "B6E66EAA-FCB1-4F35-A213-AA11EF80FA2A");
}

TEST(noneInstalled) {
    host();
    jl_beatgrid::ptr grids;
    CHECK(!fb2k::std_api_try_get(grids));
}
