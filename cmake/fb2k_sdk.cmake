# The foobar2000 SDK's static libraries for Windows, as its .vcxproj files list them.
set(FB2K_SDK_PATH "${CMAKE_CURRENT_LIST_DIR}/../SDK-2026-10-01" CACHE PATH "foobar2000 SDK")
get_filename_component(_sdk "${FB2K_SDK_PATH}" REALPATH)

function(_fb2k_sdk_lib name dir)
  cmake_parse_arguments(A "" "" "EXCLUDE" ${ARGN})
  file(GLOB src "${_sdk}/${dir}/*.cpp")
  foreach(x ${A_EXCLUDE})
    list(REMOVE_ITEM src "${_sdk}/${dir}/${x}")
  endforeach()
  add_library(${name} STATIC EXCLUDE_FROM_ALL ${src})
  target_include_directories(${name} SYSTEM PUBLIC "${_sdk}" "${_sdk}/foobar2000")
  target_compile_definitions(${name} PUBLIC UNICODE _UNICODE)
  target_compile_features(${name} PUBLIC cxx_std_20)
  target_compile_options(${name} PRIVATE /w /Zc:__cplusplus)
endfunction()

_fb2k_sdk_lib(fb2k_pfc pfc EXCLUDE nix-objects.cpp synchro_nix.cpp)
_fb2k_sdk_lib(fb2k_sdk foobar2000/SDK)
_fb2k_sdk_lib(fb2k_helpers foobar2000/helpers EXCLUDE cfg_var_import.cpp)
_fb2k_sdk_lib(fb2k_client foobar2000/foobar2000_component_client)
_fb2k_sdk_lib(fb2k_ppui libPPUI)

add_library(fb2k_all INTERFACE)
target_link_libraries(fb2k_all INTERFACE fb2k_client fb2k_helpers fb2k_sdk fb2k_ppui fb2k_pfc
  "${_sdk}/foobar2000/shared/shared-x64.lib")
