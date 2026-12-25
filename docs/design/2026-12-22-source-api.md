# Search source API v1: writing a provider

**Created**: 2026-12-22
**Status**: v1 frozen (unified search, step U3-3), on main since 2026-12-22.
**Headers**: `shared/jl_source_api.h` (the API), `shared/jl_source_contract.h` (checks a provider in unit tests, no SDK)
**Design**: `docs/design/2026-11-17-unified-search.md` (on `dev/simplaylist` until 2.1 is merged)

A component that registers a `jl_source_provider` gets its own lines, counts and rows in SimPlaylist's search element.
The header holds the rules. This page says what the host does with what you send, as built in SimPlaylist 2.1.

## What is frozen

- **Never changes:** the four interface GUIDs, the three structs, the methods and their order, every enum and flag value.
  `static_assert`s in the header hold the structs' sizes.
- **May grow:** enums and flag sets, at the end only. The header says how to read a value you don't know:
  an unknown status is a failure, never a success.
- **Anything more** is a `jl_source_provider_v2` with its own GUID. A v1 provider keeps working.
- Comments may still be made clearer.

Take the headers from main only. A provider ships in a release only after SimPlaylist 2.1.

## What the host does

| Moment | Calls |
|---|---|
| First search session | `get_name`, `get_guid`, `get_capabilities`, `get_kinds` and both deadlines, once for the process |
| Each keystroke | `get_state` and `debounce_ms`; a running search and a running resolve are cancelled; `search()` once the debounce has passed |
| Any source not ready | `get_state` and `debounce_ms` of every source about once a second, while there is text |
| Return | `search()` with `jl_query_enter` on every ready source that hasn't started yet: Enter-only ones, and ones still in their debounce |
| Return, on the marked source only | then `resolve()` with one `jl_kind_query` ref, its `id` the text. Skipped when its search found nothing, the Browser still holds the result, or the source isn't ready or lacks `jl_cap_resolve` |
| Any verb on a row | `natural_context` for its kind |
| Return or Show on a track, or a mix with a location | `resolve()` with all the rows held of that kind (10 at most); Return with that row alone when the context is single |
| Queue on one of those; any verb on an album, artist, playlist, or a mix without a location | `resolve()` with that row alone |
| Its line's button | `open_settings()`, with `jl_cap_settings` only |

- Rows that all came with handles need no `resolve()`.
- **One resolve at a time:** the next one cancels the one before.
- **A method that throws** hides the source until foobar2000 restarts.
- **Order:** Local first, then by name.

## What the user sees

| You send | The line or row |
|---|---|
| A total of 1,204 tracks | "1,204 tracks", "Show all (1,204)" |
| `jl_total_unknown`, 10 rows | "10+ tracks" |
| `jl_total_unknown`, 3 rows | "3 tracks" |
| `jl_source_ok`, no rows | "no matches" |
| Rows with a total of 0 | "no matches" over those rows: don't |
| A state other than ready | your `reason`, or the host's words for the state when it is empty |
| `jl_source_failed` or `jl_source_query_error` | your message, or "couldn't search" |
| A search ended `jl_source_signed_out`, `_offline`, `_rate_limited` or `_timeout` | the host's own words; your message isn't shown |
| A resolve that failed | your message, or the host's |

- Mixes are drawn under Tracks. **Playlists are counted, not drawn.**
- **"Show all" needs `jl_kind_track`:** a source with mixes alone has no such row. Return still shows its results.
- Text in foobar2000's query syntax (also a plain AND, OR or NOT in capitals) goes only to sources with
  `jl_cap_query_syntax`.
- `artwork`, `isrc` and the explicit and unavailable flags are kept for later: SimPlaylist 2.1 shows none of them.
- Mixes can't be dragged from the results yet; tracks can.
- Instant search fills the Browser from Local only.
- Without `jl_cap_resolve`, Return shows nothing from the source, and its tracks don't play unless they have handles.

## Rules that are easy to miss

1. **End with your last page.** A search that ends later makes its own rows jump up in front of the user.
2. **A total is exact or unknown.** There is no "at least N" in v1. TIDAL's search gives a total for each kind, and
   Cloud Streamer's gives none, so neither needs one. A capability bit can be added later; an older SimPlaylist would
   then show the number as exact.
3. **"Show all" means all.** `search()` is asked for 10 rows; `resolve()` of the text gives the whole result, up to your
   own cap (TIDAL's is 300). Don't report the cap in the message: a message on a success means tracks were left out, so
   the host asks for the whole result again at the next Return.
4. **A search may not be followed by `resolve()`.** Return on Local also starts an Enter-only source. Always finish it.
5. **Return after a failed search is the retry.** `resolve()` then searches again; don't hand back the failure.

## For the two adopters

- **Values:** `ts_*` (TIDAL) and `cs_*` (Cloud Streamer) were copied from the draft. The numbers haven't changed: replace
  them with the header's enums.
- **`get_kinds()`** must not include `jl_kind_query`. Cloud Streamer's `identityFor` sets it today; the host ignores the bit.
- **SoundCloud** can say needs_setup, so it needs `jl_cap_settings`: its Set Up button calls `open_settings()`.
- **SoundCloud's joined search** must fetch more than the 10 rows asked for (`providerMaxResults` takes the limit today),
  then deliver 10.
- **Mixcloud** sends mixes with a location, so they play alone (`natural_context` single). It declares mixes alone, so it
  gets no "Show all" row.
- **TIDAL's total is -1** where a kind is absent: send `jl_total_unknown`.
- **`badge_note`** sits between `badge` and `artwork`. Cloud Streamer's row has no such field: send "".

## Proof before release

- `jl_source_contract::violations()` is empty for a search, a cancel, an error, a resolve and a quit.
- Signed out, the provider makes no request.
- In the app: type, Return, Show all, cancel by typing on, quit during a search.
