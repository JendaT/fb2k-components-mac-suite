# Design: Listening Streak Feature

**Created**: 2026-01-04
**Status**: Approved (8 review cycles)
**Author**: via Claude Code

## 1. Overview

### Problem Statement
Last.fm tracks user listening streaks (consecutive days with at least one scrobble), but this information is only visible on the Last.fm website. Users want to see their streak directly in the foobar2000 widget to stay motivated and track their listening habits without leaving the application.

### Goals
- Display current listening streak in the widget footer
- Show clear indicator when streak needs continuation today
- Discover complete streak length (no arbitrary cap)
- Use adaptive fetch strategy based on user's scrobbling patterns
- Design as long-running background operation to respect API limits

### Non-Goals (Out of Scope)
- Historical streak tracking (previous streaks, longest streak)
- Streak restoration notifications
- Push notifications for at-risk streaks
- Streak milestones or achievements

## 2. Background

### Current State
The widget footer currently displays:
- "X scrobbles today" (or "200+ scrobbles today" if >= 200)
- "| X queued" appended when queue has pending scrobbles
- "Updated HH:MM" timestamp on the right

The existing `fetchRecentTracksCount:from:completion:` method already fetches scrobble counts for a time period using the `user.getRecentTracks` API with `limit=1` to get pagination info.

### Prior Art
- Last.fm website displays streaks on user profiles
- Last.fm API has no dedicated streak endpoint
- Streak must be calculated client-side by fetching recent tracks history
- The `user.getRecentTracks` API supports `from` and `to` timestamp parameters
- API returns timestamps in UTC; client must handle timezone conversion

## 3. Detailed Design

### 3.1 User Experience

**Footer Layout** (preserves existing queue append behavior):
```
Default:     "15 day streak | 7 scrobbles today                    Updated 14:32"
With queue:  "15 day streak | 3 scrobbles today | 2 queued         Updated 14:32"
Continue:    "15 day streak (continue today) | 0 scrobbles today   Updated 14:32"
No streak:   "7 scrobbles today                                    Updated 14:32"
Discovering: "42+ day streak... | 5 scrobbles today                Updated 14:32"
```

**Layout Rules**:
- Streak shown first when >= 2 days
- Queue count is appended with " | X queued" when queue is non-zero (matches current behavior)
- "Continue today" shown only when no scrobbles today AND streak >= 2 days

**Streak Display Rules**:
1. **Minimum display threshold**: 2 days (1 day is not a "streak" by definition)
2. **Active streak with today's scrobbles**: "15 day streak"
3. **Streak needs continuation (no scrobbles today)**: "15 day streak (continue today)"
4. **No streak or 1 day**: Omit streak display entirely
5. **Loading/Initial**: Show cached value or omit
6. **Discovery in progress**: "42+ day streak..." - shows current known streak with "+" and ellipsis to indicate discovery is ongoing

**Visual Styling**:
- Normal streak: standard tertiary label color
- "Continue today" text: same color (no alarm/anxiety-inducing colors)

### 3.2 Technical Approach

#### Timezone Handling
Day boundaries are calculated in the user's **current local timezone**:
- "Today" = from local midnight to now
- "Yesterday" = from local midnight-24h to local midnight
- Convert local midnight timestamps to UTC (Unix timestamp) for API calls
- DST transitions: a "day" is midnight-to-midnight in local time, regardless of actual duration
- Timezone travel: may affect streak continuity (acceptable edge case, documented behavior)
- Cache invalidates on timezone change (see Data Model)

#### Streak Calculation Algorithm
```
Phase 1: Initial Assessment
1. Determine "today" boundaries in user's local timezone
2. Check if user has scrobbles today -> determines "continue today" state
3. Fetch last 7 days of scrobble count to estimate average daily scrobble rate
4. Choose fetch strategy based on average:
   - If avg < 100 scrobbles/day: use Batch Fetch strategy
   - If avg >= 100 scrobbles/day: use Daily Query strategy

Phase 2: Streak Discovery (long-running background operation)
1. Execute chosen strategy with rate limiting (1 request per 5 seconds)
2. Parse responses to find consecutive days with scrobbles going backward
3. Stop when first gap day found (no arbitrary limit)
4. Update cache incrementally as discovery progresses
5. Return (streakDays, hasScrobbledToday, isDiscoveryComplete, calculatedAt)
```

