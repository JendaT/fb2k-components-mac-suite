# The Windows adapters, with tests that also run under Wine.
file(GLOB sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.cpp")
add_library(jl_win STATIC ${sources})
target_include_directories(jl_win PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(jl_win PRIVATE jl_options PUBLIC jl_common user32 advapi32 shell32 crypt32 winhttp)
jl_tests(jl_win)
target_link_libraries(jl_win_WinHttpTests PRIVATE ws2_32)
