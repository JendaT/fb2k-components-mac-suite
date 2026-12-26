# Streams capped at AAC 320 for the device-code client

**Date:** 2026-11-19. **Host:** foobar2000 v2 preview, component 0.4.1 plus the downloads work.
**Method:** a temporary self-test inside the component (not committed). It called playbackinfo directly at each tier, with no fallback cascade, using the stored session. Only tiers, codecs and manifest shape were logged, never URLs.

## Finding

- **Every request returns HIGH.** Four tracks from two albums were asked for at HI_RES_LOSSLESS, LOSSLESS and HIGH. Each answer was `audioQuality=HIGH`, a BTS manifest, `codecs=mp4a.40.2` and `encryptionType=NONE`.
  - `/v1/tracks/<id>/playbackinfopostpaywall` (what the component uses) and `/v1/tracks/<id>/playbackinfo` answer the same.
  - TIDAL returns no error. The answer is quietly downgraded, so the resolver's fallback cascade never runs.
- **The account isn't the cap.** `GET /v1/users/<id>/subscription` gives `type=PREMIUM`, `status=ACTIVE`, `highestSoundQuality=HI_RES`.
- **The client is.** `GET /v1/sessions` names the client `Android Automotive HiRes`; that is the device-code client id in `core/tidal/TidalConstants.h`, with `authorizedForOffline=0`.
- **Community reports agree.** TIDAL now caps device-code sign-ins below lossless. Lossless and hi-res come through the browser-based PKCE sign-in (python-tidal `login_pkce`, the Android app's client), and a refresh must use the same client.
  - https://dnim.dev/blog/tidal-24bit-pkce
  - https://github.com/fezzik-the-giant/riptide/issues/94
  - https://github.com/cstaelen/tidarr/pull/877

## Consequences

- **Playback and downloads are AAC 320.** The 0.4.x feature list ("up to 24-bit/192 kHz FLAC") doesn't hold with this sign-in.
- **Downloads are all `.m4a`.** ffmpeg's mp4 muxer drops `TIDAL_TRACK_ID` (and `isrc`). So no download is protected from a later Pull Update in a synced playlist; the protection only works for FLAC.
- **The backlog item "Verify quality fallback (96kbps issue)"** is explained at the API level for HIGH. Not checked: whether some path lands on LOW (96 kbps).

## Fix options

1. **PKCE sign-in.** Browser login with the PKCE client, paste back the redirect URL, refresh with the same client. This is an auth change: a second sign-in path, migration of the stored session, and the client id/secret pair stays accepted risk.
2. **Tag .m4a files through foobar2000.** After a file is final, write `TIDAL_TRACK_ID` with foobar2000's own tag writer (MP4 freeform atom), so AAC downloads are protected too. This is independent of option 1.

## Status

- **Option 1 built 2026-11-19** (browser sign-in, `core/tidal/PKCEAuth`, `core/tidal/AuthFlow`, `TidalAuthService`). The session's client kind is stored with the refresh token and picks the refresh client. Whether TIDAL then serves LOSSLESS and HI_RES_LOSSLESS needs the live check after a real sign-in.
- **Option 2 built 2026-11-19** (`TidalLibrarySaver`). After an `.m4a` is final, `metadb_io_v2::update_info_async` with a `file_info_filter` sets `TIDAL_TRACK_ID` and `ISRC`; the worker waits for it (30 s cap) before the row swap. Not yet checked in the app.