#### Adaptive Fetch Strategy

**Strategy Selection** (based on sampling):
```
Sample: Use existing fetchRecentTracksCount:from:completion: with 7-day window
        (single request with limit=1, reads total from @attr pagination info)
Average = totalTracks / 7

If average < 100 tracks/day:
  -> Use Batch Fetch (200 tracks/page covers ~2+ days)
  -> More efficient for light/moderate users

If average >= 100 tracks/day:
  -> Use Daily Query (1 request per day)
  -> More efficient for heavy listeners
```

**Strategy A: Batch Fetch** (for < 100 scrobbles/day avg)
```
Request:
- method: user.getRecentTracks
- user: <username>
- from: (earliest unchecked date) as UTC timestamp
- to: (latest unchecked date) as UTC timestamp
- limit: 200 (API maximum per page)
- page: 1, 2, 3... as needed
```

**Strategy B: Daily Query** (for >= 100 scrobbles/day avg)
```
Request:
- method: user.getRecentTracks
- user: <username>
- from: (day start) as UTC timestamp
- to: (day end) as UTC timestamp
- limit: 1 (we only need to know if any scrobbles exist)
```

#### Long-Running Discovery Operation

Streak discovery is designed as a **background operation** that may run for extended periods:

```
Rate Limiting:
- 1 request per 5 seconds (12 requests/minute)
- Conservative to stay well under API limits
- Allows other plugin operations to proceed

Duration Examples:
- 30-day streak, light user: ~15 requests = ~75 seconds
- 365-day streak, light user: ~100-180 requests = ~8-15 minutes
- 1000-day streak, heavy user: ~1000 requests = ~83 minutes

Operation Properties:
- Runs in background queue, doesn't block UI
- Progress reported incrementally
- Can be cancelled by user
- Pauses when app is backgrounded; resumes when foregrounded
- Results cached incrementally (partial streaks visible)
```

#### API Response Format
```json
{
  "recenttracks": {
    "track": [
      {
        "artist": { "#text": "Artist Name" },
        "name": "Track Name",
        "date": { "uts": "1704326400", "#text": "03 Jan 2026, 12:00" },
        "@attr": { "nowplaying": "true" }
      }
    ],
    "@attr": { "totalPages": "5", "page": "1", "total": "1000" }
  }
}
```

#### Response Parsing Rules
1. **Skip "now playing" tracks**: If `track["@attr"]["nowplaying"] == "true"`, skip (no timestamp, not yet scrobbled)
2. **Extract timestamp**: Use `track["date"]["uts"]` (Unix timestamp in seconds, UTC)
3. **Convert to local date**: Apply user's current timezone to group tracks by local date
4. **Continue discovery**: If streak unbroken, continue fetching older dates
5. **Stop conditions**: Gap day found (no scrobbles), or user cancelled

### 3.3 API / Interface

