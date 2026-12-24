# The SDK's libraries alone, for cmake/build_sdk_libs.sh.
cmake_minimum_required(VERSION 3.24)
project(fb2k_sdk_libs LANGUAGES C CXX)
set(CMAKE_CXX_SCAN_FOR_MODULES OFF)
set(FB2K_SDK_LIBS "" CACHE PATH "" FORCE)
include("${CMAKE_CURRENT_LIST_DIR}/../fb2k_sdk.cmake")
add_custom_target(sdk_libs ALL DEPENDS fb2k_pfc fb2k_sdk fb2k_helpers fb2k_client fb2k_ppui)
