jl_component(plorg)
target_link_libraries(jl_plorg PUBLIC jl_sqlite)
# The tests with the SDK may use another runtime than jl_sqlite, so SQLite is compiled for them again.
if(TARGET jl_plorg_fb2k_with_sdk)
  set(_sqlite "${JL_CORE_DIR}/third_party/sqlite")
  target_sources(jl_plorg_fb2k_with_sdk PRIVATE "${JL_CORE_DIR}/common/sqlite/Database.cpp" "${_sqlite}/sqlite3.c")
  target_include_directories(jl_plorg_fb2k_with_sdk SYSTEM PRIVATE "${_sqlite}")
  set_source_files_properties("${_sqlite}/sqlite3.c" PROPERTIES COMPILE_OPTIONS /w
    COMPILE_DEFINITIONS "SQLITE_THREADSAFE=2;SQLITE_DEFAULT_MEMSTATUS=0;SQLITE_OMIT_LOAD_EXTENSION")
endif()
