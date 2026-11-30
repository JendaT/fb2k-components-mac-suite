# Last.fm API Overview

This document provides a complete overview of the Last.fm API methods used by the scrobbler plugin, rate limiting strategy, and coordination between features.

## API Endpoints

| Endpoint | Base URL |
|----------|----------|
| Main API | `https://ws.audioscrobbler.com/2.0/` |
| Auth (web) | `https://www.last.fm/api/auth/` |

## Authentication

All requests require `api_key`. Authenticated endpoints additionally require:
- `sk` (session key)
- `api_sig` (MD5 signature)

### Signature Calculation

```
1. Collect all params except "format" and "callback"
2. Sort params alphabetically by key
3. Concatenate: key1value1key2value2...
4. Append API secret
5. MD5 hash the result
```

## API Methods

### auth.getToken

Request a new authentication token for the auth flow.

| Property | Value |
|----------|-------|
| HTTP Method | POST (signed) |
| Auth Required | Signature only (no session) |
| Rate Limit Impact | Low (one-time per auth) |

**Response:**
```json
{
  "token": "abc123..."
}
```

**Used by:** Authentication flow (one-time per login)

---

### auth.getSession

Exchange approved token for a session key.

| Property | Value |
|----------|-------|
| HTTP Method | POST (signed) |
| Auth Required | Signature only |
| Rate Limit Impact | Low (one-time per auth) |

**Response:**
```json
{
  "session": {
    "name": "username",
    "key": "session_key...",
    "subscriber": 0
  }
}
```

**Used by:** Authentication flow (one-time per login)

---

### user.getInfo

Get user profile information including avatar image.

| Property | Value |
|----------|-------|
| HTTP Method | POST (signed) |
| Auth Required | Session key |
| Rate Limit Impact | Low |

**Response structure:**
```json
{
  "user": {
    "name": "username",
    "image": [
      {"#text": "url", "size": "small"},
      {"#text": "url", "size": "medium"},
      {"#text": "url", "size": "large"},
      {"#text": "url", "size": "extralarge"}
    ],
    "playcount": "12345",
    "registered": {"unixtime": "1234567890"}
  }
}
```

**Used by:**
- Session validation on app launch
- Fetching profile image for widget display

**Request frequency:** Once at app launch, once per authentication

---

### track.updateNowPlaying

Send "Now Playing" notification for currently playing track.

| Property | Value |
|----------|-------|
| HTTP Method | POST (signed) |
| Auth Required | Session key |
| Rate Limit Impact | Medium |

**Parameters:**
| Param | Required | Description |
|-------|----------|-------------|
| artist | Yes | Artist name |
| track | Yes | Track title |
| album | No | Album name |
| albumArtist | No | Album artist (if different) |
| duration | No | Track length in seconds |
| trackNumber | No | Track position on album |

**Response:**
```json
{
  "nowplaying": {
    "artist": {"#text": "Artist"},
    "track": {"#text": "Track"}
  }
}
```

**Used by:** Now Playing updates during playback

**Request frequency:** Once per track start (typically every 3-5 minutes during active listening)

---

### track.scrobble

Submit played tracks to user's library.

| Property | Value |
|----------|-------|
| HTTP Method | POST (signed) |
| Auth Required | Session key |
| Rate Limit Impact | Medium-High |
| Batch Limit | 50 tracks per request |

**Parameters (per track, indexed):**
| Param | Required | Description |
|-------|----------|-------------|
| artist[i] | Yes | Artist name |
| track[i] | Yes | Track title |
| timestamp[i] | Yes | Unix timestamp when played |
| album[i] | No | Album name |
| albumArtist[i] | No | Album artist |
| duration[i] | No | Track length in seconds |
| trackNumber[i] | No | Track position |

**Response:**
```json
{
  "scrobbles": {
    "@attr": {
      "accepted": 2,
      "ignored": 0
    },
    "scrobble": [...]
  }
}
```

**Used by:** Scrobble queue processor

**Request frequency:** On demand when queue has items (batched, max 50 per request)

---

### user.getTopAlbums

Fetch user's top albums for a time period.

| Property | Value |
|----------|-------|
| HTTP Method | GET (unsigned) |
| Auth Required | No (public data) |
| Rate Limit Impact | Low |

**Parameters:**
| Param | Required | Description |
|-------|----------|-------------|
| user | Yes | Username |
| period | No | 7day, 1month, 3month, 6month, 12month, overall |
| limit | No | Max albums to return (max 50) |

**Response structure:**
```json
{
  "topalbums": {
    "@attr": {"user": "...", "totalPages": "..."},
    "album": [
      {
        "name": "Album Name",
        "playcount": "123",
        "artist": {"name": "Artist"},
        "image": [...]
      }
    ]
  }
}
```

**Used by:** Statistics display (planned)

**Request frequency:** On-demand, cached

---

### user.getRecentTracks

Fetch user's recently played tracks with pagination.

| Property | Value |
|----------|-------|
| HTTP Method | GET (unsigned) |
| Auth Required | No (public data) |
| Rate Limit Impact | **Variable** (see below) |
| Max per page | 200 tracks |

**Parameters:**
| Param | Required | Description |
|-------|----------|-------------|
| user | Yes | Username |
| from | No | Unix timestamp, only return tracks after this |
| to | No | Unix timestamp, only return tracks before this |
| limit | No | Tracks per page (max 200) |
| page | No | Page number (1-indexed) |

