# The Mac adapters as a library, for their own tests and for core tests that need a real system. The components don't
# use it: shared/core_sources.rb adds the same files to their Xcode projects.
file(GLOB sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.cpp" "${CMAKE_CURRENT_SOURCE_DIR}/*.mm")
list(FILTER sources EXCLUDE REGEX "/MacServices\\.mm$")            # needs the SDK, which isn't in this build
add_library(jl_mac STATIC ${sources})
target_compile_options(jl_mac PRIVATE $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)
target_compile_definitions(jl_mac PUBLIC JL_OBJC_PREFIX=jl_mac)
target_include_directories(jl_mac PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(jl_mac PRIVATE jl_options PUBLIC jl_common "-framework AppKit")
jl_tests(jl_mac)