#### New LastFmClient Methods
```objc
/// Progress callback for streak discovery
/// @param currentStreak Current known streak length
/// @param isComplete YES when discovery finished (gap found or cancelled)
/// @param daysChecked Number of days checked so far
typedef void (^LastFmStreakProgressBlock)(NSInteger currentStreak,
                                           BOOL isComplete,
                                           NSInteger daysChecked);

/// Completion handler for streak calculation
/// @param streakDays Final streak length (0 if no streak)
/// @param scrobbledToday YES if user has scrobbled today
/// @param isComplete YES if discovery finished (gap found), NO if cancelled/error
/// @param calculatedAt Timestamp when streak was calculated
/// @param error Error if calculation failed
typedef void (^LastFmStreakCompletion)(NSInteger streakDays,
                                        BOOL scrobbledToday,
                                        BOOL isComplete,
                                        NSDate* _Nullable calculatedAt,
                                        NSError* _Nullable error);

/// Start streak discovery (long-running background operation)
/// @param username Last.fm username
/// @param progress Called periodically with discovery progress (can be nil)
/// @param completion Called when discovery completes or is cancelled
/// @return NSUUID token for cancellation
/// @note Progress and completion blocks are always dispatched to main thread.
///       Internal discovery runs on a background queue.
- (NSUUID*)startStreakDiscovery:(NSString*)username
                       progress:(LastFmStreakProgressBlock _Nullable)progress
                     completion:(LastFmStreakCompletion)completion;

/// Cancel an in-progress streak discovery
/// @param token The NSUUID returned by startStreakDiscovery. No-op if nil or already cancelled.
/// @note On cancellation, completion block is called with isComplete=NO and error set to
///       NSCocoaErrorDomain/NSUserCancelledError. If already completed, completion is not called again.
- (void)cancelStreakDiscovery:(NSUUID* _Nullable)token;

/// Estimate daily scrobble rate (for strategy selection)
/// @param username Last.fm username
/// @param completion Called with avgPerDay (negative if error occurred) and error
/// @note Uses existing fetchRecentTracksCount: with 7-day window (single API call)
- (void)estimateDailyScrobbleRate:(NSString*)username
                       completion:(void(^)(CGFloat avgPerDay, NSError* _Nullable error))completion;
```

```objc
// In LastFmClient+Private.h (class extension for internal methods)

/// Fetch recent tracks page (internal use only)
- (void)fetchRecentTracksPage:(NSString*)username
                         from:(NSTimeInterval)fromTimestamp
                           to:(NSTimeInterval)toTimestamp
                         page:(NSInteger)page
                        limit:(NSInteger)limit
                   completion:(void(^)(NSArray* tracks, NSInteger totalPages, NSError* error))completion;

/// Check if a specific day has any scrobbles (internal use only)
- (void)checkDayHasScrobbles:(NSString*)username
                        date:(NSDate*)date
                  completion:(void(^)(BOOL hasScrobbles, NSError* error))completion;
```

#### New ScrobbleWidgetView Properties
```objc
@property (nonatomic, assign) NSInteger streakDays;
@property (nonatomic, assign) BOOL streakNeedsContinuation;  // No scrobbles today
@property (nonatomic, assign) BOOL streakDiscoveryInProgress; // Background discovery running
@property (nonatomic, assign) NSInteger streakDaysChecked;    // Progress indicator
```

**Widget State Transitions**:
```
                    +------------------+
                    |   Widget Load    |
                    +--------+---------+
                             |
              +--------------+--------------+
              |                             |
     [cache valid]                   [cache invalid/incomplete]
              |                             |
              v                             v
    +-------------------+         +-------------------+
    | streakDiscovery   |         | streakDiscovery   |
    | InProgress = NO   |         | InProgress = YES  |
    | (show cached)     |         | (start discovery) |
    +-------------------+         +---------+---------+
                                            |
                    +-----------+-----------+-----------+
                    |           |                       |
              [progress]   [complete]              [cancel/error]
                    |           |                       |
                    v           v                       v
            +---------------+  +-----------------+  +------------------+
            | Update streak |  | streakDiscovery |  | streakDiscovery  |
            | days display  |  | InProgress = NO |  | InProgress = NO  |
            | (show X+)     |  | (show final)    |  | (show X+ partial)|
            +---------------+  +-----------------+  +------------------+
```

#### New Configuration
```objc
// In ScrobbleConfig.h
extern NSString* const kStreakCacheDuration;       // Default: 3600 seconds (1 hour)
extern NSString* const kStreakRequestInterval;     // Default: 5 seconds between API calls

NSTimeInterval getStreakCacheDuration();
void setStreakCacheDuration(NSTimeInterval seconds);
NSTimeInterval getStreakRequestInterval();
void setStreakRequestInterval(NSTimeInterval seconds);
```

**Note**: These configuration values are developer-only (not exposed in preferences UI).
A user-facing preferences UI for streak settings may be added in a future enhancement.

### 3.4 Data Model

