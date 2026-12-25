# The shared C++ core: core/common and one folder per component. See docs/cpp-core/PLAN.md, section 2.
#
#   cmake -S core -B build/core-mac -G Ninja
#   cmake -S core -B build/core-win -G Ninja --toolchain cmake/win-x64-clang-cl.cmake
#   cmake --build <tree> && ctest --test-dir <tree> --output-on-failure
#
# Every folder here that has a CMakeLists.txt is built. One without may hold services.txt and nothing else.
# A component's is one line:
#
#   jl_component(<folder name> [LIBS jl_sqlite jl_gzip] [ALONE <name>Tests...])
#
# Folders are flat. *.cpp in a component's folder is its core, fb2k/ its SDK layer, third_party/ the code it brings
# along, tests/ its tests, fb2k/tests/ those that link the SDK, on Windows only: fb2k/tests/FakeHost.h of core/fb2k stands in
# for foobar2000. ALONE names tests that ctest runs while no other test of the same ctest runs, as they measure time.
# shared/core_sources.rb and shared/scripts/core_tests.sh follow the same rules.

cmake_minimum_required(VERSION 3.24)
set(CMAKE_OSX_DEPLOYMENT_TARGET 12.0 CACHE STRING "Oldest macOS, as in the components")
if(NOT CMAKE_BUILD_TYPE)
  # Before project(), which would choose Debug for Windows.
  set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()
project(jl_core LANGUAGES C CXX)
if(APPLE)
  enable_language(OBJCXX)
endif()

foreach(l CXX OBJCXX)
  set(CMAKE_${l}_STANDARD 20)
  set(CMAKE_${l}_STANDARD_REQUIRED ON)
  set(CMAKE_${l}_EXTENSIONS OFF)
endforeach()
set(CMAKE_CXX_SCAN_FOR_MODULES OFF)

# assert stays on: no Mac component defines NDEBUG either.
foreach(l C CXX OBJCXX)
  foreach(c RELEASE RELWITHDEBINFO MINSIZEREL)
    string(REGEX REPLACE "[-/]DNDEBUG" "" CMAKE_${l}_FLAGS_${c} "${CMAKE_${l}_FLAGS_${c}}")
  endforeach()
endforeach()

set(JL_CORE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")

if(WIN32)
  if(PROJECT_IS_TOP_LEVEL)
    # Tests bring Microsoft's C and C++ runtime along: under Wine the DLLs are Wine's own versions.
    set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded)
  endif()
  if(NOT TARGET fb2k_sdk)
    include("${JL_CORE_DIR}/../cmake/fb2k_sdk.cmake")
  endif()
endif()

add_library(jl_options INTERFACE)
if(MSVC)
  target_compile_options(jl_options INTERFACE /W4 /WX /utf-8 /fp:precise /permissive- /Zc:__cplusplus)
  target_compile_definitions(jl_options INTERFACE NOMINMAX WIN32_LEAN_AND_MEAN UNICODE _UNICODE)
else()
  target_compile_options(jl_options INTERFACE -Wall -Wextra -Werror)
endif()
# Error{ErrorKind::Cancelled} and the like leave members out on purpose; they are value-initialized.
target_compile_options(jl_options INTERFACE -Wno-missing-field-initializers)

