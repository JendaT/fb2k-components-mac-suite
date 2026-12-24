# SQLite 3.55.0

`sqlite3.c` and `sqlite3.h` from the amalgamation, unedited. The archive's `shell.c` and `sqlite3ext.h` are left out.

- Address: https://sqlite.org/2026/sqlite-amalgamation-3550000.zip
- SHA3-256 of the archive, as published on https://sqlite.org/download.html:
  `d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214`
- Licence: public domain, https://sqlite.org/copyright.html

Only the Windows build compiles it, with the options in `core/common/sqlite/CMakeLists.txt`. The Mac uses the
system's `libsqlite3`.