#### Separate Streak Cache
Streak data uses its own cache, separate from the chart data cache:

```objc
@interface ScrobbleStreakCache : NSObject

// Thread safety: All property access and mutations must occur on main thread.
// Async calculations dispatch results to main thread before updating cache.

// Streak data
@property (nonatomic, assign) NSInteger streakDays;
@property (nonatomic, assign) BOOL scrobbledToday;
@property (nonatomic, assign) BOOL isDiscoveryComplete;      // YES if gap found, NO if still discovering
@property (nonatomic, assign) NSInteger lastCheckedDay;      // Days back from today that have been checked

// Discovery state
@property (nonatomic, assign) BOOL discoveryInProgress;
@property (nonatomic, strong, nullable, readonly) NSUUID *discoveryToken;  // Read-only reference
@property (nonatomic, assign) CGFloat estimatedDailyRate;                  // Cached from sampling

// Token ownership: Controller owns the token returned by startStreakDiscovery: and is
// responsible for calling cancelStreakDiscovery:. Cache's discoveryToken property is
// read-only for debugging/logging; it is set internally when discovery starts.

// Cache validity
@property (nonatomic, strong) NSDate *calculatedAt;
@property (nonatomic, strong) NSDate *todayMidnight;         // To detect day rollover
@property (nonatomic, copy) NSTimeZone *calculatedTimezone;  // To detect timezone change

+ (instancetype)shared;
- (BOOL)isValid;           // Check if cache is still fresh
- (BOOL)needsMoreDiscovery; // Check if streak may be longer (discovery incomplete)
- (void)invalidate;
- (void)invalidateForUsername:(NSString *)username;  // Clear on account switch

@end

// isValid implementation checks (short-circuit order, all O(1) operations):
// 1. calculatedAt is within cacheDuration (date arithmetic)
// 2. todayMidnight matches current local midnight (date comparison)
// 3. calculatedTimezone matches current local timezone (string comparison on identifier)

// needsMoreDiscovery returns YES if:
// - isDiscoveryComplete == NO AND discoveryInProgress == NO
// - This means we have partial results but discovery was interrupted
```

