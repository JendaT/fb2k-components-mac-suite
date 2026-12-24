# Cross-compile for Windows x64 on macOS: clang-cl and lld-link with the Microsoft
# libraries that xwin unpacks. FB2K_WIN_TOOLCHAIN is the folder that holds xwin/ and wtl/.
set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR AMD64)

if(NOT DEFINED FB2K_WIN_TOOLCHAIN)
  if(DEFINED ENV{FB2K_WIN_TOOLCHAIN})
    set(FB2K_WIN_TOOLCHAIN "$ENV{FB2K_WIN_TOOLCHAIN}")
  else()
    set(FB2K_WIN_TOOLCHAIN "$ENV{HOME}/Projects/fb2k-win-toolchain")
  endif()
endif()
set(FB2K_WIN_TOOLCHAIN "${FB2K_WIN_TOOLCHAIN}" CACHE PATH "Folder with xwin/ and wtl/")
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES FB2K_WIN_TOOLCHAIN)

set(_llvm /opt/homebrew/opt/llvm/bin)
set(CMAKE_C_COMPILER ${_llvm}/clang-cl)
set(CMAKE_CXX_COMPILER ${_llvm}/clang-cl)
set(CMAKE_RC_COMPILER ${_llvm}/llvm-rc)
set(CMAKE_AR ${_llvm}/llvm-lib)
set(CMAKE_MT ${_llvm}/llvm-mt)
set(CMAKE_LINKER /opt/homebrew/bin/lld-link)
set(CMAKE_C_COMPILER_TARGET x86_64-pc-windows-msvc)
set(CMAKE_CXX_COMPILER_TARGET x86_64-pc-windows-msvc)

set(_x ${FB2K_WIN_TOOLCHAIN}/xwin)
set(_inc "")
foreach(d crt/include sdk/include/ucrt sdk/include/um sdk/include/shared sdk/include/winrt)
  string(APPEND _inc " -imsvc \"${_x}/${d}\"")
  list(APPEND CMAKE_RC_STANDARD_INCLUDE_DIRECTORIES "${_x}/${d}")
endforeach()
string(APPEND _inc " -imsvc \"${FB2K_WIN_TOOLCHAIN}/wtl/Include\"")
list(APPEND CMAKE_RC_STANDARD_INCLUDE_DIRECTORIES "${FB2K_WIN_TOOLCHAIN}/wtl/Include")
set(CMAKE_C_FLAGS_INIT "${_inc}")
set(CMAKE_CXX_FLAGS_INIT "${_inc} /EHsc")

set(_lib "")
foreach(d crt/lib/x86_64 sdk/lib/um/x86_64 sdk/lib/ucrt/x86_64)
  string(APPEND _lib " /libpath:\"${_x}/${d}\"")
endforeach()
foreach(t EXE SHARED MODULE)
  set(CMAKE_${t}_LINKER_FLAGS_INIT "${_lib} /manifest:no")
endforeach()

# Only the release runtime is unpacked.
set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreadedDLL)
set(CMAKE_TRY_COMPILE_CONFIGURATION Release)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)

# ctest runs the programs under Wine, if it is there.
find_program(FB2K_WINE wine PATHS /opt/homebrew/bin NO_CMAKE_FIND_ROOT_PATH)
if(FB2K_WINE AND EXISTS "${FB2K_WIN_TOOLCHAIN}/wineprefix")
  set(CMAKE_CROSSCOMPILING_EMULATOR "${CMAKE_COMMAND}" -E env "WINEPREFIX=${FB2K_WIN_TOOLCHAIN}/wineprefix"
    WINEDEBUG=-all MVK_CONFIG_LOG_LEVEL=0 "${FB2K_WINE}")
endif()
