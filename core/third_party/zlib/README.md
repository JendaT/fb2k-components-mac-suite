# zlib 1.4

The sources that compress and decompress in memory, unedited, with their headers. The rest of the archive (gz files,
`compress.c`, `uncompr.c`, `infback.c`, build files, contrib) is left out. `gzguts.h` is here because `zutil.c` includes it.

- Address: https://zlib.net/zlib-1.4.tar.gz
- SHA-256 of the archive, as published on https://zlib.net:
  `02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584`
- Licence: zlib, see `LICENSE`

Only the Windows build compiles it. The Mac uses the system's `libz`.
