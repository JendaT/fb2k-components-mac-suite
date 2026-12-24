//
//  RemoteApi.h
//  foo_jl_remote_mac
//
//  Request routing, access checks and command argument parsing for the
//  remote control HTTP API. SDK-free; the Integration layer executes the
//  decided route against foobar2000.
//
//  API (player routes answer with the current player state):
//    GET  /                    Web UI
//    GET  /api/state           Player state
//    POST /api/play_pause      Toggle play / pause (starts playback when stopped)
//    POST /api/play | /api/pause | /api/stop | /api/next | /api/previous
//    POST /api/volume?db=-42.5     Absolute volume in dB
//    POST /api/volume?delta=-0.5   Relative change in dB
//    POST /api/mute            Toggle mute
//    POST /api/seek?position=93.5  Seek to seconds
//
//  Playlists (indices are zero-based positions, as foobar2000 orders them):
//    GET  /api/playlists                         Names, item counts, active / playing
//    GET  /api/playlist_items?playlist=2&offset=0&limit=200
//                                                One page of a playlist's tracks, each
//                                                with its "key" (see itemKey)
//    POST /api/play_item?playlist=2&item=17&key=8e1b1f24f9e47224
//                                                Play a track. key is the item's key
//                                                from playlist_items; when the track at
//                                                that position has another key the
//                                                answer is 409, so a changed playlist
//                                                is reloaded instead of playing the
//                                                wrong track.
//
//  Every /api/ request, GET or POST, must carry the pairing token in the
//  X-Fb2k-Remote header, or it is answered 401 before routing. The phone gets
//  the token from the #k= fragment of the link in the preferences' QR code.
//  "/" (the page itself, no player data) needs no token. A custom header also
//  keeps other web pages out: browsers only send one cross-origin after a CORS
//  preflight, which this server never approves.
//

#pragma once

#include "remote/HttpRequest.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <span>
#include <string>

namespace remote_api {

// Header every /api/ request carries the pairing token in (lower-case for
// Request::header lookups).
static const char* const kClientHeader = "x-fb2k-remote";

enum class Route {
    Index,
    State,
    PlayPause,
    Play,
    Pause,
    Stop,
    Next,
    Previous,
    Volume,
    Mute,
    Seek,
    Playlists,
    PlaylistItems,
    PlayItem
};

struct Decision {
    int errorStatus = 0;        // Non-zero: answer with this status, do nothing
    Route route = Route::State;
};

// Access checks (client address, Host, pairing token) and routing. An empty
// expectedToken refuses every /api/ request.
Decision decide(const jl::remote::Request& request, const std::string& clientIp,
                const std::string& expectedToken);

// --- Pairing token ---
constexpr size_t kTokenBytes = 16;          // 128 random bits
constexpr size_t kMaxTokenLength = 64;

// Base64url (RFC 4648 section 5) without padding.
std::string encodeBase64Url(const unsigned char* data, size_t size);

// kTokenBytes from random as base64url: 22 characters. The token is a secret, so random has to be the system's
// secure source (jl::randomBytes) everywhere but in tests.
using RandomFill = std::function<void(std::span<std::uint8_t>)>;
std::string generateToken(const RandomFill& random);

// 1...kMaxTokenLength characters of the base64url alphabet. Stored tokens are
// user-editable; anything else would not survive the URL fragment or header.
bool isWellFormedToken(const std::string& token);

// Equality whose running time does not depend on where the strings differ.
// Only the length can leak, and the token length is no secret.
bool constantTimeEquals(const std::string& a, const std::string& b);

// --- Volume ---
constexpr double kMinVolumeDb = -100.0;     // foobar2000's mute level
constexpr double kMaxVolumeDb = 0.0;

double clampVolumeDb(double db);

// Strict decimal parse: the whole string must be a finite number.
bool parseNumber(const std::string& text, double& out);

struct VolumeCommand {
    bool valid = false;
    bool relative = false;      // value is a delta in dB
    double value = 0.0;
};

// Reads ?db= or ?delta= (exactly one of them).
VolumeCommand parseVolumeCommand(const std::map<std::string, std::string>& query);

// New volume in dB for the command, clamped to the valid range.
double resolveVolume(double currentDb, const VolumeCommand& command);

// Reads ?position= (seconds, >= 0).
bool parseSeekPosition(const std::map<std::string, std::string>& query, double& seconds);

// Seek target clamped to [0, length]. A length <= 0 (unknown) only clamps at 0.
double clampSeekPosition(double seconds, double length);

// --- Playlists ---
constexpr size_t kDefaultPageSize = 200;
constexpr size_t kMaxPageSize = 500;

// Strict non-negative integer: digits only, at most 9 of them.
bool parseIndex(const std::string& text, size_t& out);

struct ItemsQuery {
    bool valid = false;
    size_t playlist = 0;
    size_t offset = 0;                  // Default 0
    size_t limit = kDefaultPageSize;    // Default kDefaultPageSize, clamped to 1...kMaxPageSize
};

// Reads ?playlist= (required), ?offset= and ?limit= (optional).
ItemsQuery parseItemsQuery(const std::map<std::string, std::string>& query);

struct ItemRef {
    bool valid = false;
    size_t playlist = 0;
    size_t item = 0;
    uint64_t key = 0;                   // itemKey() of the track the client saw there
};

// Reads ?playlist=, ?item= and ?key= (all required).
ItemRef parseItemRef(const std::map<std::string, std::string>& query);

// --- Item keys ---
constexpr uint64_t kFnv1a64OffsetBasis = 0xcbf29ce484222325ULL;
constexpr uint64_t kFnv1a64Prime = 0x100000001b3ULL;

// 64-bit FNV-1a over size bytes, continuing from hash.
uint64_t fnv1a64(const void* data, size_t size, uint64_t hash = kFnv1a64OffsetBasis);

// Names the track at a playlist position: FNV-1a over the path bytes, one 0
// separator byte, then the subsong index as 4 bytes, little-endian.
uint64_t itemKey(const std::string& path, uint32_t subsong);

// 16 lowercase hex digits, the form playlist_items sends and play_item takes.
std::string formatItemKey(uint64_t key);

// Exactly 16 lowercase hex digits.
bool parseItemKey(const std::string& text, uint64_t& out);

struct PageRange {
    size_t begin = 0;
    size_t end = 0;                     // Exclusive; begin == end for an empty page
};

// The slice of a total-item list a page covers, clipped to the list.
PageRange pageRange(size_t total, size_t offset, size_t limit);

} // namespace remote_api