# jl_library(<target> [LIBS <target>...]): the .cpp files of the current folder. Without any, headers alone.
# Each header is also compiled by itself, so it can't lean on what its users include.
function(jl_library target)
  cmake_parse_arguments(A "" "" "LIBS" ${ARGN})
  file(GLOB sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.cpp")
  file(GLOB headers CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.h")
  if(sources)
    add_library(${target} STATIC ${sources})
    target_link_libraries(${target} PRIVATE jl_options PUBLIC ${A_LIBS})
    target_include_directories(${target} PUBLIC "${JL_CORE_DIR}")
  else()
    add_library(${target} INTERFACE)
    target_link_libraries(${target} INTERFACE ${A_LIBS})
    target_include_directories(${target} INTERFACE "${JL_CORE_DIR}")
  endif()
  if(headers)
    set(checks "")
    foreach(h ${headers})
      file(RELATIVE_PATH name "${JL_CORE_DIR}" "${h}")
      set(check "${CMAKE_CURRENT_BINARY_DIR}/${target}_headers/${name}.cpp")
      file(CONFIGURE OUTPUT "${check}" CONTENT "#include \"${name}\"\n" @ONLY)
      list(APPEND checks "${check}")
    endforeach()
    add_library(${target}_headers OBJECT ${checks})
    target_link_libraries(${target}_headers PRIVATE jl_options ${target})
  endif()
endfunction()

set(JL_FIXTURES_PREFIX "")
if(WIN32 AND NOT CMAKE_HOST_WIN32)
  set(JL_FIXTURES_PREFIX "Z:")
endif()

function(_jl_alone prefix)
  foreach(name ${ARGN})
    if(NOT TEST ${prefix}_${name})
      message(FATAL_ERROR "ALONE ${name}: ${CMAKE_CURRENT_SOURCE_DIR} has no such test")
    endif()
    set_tests_properties(${prefix}_${name} PROPERTIES RUN_SERIAL TRUE)
  endforeach()
endfunction()

# jl_tests(<target> [ALONE <name>Tests...]): each tests/*Tests.cpp is a program, on the Mac each tests/*Tests.mm too.
function(jl_tests target)
  cmake_parse_arguments(A "" "" "ALONE" ${ARGN})
  file(GLOB tests CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/*Tests.cpp")
  if(APPLE)
    file(GLOB mac CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/*Tests.mm")
    list(APPEND tests ${mac})
  endif()
  set(fixtures "${JL_FIXTURES_PREFIX}${CMAKE_CURRENT_SOURCE_DIR}/tests/fixtures")
  foreach(t ${tests})
    get_filename_component(name "${t}" NAME_WE)
    set(program ${target}_${name})
    add_executable(${program} "${t}")
    target_link_libraries(${program} PRIVATE jl_options ${target})
    target_compile_definitions(${program} PRIVATE "JL_FIXTURES=\"${fixtures}\"")
    if(t MATCHES "\\.mm$")
      target_compile_options(${program} PRIVATE -fobjc-arc)
      target_link_libraries(${program} PRIVATE "-framework Foundation")
    endif()
    add_test(NAME ${program} COMMAND ${program})
    set_tests_properties(${program} PROPERTIES TIMEOUT 7200)
  endforeach()
  _jl_alone(${target} ${A_ALONE})
endfunction()

# jl_sdk_tests(<target> TESTS <file>... [SOURCES <file>...]): programs that link the SDK, with core/common, core/fb2k and
# these sources. The SDK's libraries, if they were made beforehand, use the runtime of the components, which is a DLL.
# The other tests use the static one, so these compile all they need by themselves.
function(jl_sdk_tests target)
  cmake_parse_arguments(A "" "" "TESTS;SOURCES" ${ARGN})
  if(NOT A_TESTS)
    return()
  endif()
  file(GLOB shared CONFIGURE_DEPENDS "${JL_CORE_DIR}/common/*.cpp" "${JL_CORE_DIR}/fb2k/*.cpp")
  add_library(${target}_with_sdk OBJECT ${shared} ${A_SOURCES})   # the objects, as a linker leaves out service factories of a library
  target_include_directories(${target}_with_sdk PUBLIC "${JL_CORE_DIR}")
  target_link_libraries(${target}_with_sdk PRIVATE jl_options PUBLIC fb2k_all delayimp bcrypt)
  set(programs "")
  foreach(t ${A_TESTS})
    get_filename_component(name "${t}" NAME_WE)
    add_executable(${target}_${name} "${t}")
    target_link_libraries(${target}_${name} PRIVATE jl_options ${target}_with_sdk)
    target_link_options(${target}_${name} PRIVATE /delayload:shared.dll)   # comes with foobar2000, and no test needs it
    target_compile_definitions(${target}_${name} PRIVATE "JL_FIXTURES=\"${JL_FIXTURES_PREFIX}${CMAKE_CURRENT_SOURCE_DIR}/tests/fixtures\"")
    add_test(NAME ${target}_${name} COMMAND ${target}_${name})
    set_tests_properties(${target}_${name} PROPERTIES TIMEOUT 7200)
    list(APPEND programs ${target}_${name})
  endforeach()
  if(FB2K_SDK_LIBS)
    set_target_properties(${target}_with_sdk ${programs} PROPERTIES MSVC_RUNTIME_LIBRARY MultiThreadedDLL)
  endif()
endfunction()

function(jl_component name)
  cmake_parse_arguments(A "" "" "LIBS;ALONE" ${ARGN})
  set(target jl_${name})
  set(libs jl_common ${A_LIBS})

  if(IS_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
    file(GLOB_RECURSE vendored CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/third_party/*.cpp"
      "${CMAKE_CURRENT_SOURCE_DIR}/third_party/*.c")
    set(scope INTERFACE)
    if(vendored)
      add_library(${target}_third_party STATIC ${vendored})
      target_compile_options(${target}_third_party PRIVATE $<IF:$<BOOL:${MSVC}>,/w,-w>)
      set(scope PUBLIC)
    else()
      add_library(${target}_third_party INTERFACE)
    endif()
    target_include_directories(${target}_third_party SYSTEM ${scope} "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
    list(APPEND libs ${target}_third_party)
  endif()

  jl_library(${target} LIBS ${libs})
  jl_tests(${target} ALONE ${A_ALONE})

  # An OBJECT library: a linker leaves out objects of a static one that nothing refers to, and service factories
  # are such objects. On the Mac the component build compiles this layer.
  file(GLOB sdk_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/fb2k/*.cpp")
  if(TARGET fb2k_sdk AND sdk_sources)
    add_library(${target}_fb2k OBJECT ${sdk_sources})
    target_link_libraries(${target}_fb2k PRIVATE jl_options PUBLIC ${target} fb2k_sdk fb2k_pfc)
    if(TARGET jl_fb2k)
      target_link_libraries(${target}_fb2k PUBLIC jl_fb2k)
    endif()
    file(GLOB sdk_tests CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/fb2k/tests/*Tests.cpp")
    if(sdk_tests)
      if(A_LIBS)
        message(FATAL_ERROR "core/${name}/fb2k/tests: tests that link the SDK can't have ${A_LIBS} yet, which use another runtime")
      endif()
      file(GLOB core_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.cpp")
      if(vendored)
        set_source_files_properties(${vendored} PROPERTIES COMPILE_OPTIONS /w)
      endif()
      jl_sdk_tests(${target}_fb2k TESTS ${sdk_tests} SOURCES ${core_sources} ${sdk_sources} ${vendored})
      if(IS_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
        target_include_directories(${target}_fb2k_with_sdk SYSTEM PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
      endif()
    endif()
  endif()
endfunction()

enable_testing()
# Every program waits for one of the machine's test slots, so that several ctest don't start too many together.
# ctest's own limit would count the wait too, so test_slot.sh has the real one.
set(CMAKE_TEST_LAUNCHER "${CMAKE_COMMAND}" -E env JL_TEST_LIMIT=300 "${JL_CORE_DIR}/tools/test_slot.sh")
if(CMAKE_HOST_UNIX)
  add_test(NAME layers COMMAND "${JL_CORE_DIR}/check_layers.sh")
endif()

# Without its CMakeLists.txt a component's code and tests would be left out of every build without a word.
file(GLOB_RECURSE _files RELATIVE "${JL_CORE_DIR}" CONFIGURE_DEPENDS "${JL_CORE_DIR}/*")
foreach(_file ${_files})
  string(REGEX MATCH "^[^/]+/" _dir "${_file}")
  if(_dir AND NOT _dir MATCHES "^(tools|third_party|build)/$" AND NOT _file MATCHES "/services\\.txt$|/\\.DS_Store$"
      AND NOT EXISTS "${JL_CORE_DIR}/${_dir}CMakeLists.txt")
    message(FATAL_ERROR "core/${_file} is in no build: core/${_dir}CMakeLists.txt is missing")
  endif()
endforeach()

# The components' order doesn't matter, but they need the common targets.
set(_first common fb2k)
file(GLOB _lists RELATIVE "${JL_CORE_DIR}" CONFIGURE_DEPENDS "${JL_CORE_DIR}/*/CMakeLists.txt")
foreach(_list ${_lists})
  get_filename_component(_dir "${_list}" DIRECTORY)
  if(NOT _dir IN_LIST _first)
    list(APPEND _first ${_dir})
  endif()
endforeach()
foreach(_dir ${_first})
  if(EXISTS "${JL_CORE_DIR}/${_dir}/CMakeLists.txt")
    add_subdirectory(${_dir})
  endif()
endforeach()

# The platform's adapters, for their own tests. Not part of core: the layer check doesn't read them.
if(APPLE)
  add_subdirectory("${JL_CORE_DIR}/../shared/mac" shared_mac)
elseif(WIN32)
  add_subdirectory("${JL_CORE_DIR}/../windows/common" windows_common)
endif()
