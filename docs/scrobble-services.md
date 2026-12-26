# Scrobbling services

How `foo_jl_scrobble` talks to each service, and what differs from their documentation.

## Structure

- `ScrobbleService` hands every play to all `ScrobbleAccount`s. The stats widget uses the Last.fm account only.
- `ScrobbleAccount`: connection, credentials, on/off, status text. The list of services is `kServices` in `ScrobbleAccount.mm`.
- `ScrobbleSubmitter`: queue, retries and backoff of one account. SDK-free, tested in `Tests/ScrobbleSubmitterTests.mm`.
- `ScrobbleBackend`: one request and what its reply means. `LastFmBackend`, and `TokenBackends.mm` for the others.
- Queues are in `~/Library/foobar2000-v2/`: `scrobble_cache.plist` for Last.fm, `scrobble_queue_<id>.plist` for the others. Secrets are only in the Keychain.

A misread success resends a play forever; a misread failure loses it. So a 2xx status counts as success only with the expected JSON.

## ListenBrainz protocol

| Server | Batch | Notes |
|--------|-------|-------|
| ListenBrainz | 50 | `validate-token` can answer 200 with an HTML bot check, so the token may stay unverified until the first scrobble. |
| Rocksky | 1 | Reads only `payload[0]`, and only `listen_type: single`. Skips a track repeated within 30 seconds but answers `ok`, so plays are sent 31 seconds apart. |
| Maloja | 1 | 409 for a known start time. Accepts an exact repeat and ignores it. |
| Koito | 50 | Unknown paths answer 200 with the web page, so a wrong address looks like success without the JSON check. |

A 401 doesn't always mean a bad token: Rocksky answers it during its own outages, ListenBrainz for a paused account. `validate-token` decides whether to sign out, and only after five minutes of rejections: Koito answers 401 there too while its database is away.

Send `additional_info.duration` in seconds. Maloja ignores `duration_ms`, and ListenBrainz rejects a listen with both.

## GNU FM (Libre.fm)

- Any 32-character API key works, so the Last.fm key is never sent there.
- libre.fm rate-limits (HTTP 429, "error code: 1015") after a few quick requests, hence the slow limiter and the 10-second approval polling.
- Errors come as `{"error": 9, "message": ...}` or `{"error": {"code": "16", "#text": ...}}`.

## teal.fm

- A play is an `fm.teal.feed.play` record in the user's own AT Protocol repository. The schema isn't declared final.
- Sign in with the DID, not the handle: the handle can change.
- The record key comes from start time, artist and title, so `putRecord` for the same play is idempotent.
- No Now Playing: each update would be a public write.

## Pleroma

- `POST /api/v1/pleroma/scrobble` takes no play time, so plays queued for more than 10 minutes are dropped.
- The server can't recognise a repeat, so a play is not resent after a timeout. Quitting during a request can still post it twice.

## Plain http

foobar2000 has no App Transport Security exception. Measured with the same Info.plist setting: `http://` works for localhost, private IPv4 and IPv6 addresses, bare host names and `.local`. Everything else fails with -1022, including Tailscale's 100.64/10. `ScrobbleServerIsInsecure` follows the same rule.
