# What all components share of the SDK layer. The SDK is a target only on Windows; on the Mac the component builds
# compile these files, through shared/core_sources.rb.
if(TARGET fb2k_sdk)
  jl_library(jl_fb2k LIBS jl_common fb2k_sdk fb2k_pfc)
  file(GLOB tests CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/*Tests.cpp")
  jl_sdk_tests(jl_fb2k TESTS ${tests})
endif()
