# What all components share of the SDK layer. The SDK is a target only on Windows; on the Mac the component builds
# compile these files, through shared/core_sources.rb.
if(TARGET fb2k_sdk)
  jl_library(jl_fb2k LIBS jl_common fb2k_sdk fb2k_pfc)

  # The SDK's libraries, if they were made beforehand, use the runtime of the components, which is a DLL. The other tests
  # use the static one, so this one compiles all it needs by itself.
  file(GLOB common CONFIGURE_DEPENDS "${JL_CORE_DIR}/common/*.cpp")
  file(GLOB tests CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/*Tests.cpp")
  foreach(t ${tests})
    get_filename_component(name "${t}" NAME_WE)
    add_executable(jl_fb2k_${name} "${t}" SdkServices.cpp ${common})
    target_include_directories(jl_fb2k_${name} PRIVATE "${JL_CORE_DIR}")
    target_link_libraries(jl_fb2k_${name} PRIVATE jl_options fb2k_all delayimp bcrypt)
    target_link_options(jl_fb2k_${name} PRIVATE /delayload:shared.dll)   # comes with foobar2000, and no test needs it
    if(FB2K_SDK_LIBS)
      set_target_properties(jl_fb2k_${name} PROPERTIES MSVC_RUNTIME_LIBRARY MultiThreadedDLL)
    endif()
    add_test(NAME jl_fb2k_${name} COMMAND jl_fb2k_${name})
  endforeach()
endif()
