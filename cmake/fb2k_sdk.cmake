# The foobar2000 SDK's static libraries for Windows, as its .vcxproj files list them.
# cmake/build_sdk_libs.sh builds them once per SDK, into fb2k-sdk-libs/<name of the SDK's folder> in the toolchain
# folder. FB2K_SDK_LIBS names another folder with them. Without either they are built here.
set(FB2K_SDK_PATH "${CMAKE_CURRENT_LIST_DIR}/../SDK-2026-10-01" CACHE PATH "foobar2000 SDK")
get_filename_component(_sdk "${FB2K_SDK_PATH}" REALPATH)

get_filename_component(_sdk_name "${_sdk}" NAME)

# Not a cache entry: a tree that gets another SDK has to look again.
if(NOT DEFINED FB2K_SDK_LIBS AND EXISTS "${FB2K_WIN_TOOLCHAIN}/fb2k-sdk-libs/${_sdk_name}/fb2k_sdk.lib")
  set(FB2K_SDK_LIBS "${FB2K_WIN_TOOLCHAIN}/fb2k-sdk-libs/${_sdk_name}")
endif()

function(_fb2k_sdk_lib name dir)
  cmake_parse_arguments(A "" "" "EXCLUDE" ${ARGN})
  if(FB2K_SDK_LIBS)
    if(NOT EXISTS "${FB2K_SDK_LIBS}/${name}.lib")
      message(FATAL_ERROR "${FB2K_SDK_LIBS}/${name}.lib is missing: run cmake/build_sdk_libs.sh")
    endif()
    add_library(${name} STATIC IMPORTED GLOBAL)
    set_target_properties(${name} PROPERTIES IMPORTED_LOCATION "${FB2K_SDK_LIBS}/${name}.lib")
    target_include_directories(${name} SYSTEM INTERFACE "${_sdk}" "${_sdk}/foobar2000")
    target_compile_definitions(${name} INTERFACE UNICODE _UNICODE)
    target_compile_features(${name} INTERFACE cxx_std_20)
    return()
  endif()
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
