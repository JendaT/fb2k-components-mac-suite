jl_library(jl_sqlite LIBS jl_common)
if(APPLE)
  target_link_libraries(jl_sqlite INTERFACE sqlite3)
else()
  set(_sqlite "${JL_CORE_DIR}/third_party/sqlite")
  add_library(jl_sqlite3 STATIC "${_sqlite}/sqlite3.c")
  target_include_directories(jl_sqlite3 SYSTEM INTERFACE "${_sqlite}")
  target_compile_options(jl_sqlite3 PRIVATE $<IF:$<BOOL:${MSVC}>,/w,-w>)
  # As the Mac's library has them. 2: connections may be on any thread, but each on one at a time.
  target_compile_definitions(jl_sqlite3 PRIVATE SQLITE_THREADSAFE=2 SQLITE_DEFAULT_MEMSTATUS=0
    SQLITE_ENABLE_API_ARMOR SQLITE_OMIT_LOAD_EXTENSION)
  target_link_libraries(jl_sqlite PRIVATE jl_sqlite3)
endif()
jl_tests(jl_sqlite)