**Response structure:**
```json
{
  "recenttracks": {
    "@attr": {
      "user": "username",
      "page": "1",
      "perPage": "200",
      "totalPages": "500",
      "total": "99999"
    },
    "track": [
      {
        "artist": {"#text": "Artist"},
        "name": "Track Name",
        "album": {"#text": "Album"},
        "date": {"uts": "1704067200", "#text": "01 Jan 2024, 00:00"},
        "@attr": {"nowplaying": "true"}  // Only on currently playing
      }
    ]
  }
}
```

**Used by:**
- Scrobble count for "Today" display (1 request, limit=1, reads total from @attr)
- **Streak discovery** (multiple requests, limit=200, paginated)

**Request frequency:**
- Today count: Once per cache refresh
- Streak discovery: Long-running operation (see Streak Discovery section)

---

## Rate Limiting

### Global Rate Limit

Last.fm enforces rate limiting but does not publish exact limits. Based on community knowledge:

| Constraint | Documented | Observed/Safe |
|------------|------------|---------------|
| Requests per second | Not published | ~5 sustained |
| Burst capacity | Not published | ~750 over 5 minutes |

### Our Implementation: Token Bucket

```
Tokens per second: 5.0
Burst capacity: 750 (5 min * 5 tps / 2)
```

Defined in `LastFmConstants.h`:
```cpp
static const double kTokensPerSecond = 5.0;
static const int kBurstCapacity = 750;
```

### Per-Feature Rate Strategy

| Feature | Strategy | Typical Request Rate |
|---------|----------|----------------------|
| Authentication | Burst OK | 2 requests, one-time |
| Now Playing | Normal | 1 per track (~every 4 min) |
| Scrobbling | Batched | 1 request per 50 tracks |
| User Info | Cached | 1 on launch |
| Today Count | Cached | 1 per refresh |
| **Streak Discovery** | **Rate-limited** | **1 per 5 seconds** |

---

## Streak Discovery Strategy

The streak discovery feature requires special rate limiting because it may need many API calls to discover long streaks.

### Conservative Rate Limit

```
Interval: 5 seconds between requests
Max duration: Unlimited (user can cancel)
```

This is 12 requests/minute vs the ~300/minute global capacity, leaving ample headroom for other features.

### Adaptive Fetch Strategy

Based on user's daily scrobble rate:

| Daily Average | Strategy | API Cost |
|---------------|----------|----------|
| < 100 scrobbles | Batch (200 per page) | ~50 pages = 10,000 scrobbles = 100+ day streak |
| >= 100 scrobbles | Daily queries | 1 request per day checked |

**Sampling:** First request fetches 200 tracks to calculate daily average from the time span covered.

### Coordination with Other Features

During streak discovery:
- Scrobbling continues normally (uses separate request allowance)
- Now Playing continues normally
- Other stats requests may be delayed

**Implementation:** Streak discovery runs on a dedicated timer with 5-second interval, independent of the token bucket used by other features.

---

## Request Types Summary

### Signed POST Requests
Require API signature (MD5 hash of sorted params + secret).

Used by:
- auth.getToken
- auth.getSession
- user.getInfo (when fetching own info)
- track.updateNowPlaying
- track.scrobble

### Unsigned GET Requests
Only require API key, no signature.

Used by:
- user.getTopAlbums
- user.getRecentTracks

---

## Error Codes

| Code | Name | Meaning |
|------|------|---------|
| 2 | Invalid service | Service offline |
| 3 | Invalid method | Wrong method name |
| 4 | Authentication failed | Bad credentials |
| 6 | Invalid parameters | Missing/invalid params |
| 8 | Operation failed | Generic error |
| 9 | Invalid session | Session expired, need re-auth |
| 10 | Invalid API key | Bad API key |
| 11 | Service offline | Temporary unavailability |
| 13 | Invalid signature | Bad api_sig |
| 14 | Token not authorized | User hasn't approved token |
| 16 | Temporary error | Retry later |
| 26 | Suspended API key | Key revoked |
| 29 | Rate limit exceeded | Too many requests |

### Error Handling Strategy

| Error Type | Response |
|------------|----------|
| Rate limit (29) | Exponential backoff |
| Session invalid (9) | Clear session, prompt re-auth |
| Token not authorized (14) | Continue polling (auth flow) |
| Temporary (11, 16) | Retry with backoff |
| Network error | Retry with backoff |
| Invalid params (6) | Log and skip |

---

## Feature Coordination Matrix

| Feature | Priority | Can Interrupt | Can Be Interrupted |
|---------|----------|---------------|-------------------|
| Scrobble submission | High | Yes | No |
| Now Playing | Medium | Yes | Yes (by scrobble) |
| User Info | Low | No | Yes |
| Today Count | Low | No | Yes |
| Streak Discovery | Background | No | Yes (cancelable) |

**Priority handling:** When token bucket is low, high-priority requests proceed while low-priority requests wait.

---

## Configuration Constants

From `LastFmConstants.h`:

```cpp
// API endpoints
static const char* const kBaseUrl = "https://ws.audioscrobbler.com/2.0/";
static const char* const kAuthUrl = "https://www.last.fm/api/auth/";

// Timing
static const double kAuthPollInterval = 3.0;   // Auth polling
static const double kAuthTimeout = 600.0;       // 10 min auth timeout
static const double kRequestTimeout = 30.0;     // HTTP timeout

// Rate limiting
static const double kTokensPerSecond = 5.0;
static const int kBurstCapacity = 750;

// Batch limits
static const int kMaxScrobblesPerBatch = 50;
```

---

## Changelog

| Date | Change |
|------|--------|
| 2026-01-04 | Initial document |
