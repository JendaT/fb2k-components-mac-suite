# foo_jl_bandcamp

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Changelog](CHANGELOG.md)**

---

Streams your Bandcamp purchases in foobar2000 macOS. Add your login in Preferences > Tools > Bandcamp; the collection is cached on disk and refreshed in the background. Songs you also own locally play from the local file, the rest stream (with read-ahead, preload of the next song and covers). The albums are shared with AlbumViewVanced and ShellVanced.

## Building

```bash
./Scripts/build.sh --regenerate
./Scripts/run_tests.sh
```

## License

MIT