**Rationale for separate cache**:
- Streak survives chart period/type switches
- Different cache duration (1 hour vs widget's configurable duration)
- Independent invalidation on scrobble submit
- Simpler logic than extending existing cache entry

#### Cache Invalidation via Notification
```objc
// In ScrobbleNotifications.h (NEW FILE)
extern NSString* const ScrobbleDidSubmitNotification;
extern NSString* const ScrobbleDidChangeAccountNotification;

// In ScrobbleQueue.mm - after successful scrobble submission
[[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleDidSubmitNotification
                                                    object:self];

// In ScrobbleWidgetController.mm - observe and handle
- (void)handleScrobbleSubmitted:(NSNotification*)notification {
    // Optimistically update cache and UI immediately (main thread)
    // Note: streakNeedsContinuation = !scrobbledToday (inverse mapping)
    ScrobbleStreakCache *cache = [ScrobbleStreakCache shared];
    cache.scrobbledToday = YES;  // Update cache directly to avoid race condition

    _widgetView.streakNeedsContinuation = NO;
    [_widgetView refreshDisplay];

    // Note: We update scrobbledToday directly rather than invalidating the cache.
    // This preserves any in-progress discovery and avoids the race condition where
    // an in-flight discovery completion could overwrite the optimistic update.
    // The streak count itself doesn't need recalculation - only scrobbledToday changed.
}

- (void)handleAccountChanged:(NSNotification*)notification {
    // Clear streak cache when switching accounts
    NSString *newUsername = notification.userInfo[@"username"];
    [[ScrobbleStreakCache shared] invalidateForUsername:newUsername];
}
```

## 4. Implementation

### 4.1 Key Components

| Component | Responsibility |
|-----------|----------------|
| `LastFmClient` | `startStreakDiscovery:progress:completion:` with adaptive strategy |
| `LastFmClient+Private` | Internal fetch methods, rate limiting timer |
| `ScrobbleStreakCache` | Singleton cache with discovery state (main thread only) |
| `ScrobbleWidgetController` | Start/cancel discovery, observe notifications, UI updates |
| `ScrobbleWidgetView` | Display streak with discovery progress in footer |
| `ScrobbleConfig` | Store `kStreakCacheDuration`, `kStreakRequestInterval` |
| `ScrobbleNotifications` | New file: define notification names |

### 4.2 Implementation Steps

1. **Add ScrobbleNotifications.h/m** (new files)
   - .h declares `extern NSString* const` notification names
   - .m defines `NSString* const ScrobbleDidSubmitNotification = @"...";`
   - Post from `ScrobbleQueue` on successful submission

2. **Add ScrobbleStreakCache class**
   - Singleton with streak data and discovery state properties
   - `isValid` method checking cache duration, day rollover, and timezone
   - `needsMoreDiscovery` to check if partial discovery should resume
   - `invalidate` and `invalidateForUsername:` methods
   - All access on main thread

3. **Add streak properties to ScrobbleWidgetView.h**
   - `streakDays`, `streakNeedsContinuation`, `streakDiscoveryInProgress`, `streakDaysChecked`

4. **Update footer drawing in ScrobbleWidgetView.mm**
   - Modify `drawStatusFooterAtY:width:` to include streak
   - Apply layout rules from Section 3.1
   - Handle "42+ day streak..." for discovery in progress

5. **Add LastFmClient+Private.h** (new file, class extension)
   - Internal `fetchRecentTracksPage:` method
   - Internal `checkDayHasScrobbles:` method
   - Rate limiting timer management
   - Import in LastFmClient.mm only, not in .h

6. **Add streak discovery to LastFmClient**
   - Implement `estimateDailyScrobbleRate:` for strategy selection
   - Implement `startStreakDiscovery:progress:completion:` with:
     - Rate limiting (1 request per 5 seconds via NSTimer/dispatch_after)
     - Adaptive strategy selection based on daily rate
     - Cancellation support via token
     - Progress callbacks for UI updates
   - Implement `cancelStreakDiscovery:` for user cancellation

7. **Add streak config to ScrobbleConfig**
   - `kStreakCacheDuration` with default 3600 (1 hour)
   - `kStreakRequestInterval` with default 5 seconds

8. **Update ScrobbleWidgetController**
   - Start discovery on widget load (if cache invalid/incomplete)
   - Handle progress callbacks to update UI incrementally
   - Skip duplicate request if `discoveryInProgress == YES`
   - Observe `ScrobbleDidSubmitNotification` for optimistic update
   - Observe `ScrobbleDidChangeAccountNotification` for cache clear
   - Cancel discovery on account switch or widget close

### 4.3 Dependencies
- Existing `executeUnsignedGETRequest:` infrastructure
- `NSNotificationCenter` for scrobble submit events
- No external dependencies

## 5. Considerations

### 5.1 Edge Cases

| Case | Handling |
|------|----------|
| New user (no history) | Omit streak display |
| User with 1 day of scrobbles | Omit streak display (minimum 2 days) |
| User with 1000+ day streak | Discover full streak (may take 10-80+ minutes) |
| Timezone change during day | Cache invalidates; streak recalculated in new timezone |
| DST transition | Day is midnight-to-midnight local time regardless of duration |
| API returns fewer tracks than exist | Paginate to fetch more |
| Network error mid-discovery | Pause and retry; preserve partial progress |
| Rate limiting (429 response) | Pause discovery, wait, then resume |
| Account switch | Cancel discovery, clear streak cache for new username |
| First launch, no cache, API fails | Omit streak display (no error indicator) |
| App backgrounded during discovery | Pause discovery; auto-resume on applicationDidBecomeActive |
| User explicitly cancels | Stop discovery; show partial result as "X+ day streak" |

### 5.2 Error Handling

**Retry Policy** (applies to all request errors except 429):
- Max 3 retries per request
- Exponential backoff: 2s, 4s, 8s
- After 3 failures on same request, mark discovery as incomplete and surface partial results
- Discovery can be resumed later (partial progress preserved)
- Retry counter scope: Per-request (resets to 0 after each successful request)

**Error Categories**:
- **Network errors**: Apply retry policy; show partial streak with "+" indicator
- **API errors (non-429)**: Apply retry policy; if persistent, show partial result
- **Rate limit (429)**: Extended backoff (30s initial, 2x multiplier, 5min max) - see Section 5.4
- **Parsing errors**: Log; skip unparseable response and continue to next request
- **Discovery interruption**: Partial results are preserved; `needsMoreDiscovery` returns YES so discovery can resume later

### 5.3 Performance

**API Call Impact** (with 5-second rate limiting):
- Short streak (30 days), light user: ~15-30 requests = 1-2.5 minutes
- Medium streak (365 days), light user: ~100-180 requests = 8-15 minutes
- Long streak (1000+ days), heavy user: ~1000 requests = ~83 minutes
- Cached: 0 API calls when cache is valid (1 hour default)

**Caching Strategy**:
- Separate streak cache with 1 hour default duration
- Cache preserves partial discovery progress
- Cache checks: duration, day rollover, timezone change
- Explicit invalidation when `ScrobbleDidSubmitNotification` received
- Discovery progress updates cache incrementally

**Memory Impact**:
- Response size: ~50KB per 200 tracks (JSON) or <1KB for daily queries
- Parsed data: Only timestamps retained during calculation
- Cache storage: ~150 bytes (discovery state properties)

### 5.4 Rate Limiting

**Primary Strategy**: Conservative rate limiting to avoid API issues

```
Request Interval: 5 seconds (configurable via kStreakRequestInterval)
- 12 requests per minute
- Well under any reasonable API limit
- Allows other plugin operations to proceed
```

**Backoff Strategy** (for 429 responses):
- Pause discovery immediately
- Initial wait: 30 seconds
- Multiplier: 2x per consecutive 429
- Maximum wait: 5 minutes
- Resume discovery after wait period
- State: Per-discovery operation (resets when discovery is cancelled or completed;
  a new discovery operation starts with fresh backoff counters)
- Progress callbacks: Not invoked during backoff wait; the "..." indicator in UI suffices

**Why 5 seconds?**:
- Last.fm API limits are undocumented but permissive
- 5 seconds is very conservative (most apps use 200-500ms)
- Ensures streak discovery never interferes with normal operations
- User can adjust via config if needed

## 6. Alternatives Considered

### Alternative A: Fixed Per-Day API Requests Only
Always check each day individually with `limit=1`.

- Pros: Simple implementation, minimal response parsing, predictable request count
- Cons: Inefficient for light users; 365 requests for 365-day streak even if user scrobbles 5 tracks/day
- Why evolved: Now part of adaptive strategy - used for heavy users (>=100 scrobbles/day)

### Alternative B: Fixed Batch Fetch Only
Always use `limit=200` pages regardless of user activity.

- Pros: Efficient for light/moderate users
- Cons: Inefficient for heavy listeners (50KB+ per request, many tracks to parse)
- Why evolved: Now part of adaptive strategy - used for light users (<100 scrobbles/day)

### Alternative C: Binary Search for Streak Boundary
Use binary search to find where streak breaks.

- Pros: O(log n) API calls
- Cons: More complex; can miss gaps in the middle; requires knowing approximate streak length first
- Why rejected: Adaptive strategy achieves good efficiency with simpler implementation

### Alternative D: Scrape Last.fm Website
Parse streak from user's profile page.

- Pros: Exact streak value, single request
- Cons: Fragile (HTML changes), ToS concerns, no "continue today" detection
- Why rejected: Unreliable and potentially against ToS

### Alternative E: Full History Download
Download all user scrobbles once, calculate locally.

- Pros: Perfect accuracy, works offline
- Cons: Massive initial download (years of history), storage requirements, sync complexity
- Why rejected: Scope creep; overkill for this feature

## 7. Open Questions

- [x] Should streak be displayed when it's only 1 day? **Answer: No, minimum 2 days**
- [x] Should there be a max lookback limit? **Answer: No, discover complete streak (no arbitrary cap)**
- [x] Should "at risk" have a visual indicator? **Answer: No, renamed to "continue today", same color**
- [x] Should streak have its own cache? **Answer: Yes, separate cache with 1 hour duration**
- [x] Cache persistence across app restarts? **Answer: In-memory only (intentional simplicity); if app terminated mid-discovery, next launch restarts from day 1. Acceptable tradeoff for v1.**
- [x] Multiple users/account switch? **Answer: Cache clears and discovery cancels on account change**
- [x] How to handle very long streaks? **Answer: Long-running background operation with rate limiting (1 req/5s)**

## 8. Future Enhancements

- **Streak history**: Track longest streak, show on profile
- **Streak milestones**: Visual celebration at 7, 30, 100, 365 days
- **Streak recovery**: Show "Streak restored!" when user scrobbles after continuation prompt
- **Incremental updates**: Store last known streak date and count; on refresh, only fetch days since last calculation rather than full history. Reduces API calls for users who check frequently.

---

## Appendix

### References
- Last.fm API: `user.getRecentTracks` - https://www.last.fm/api/show/user.getRecentTracks
- Existing implementation: `LastFmClient.mm:470` - `fetchRecentTracksCount:from:completion:`

### Related Documents
- `docs/external-api/lastfm-api-overview.md` - Complete API request overview for the scrobble plugin

### Changelog
| Version | Date | Change |
|---------|------|--------|
| v0.1 | 2026-01-04 | Initial draft |
| v0.2 | 2026-01-04 | Review 1: Replaced per-day API strategy with batch fetch; added timezone specification; added cache invalidation via notification; fixed footer layout to preserve queue count; renamed "at risk" to "continue today"; switched to separate streak cache; resolved open questions |
| v0.3 | 2026-01-04 | Review 2: Fixed footer layout examples to match existing append behavior; added API response format and parsing rules; added thread safety specification (main thread only); added streakCapped flag for maxLookback; added timezone change detection to cache; specified exponential backoff details; clarified partial pagination failure handling; added account switch handling; moved internal method to private category |
| v0.4 | 2026-01-04 | Review 3: Added calculationInProgress flag to prevent duplicate requests; added explicit scrobbledToday to streakNeedsContinuation inverse mapping note; specified cache validity check order; added preference UI default selection; documented in-flight invalidation handling |
| v1.0 | 2026-01-04 | Review 4: Updated status to "Ready for Implementation"; clarified LastFmClient+Private.h as new file; added max value cap for preferences |
| v2.0 | 2026-01-04 | Major revision: Removed 365-day limit; added adaptive fetch strategy (batch vs daily based on user activity); redesigned as long-running background operation; added 5-second rate limiting; added progress callbacks and cancellation; updated cache for discovery state |
| v2.1 | 2026-01-08 | Review 5: Changed token type from id<NSCopying> to NSUUID; fixed race condition in optimistic UI update (update scrobbledToday directly instead of invalidate); added retry policy (3 retries, exponential backoff); specified callback thread guarantees (main thread); clarified sampling uses existing fetchRecentTracksCount method; added widget state transition diagram; documented error return for estimateDailyScrobbleRate |
| v2.2 | 2026-01-08 | Review 6: Added cancellation semantics (completion called with NSUserCancelledError); clarified backoff state resets on cancel/complete; fixed sampling window consistency (7 days); clarified controller owns cancellation; reconciled backgrounding behavior (pause/resume, not survive); noted config is developer-only |
| v2.3 | 2026-01-08 | Review 7: Specified no progress callbacks during backoff wait; clarified retry counter is per-request; made discoveryToken readonly in cache; fixed Phase 2 step numbering; noted all cache validity checks are O(1); changed ScrobbleNotifications to .h/.m; specified auto-resume on applicationDidBecomeActive; confirmed in-memory cache is intentional for v1 |
| v2.4 | 2026-01-08 | Review 8 (FINAL): GREEN APPROVED - no critical/important issues; minor notes for implementation (changelog length, silent failure UX confirmation, preferences UI backlog tracking) |
