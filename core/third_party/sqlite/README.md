# SQLite 3.55.0

`sqlite3.c` and `sqlite3.h` from the amalgamation, unedited. The archive's `shell.c` and `sqlite3ext.h` are left out.

- Address: https://sqlite.org/2026/sqlite-amalgamation-3550000.zip
- SHA3-256 of the archive, as published on https://sqlite.org/download.html:
  `d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214`
- Licence: public domain, https://sqlite.org/copyright.html

Only the Windows build compiles it, with the options in `core/common/sqlite/CMakeLists.txt`. The Mac uses the
system's `libsqlite3`.

The Mac's library has more in it, so SQL that passes there can fail on Windows. This build has no FTS3, FTS4 or FTS5
and no math functions such as `sqrt`, and a value may have 1,000,000,000 bytes at most. If a component needs one of
them, add its option in `core/common/sqlite/CMakeLists.txt`.
