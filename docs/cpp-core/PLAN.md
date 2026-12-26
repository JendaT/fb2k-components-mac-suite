# Plan: shared C++ core for the Mac and Windows components

Branch `dev/cpp-core`, base `492ccaa1`, 24 December 2026. Details of each file (line ranges, behaviour lists, defects) are in `docs/cpp-core/map/`; this plan says what to build, in what order, and by which rules. What came of it, with figures, is in [CONVERSION.md](CONVERSION.md).

## 1. What will be done

1. The logic of the 19 Mac components moves out of Objective-C++ into plain C++20 in a new folder, `core/`. The Mac components are then built on that code. There is one implementation, not a copy.
2. The Mac components keep looking and behaving as they do now. Settings, saved files and ids stay readable in both directions.
3. The same code is compiled for Windows from the first day, so a mistake that only shows there is found at once.
4. What touches the screen, the system or the network library stays native on each platform, behind small interfaces.
5. When a component's logic is in `core/`, its Windows version is written on it: x64, foobar2000 v2 Default UI, WTL and Direct2D.

Defects found on the way are **moved as they are**, with a test that records them, and fixed later in commits of their own. That way a change in behaviour can always be traced to one commit.

Order: common library first (one worker), then three small components one after another to prove the method, then the others in parallel, SimPlaylist alongside them for the whole time. Nothing is merged to main, installed or released by this plan; each needs the user's word.

Size, from the maps: about 320,000 lines of source, 31,000 of them SimPlaylist's probe. About 168,000 go to core and 35,000 to the SDK layer; the rest stays on the Mac side. The figures in section 10 were counted from the files in this worktree.

## 2. Layers

| Layer | Place | May include | Compiled by |
|---|---|---|---|
| Core | `core/common`, `core/<component>` | C++20 standard library, `common/...`, its own component | CMake on the Mac, CMake for Windows, the Mac component |
| Core with a library | `core/common/sqlite`, `core/common/gzip`, `core/third_party/<name>` | the above plus that one library | the same, only for components that ask for it |
| SDK | `core/fb2k`, `core/<component>/fb2k` | core, the cross-platform part of the foobar2000 SDK | CMake for Windows, the Mac component |
| Mac | `shared/mac` (bridge and adapters), `extensions/foo_jl_<component>_mac/src` | everything | the Mac component |
| Windows | `windows/common`, `windows/<component>` | everything | CMake for Windows |

Component folder names: `album_art biography bpm cloud_streamer effects_dsp intake levelmeter playback_controls plorg queue_manager remote scrobble shell simplaylist spectrogram spectrum tidal vectorscope wave_seekbar`. The namespace is the same word: `jl::wave_seekbar`.

Rules:

- A core component never includes another core component. What two need goes to `core/common`.
- Core has no global state that starts work, no threads of its own, no clock, no disk, no network. It gets them through interfaces (section 5).
- Existing public contracts between components (`shared/*_api.h`, `jl_playlist_kinds.h`, `JLPlayRouter.h`) keep their path, versions and GUIDs. Their pure parts become includes of `core/common`.
- `#if defined(_WIN32)` is allowed in core only in `common/Base.h`, `common/Path.h` and `common/Numbers.cpp`, `#if defined(__APPLE__)` only in `common/RealFft.cpp` (Accelerate). The check has these four names and no others.

### How the build enforces it

1. **CMake** builds `jl_common` and `jl_<component>` with no SDK path, no framework, no prefix header, on Apple clang and on clang-cl. An SDK or Windows include fails there. In the Mac component the same files get that target's prefix header, which brings in the SDK, so the component build proves nothing about layering; CMake alone does.
2. **`core/check_layers.sh`**, the first CTest and part of every Mac `run_tests.sh`, refuses in core: Apple headers (a native Mac compile would find them), `long`, `std::regex`, `std::locale`, `std::filesystem`, `wchar_t`, floating `std::from_chars`/`to_chars`, `std::format`, `u8""`, `near`/`far`/`min`/`max` macros' names as identifiers, `M_PI`, `__restrict__`, `__builtin_*`, `strcasecmp`, `gmtime_r`, a header named like a standard one ignoring case, an include of another component. Also refused: conditions on the compiler or processor outside the four files above, the Windows macro names of section 14, anything that ends the process, an include whose name isn't literal, `@import` and `__has_include`, and, outside tests, threads, `<fstream>` and `fopen`, clocks and `random_device`. Exceptions are named in the script by file and rule (`common/Codec.cpp` for `systemRandom`). A file of a kind or in a place that the builds would skip is refused as well: only `.h` and `.cpp`, tests named `*Tests`, `.mm` only in `tests` and `tools`, scripts only in `tools`. It has a negative control for each, as `check_sdk_free.sh` has. `third_party` folders are left out: SoundTouch and Freeverb use `long` and stay unedited.
3. **Exports:** `nm -gU` on the linked Mac component must list no `jl::` name. Look at the linked file: in an object file `nm` also lists hidden names. (Tried with a small library: the namespace attribute in `Base.h` alone leaves none, templates included.) The Mac loader merges weak symbols of different bundles, so two components with different versions of `core/common` would otherwise share functions.
4. **Two files of one name:** the generator helper stops if two `.cpp` or `.mm` in one component have the same name, because the Xcode generators key files by name.
5. **Registered services:** a file that only registers an SDK service leaves no unresolved symbol when it's missing from the build. `shared/scripts/check_services.sh <component>` compares the class names in `nm -U <binary> | c++filt | grep 'service_factory_.*::instance_create'` with the list in `core/<component>/services.txt`, namespaces left out. The list is recorded from the component as it is before its first step. (The vtable of `service_impl…`, which an earlier version of this plan used, also exists for a class that is made with `service_new` and never registered. A class registered several times counts once, so the check misses one of several.)
6. **Stale projects:** `do_build` in `shared/scripts/lib.sh` fails if the Xcode project lacks a core source, so a build without `--regenerate` can't leave out a new file.

### Build files

- `core/CMakeLists.txt` adds every folder in `core/` that has a `CMakeLists.txt`. A component's folder without one may hold `services.txt` and nothing else: CMake, the project generators and `core_tests.sh` stop otherwise. Adding a component touches no shared file. Options: C++20, `-Wall -Wextra -Werror` / `/W4 /WX`, `/utf-8 /fp:precise /permissive- /Zc:__cplusplus`, `NOMINMAX WIN32_LEAN_AND_MEAN UNICODE _UNICODE`; `-ffp-contract=off` for DSP targets if step 1 of a component shows a difference without it.
- **Third-party code** gets targets of its own, without warnings as errors, and its headers are `SYSTEM` includes.
- **`assert` is on in both builds.** No Mac component defines `NDEBUG`, a CMake Release build does. The core targets, SoundTouch's included, therefore drop `NDEBUG` from the CMake flags, so that both platforms stop at the same input. Whether SoundTouch's asserts should stay on is question 4.
- **`core/<component>/fb2k` is a CMake `OBJECT` library**, not a static one: a linker skips objects of a static library that nothing refers to, and service factories are such objects.
- The SDK targets exist only when `cmake/fb2k_sdk.cmake` is loaded, that is, for Windows. On the Mac the component build compiles that layer.
- Build trees: `build/core-mac`, `build/core-win` in the worktree (ignored by git). The SDK's Windows libraries are built once in one place, in a folder named after the SDK, and found there; `FB2K_SDK_LIBS` names another place.
- **`shared/core_sources.rb`**, one helper for all 19 generators. It returns the `.cpp` of `core/common`, `core/fb2k`, `core/<component>`, `core/<component>/fb2k`, the `.cpp`/`.mm` of `shared/mac`, and the opt-in libraries, and adds `../../core` and `../../shared/mac` to the header search paths. Core files are compiled like the rest of the target, prefix header included: it's a setting of the target, and the generators have no flags per file. Hiding rests on the namespace attribute alone, which gate 3 checks; SDK exceptions cross bundles and need their type info visible, so the target gets no `-fvisibility=hidden`. Headers aren't added to the project, or Xcode's header map would find `Json.h` without its folder.
- **One definition of `FOOBAR2000_HAVE_CFG_VAR_LEGACY` per component.** It adds virtual functions to classes in the SDK's `cfg_var.h`, so two files that disagree on it have different layouts of one class. 17 components define it in the prefix header, which `fb2k` files get too. Playback Controls has no prefix header and defines it in `src/fb2k_sdk.h`: there the helper sets it as a preprocessor definition of the target. Intake leaves it undefined on purpose, and so does Windows.
- **`shared/scripts/core_tests.sh`**, sourced by every `run_tests.sh`. It runs the layer check, compiles the component's core files once into `build/tests/libcore.a` with that script's sanitizers, links it to the remaining Mac tests, and builds and runs `core/common/tests` and `core/<component>/tests`. So `build.sh` keeps gating on everything. What the scripts need for that:
  - **C++20.** `Base.h` needs it; 14 components compile all or nearly all tests as C++17 today, and so do `preview.sh` (Level Meter), `run_benchmark.sh` and `compare_shots.sh` (SimPlaylist). All go to `gnu++20`, the product's setting, in a commit of its own before anything moves.
  - **Include paths** for `core` and `shared/mac` in every test, preview and benchmark compile.
  - **An empty `Tests/` is fine if core has tests.** Ten scripts stop with "no tests discovered", and Shell's fails on the unmatched pattern. Core tests count as discovered; no tests in either place is still an error.
  - **Modules in either place.** Scripts that link `src/Core/<Module>` by name, and the `TEST_DEPS` lines in tests, take a file that has moved from `libcore.a`; a file in neither place is an error. Shell links all of `src/Core/*.cpp`: that list may be empty.
  - **Coverage** reports list `core/<component>` beside `src/Core`.
  - Scripts that list files one by one (Biography, Cloud Streamer, Plorg, Queue Manager, Scrobble, Tidal) are edited in the commit that moves the file.
- Both helpers only add search paths for a component without a `CMakeLists.txt` in its folder in `core/`. They go in once, in wave 0, and no later step edits a generator or the test hook, except to drop a source folder that has become empty.

### Tests

`core/common/tests/Check.h`: `CHECK(x)`, `CHECK_EQ(a, b)`, `CHECK_NEAR(a, b, tol)`, `TEST(name)`, and a `main` that runs all and returns non-zero on a failure. The counters are atomic, so lane tests can check on any thread, and a program that ends before all tests have run fails even with `exit(0)`. Nothing else; no test framework. One `FooTests.cpp` is one program. Fixtures lie in `core/<component>/tests/fixtures` and are found through `JL_FIXTURES`.

`core/common/tests/Fakes.h` has `ManualClock`, `ManualExecutor` (`runMain()`, `runLane(name)`, `advance(ms)`), `MemoryFiles` (can fail the nth call and turn unreachable), `FakeHttp`, `FakeProcesses`, `FixedTextMeasurer`.

The CMake Windows build also produces the tests. They run under Wine 11 on this Mac (tried in wave 0, section 19).

## 3. core/common

The blocks below are the headers. Together they pass a syntax check with Apple clang 21, Homebrew clang 23 and clang-cl against the Microsoft library; bodies aren't written. Names and signatures are binding; an implementer who needs another one asks the owner of `core/common`.

General conventions:

- Nothing throws across an interface. Failure is `Result<T>` or `optional`. `Status` success is `Status(std::monostate{})`.
- Interfaces are handed over as `std::shared_ptr` when a callback can outlive the call, else as a reference.
- Classes with a `count()` or a `put()` aren't thread-safe unless the comment says so.

### 3.1 Values and text

**`common/Base.h`**

```cpp
#pragma once
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <variant>
#include <vector>
// Every core header opens its namespace with these. The Mac loader merges weak symbols across bundles, so nothing in jl may be exported.
#if defined(_WIN32)
#define JL_HIDDEN
#else
#define JL_HIDDEN __attribute__((visibility("hidden")))
#endif
#define JL_BEGIN namespace jl JL_HIDDEN {
#define JL_END }
#define JL_COMPONENT_BEGIN(name) namespace jl JL_HIDDEN { namespace name JL_HIDDEN {
#define JL_COMPONENT_END } }

JL_BEGIN
using Bytes = std::vector<std::uint8_t>;
using ByteView = std::span<const std::uint8_t>;
using SharedBytes = std::shared_ptr<const Bytes>;      // stands in for a retained NSData

enum class ErrorKind { None, Cancelled, NotFound, Exists, Denied, NoSpace, Unreachable, Timeout, TooLarge, Malformed, Failed };
struct Error { ErrorKind kind = ErrorKind::None; int code = 0; std::string message; };   // code: errno, HTTP status or HRESULT, for the log only

template <class T> class Result {                       // std::expected is C++23
public:
    Result(T value) : v_(std::in_place_index<0>, std::move(value)) {}
    Result(Error error) : v_(std::in_place_index<1>, std::move(error)) {}
    explicit operator bool() const { return v_.index() == 0; }
    T& value() { return *std::get_if<0>(&v_); }         // caller has checked
    const T& value() const { return *std::get_if<0>(&v_); }
    const Error& error() const { return *std::get_if<1>(&v_); }
private:
    std::variant<T, Error> v_;
};
using Status = Result<std::monostate>;
JL_END
```

**`common/Text.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
namespace text {
// UTF-8 and UTF-16
bool isValidUtf8(std::string_view s);
std::string replaceInvalidUtf8(std::string_view s);                 // U+FFFD for each bad sequence
std::optional<std::u16string> toUtf16(std::string_view s);          // nullopt if invalid
std::string fromUtf16(std::u16string_view s);                       // lone surrogate becomes U+FFFD
std::size_t utf16Length(std::string_view s);                        // what -[NSString length] gives
std::size_t byteOffsetOfUtf16(std::string_view s, std::size_t units);   // never inside a character
std::string_view prefixUtf16(std::string_view s, std::size_t units);
std::size_t nextCharacter(std::string_view s, std::size_t at);      // composed character boundaries
std::size_t previousCharacter(std::string_view s, std::size_t at);

// Unicode. Tables are frozen from macOS (see "Text tables").
enum class Form { Composed, Decomposed };                           // NFC, NFD
std::string normalize(std::string_view s, Form form);
enum FoldFlags : unsigned { FoldCase = 1, FoldDiacritics = 2, FoldWidth = 4 };
std::string fold(std::string_view s, unsigned flags);               // stringByFoldingWithOptions:locale:nil
std::string lower(std::string_view s);
std::string upper(std::string_view s);
struct Match { std::size_t at, length; };                           // bytes of the haystack
std::optional<Match> find(std::string_view haystack, std::string_view needle, unsigned flags, std::size_t from = 0);   // rangeOfString:, normalization-aware
bool equalFolded(std::string_view a, std::string_view b, unsigned flags);
int compareNumeric(std::string_view a, std::string_view b, unsigned flags);   // digit runs as numbers, no locale

// Sets as Foundation has them
enum class TrimSet { Whitespace, WhitespaceAndNewlines, Ascii };
std::string_view trim(std::string_view s, TrimSet set = TrimSet::WhitespaceAndNewlines);
bool isWhitespace(char32_t c, TrimSet set);

// ASCII only, for keys, schemes, header names, extensions
char lowerAscii(char c);
std::string lowerAscii(std::string_view s);
bool equalsAsciiCase(std::string_view a, std::string_view b);
bool startsWithAsciiCase(std::string_view s, std::string_view prefix);

std::vector<std::string_view> split(std::string_view s, std::string_view separator);   // keeps empty parts
std::string join(std::span<const std::string> parts, std::string_view separator);
std::string replaceAll(std::string_view s, std::string_view from, std::string_view to);
std::string counted(std::int64_t n, std::string_view one, std::string_view many);      // "1 track", "3 tracks"

// Old encodings: Traktor files, tags
std::string fromLatin1(ByteView s);
std::string fromWindows1250(ByteView s);
}
JL_END
```

**`common/Numbers.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
namespace num {
// Whole input or nothing. No locale, no leading space, no plus sign.
std::optional<std::int64_t> parseInt(std::string_view s, int base = 10);
std::optional<std::uint64_t> parseUInt(std::string_view s, int base = 10);
std::optional<double> parseDouble(std::string_view s);
// What -integerValue and -doubleValue do: leading space skipped, longest prefix, 0 if none, saturating.
std::int64_t leadingInt(std::string_view s);
double leadingDouble(std::string_view s);
std::string fixed(double v, int decimals);            // "%.*f"
std::string significant(double v, int digits);        // "%.*g"
std::string shortest(double v);                       // fewest digits that read back the same
std::string hex(std::uint64_t v, int minDigits = 0);  // lower case
// Casting NaN or an out-of-range double to an integer is undefined; these are not.
std::int64_t toInt64(double v);                       // truncates, saturates, NaN is 0
std::int32_t clampToInt32(std::int64_t v);
}
JL_END
```

**`common/Json.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
// Behaves as NSJSONSerialization was measured to (simplaylist-core-1.md, "JSON").
class Json {
public:
    enum class Type { Null, Bool, Int, UInt, Double, String, Array, Object };
    struct Member;
    using Array = std::vector<Json>;
    using Object = std::vector<Member>;                // keeps the order of the text

    Json() = default;                                  // null
    static Json boolean(bool v);
    static Json integer(std::int64_t v);
    static Json number(double v);
    static Json string(std::string v);
    static Json array();
    static Json array(Array v);
    static Json object();
    static Json object(Object v);

    Type type() const { return type_; }
    bool isNumber() const { return type_ == Type::Int || type_ == Type::UInt || type_ == Type::Double; }
    // Strict: a bool is not a number, 1.0 is not an Int. nullopt on another type.
    std::optional<bool> asBool() const;
    std::optional<std::int64_t> asInt() const;
    std::optional<double> asDouble() const;            // Int, UInt, Double
    const std::string* asString() const;
    const Array* asArray() const;
    const Object* asObject() const;
    // As NSNumber does it: true is 1, a double truncates. For readers whose old code checked only for NSNumber.
    std::optional<std::int64_t> numberAsInt() const;
    std::optional<double> numberAsDouble() const;

    const Json* find(std::string_view key) const;      // nullptr if absent or not an object
    std::string stringOr(std::string_view key, std::string_view fallback = {}) const;
    std::int64_t intOr(std::string_view key, std::int64_t fallback) const;
    void set(std::string key, Json value);             // replaces in place, else appends
    bool erase(std::string_view key);
    void push(Json value);
    friend bool operator==(const Json&, const Json&);  // objects without regard to order

private:
    Type type_ = Type::Null;
    std::variant<std::monostate, bool, std::int64_t, std::uint64_t, double, std::string, std::shared_ptr<Array>, std::shared_ptr<Object>> v_;   // copy on write
    std::string numberText_;                           // as read, so an untouched number is written unchanged
};
struct Json::Member { std::string key; Json value; };

struct JsonReadOptions { std::size_t maxBytes = SIZE_MAX; int maxDepth = 512; bool allowFragment = false; };
Result<Json> parseJson(std::string_view text, const JsonReadOptions& options = {});

struct JsonWriteOptions {
    enum class Keys { AsStored, Bytes, Apple } keys = Keys::AsStored;   // Apple: case ignored, digit runs as numbers
    bool pretty = false;                                                // Apple's layout: "key" : value
    bool escapeSlashes = true;                                          // Foundation's default
};
std::string writeJson(const Json& value, const JsonWriteOptions& options = {});
JL_END
```

**`common/Codec.h`**

```cpp
#pragma once
#include "common/Base.h"
#include <array>
JL_BEGIN
using Sha256 = std::array<std::uint8_t, 32>;
using Md5 = std::array<std::uint8_t, 16>;
Sha256 sha256(ByteView data);
Md5 md5(ByteView data);                                // Last.fm signatures and cache names only
std::string hexLower(ByteView data);
std::string base64(ByteView data);
std::string base64Url(ByteView data);                  // no padding
std::optional<Bytes> decodeBase64(std::string_view s); // strict
std::optional<Bytes> decodeBase64Url(std::string_view s);
struct Fnv1a64 {                                       // low byte first for integers; stored in the group cache
    std::uint64_t state = 14695981039346656037ull;
    void add(ByteView data);
    void add(std::uint64_t value);
};
struct Uuid {
    std::array<std::uint8_t, 16> bytes{};              // text order, not the Windows GUID struct's
    static std::optional<Uuid> parse(std::string_view s);   // braces and either case accepted
    static Uuid random();
    std::string text(bool upper) const;
    auto operator<=>(const Uuid&) const = default;
};
void randomBytes(std::span<std::uint8_t> out);         // std::random_device: the OS source on both platforms
struct RandomSource { virtual ~RandomSource() = default; virtual std::uint64_t below(std::uint64_t bound) = 0; };   // shuffle, play router
RandomSource& systemRandom();
class LittleEndianReader {                             // bounds-checked; ok() turns false and stays so
public:
    explicit LittleEndianReader(ByteView data) : data_(data) {}
    std::uint8_t u8(); std::uint16_t u16(); std::uint32_t u32(); std::uint64_t u64(); float f32();
    ByteView take(std::size_t n);
    bool ok() const { return ok_; }
    std::size_t left() const { return data_.size(); }
private:
    ByteView data_; bool ok_ = true;
};
JL_END
```

**`common/Url.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
namespace url {
enum class Allowed { Unreserved, Query, QueryValue, Path, PathSegment, Host, User, Fragment, FormValue };   // the NSCharacterSet URL sets, plus RFC 3986 unreserved
std::string encode(std::string_view s, Allowed allowed);
std::optional<std::string> decode(std::string_view s);              // nullopt: bad escape or not UTF-8 (stringByRemovingPercentEncoding)
struct Parts { std::string scheme, user, host, path, query, fragment; std::optional<int> port; bool hasQuery = false; };   // still encoded
std::optional<Parts> split(std::string_view s);                     // RFC 3986
std::optional<Parts> splitLikeNSURL(std::string_view s);            // also encodes what NSURL has encoded since macOS 14
std::string compose(const Parts& p);
using Query = std::vector<std::pair<std::string, std::optional<std::string>>>;
Query parseQuery(std::string_view query);                           // decoded, order and repeats kept
std::string composeQuery(const Query& q, Allowed valueSet = Allowed::QueryValue);
std::optional<std::string> resolve(std::string_view base, std::string_view reference);   // redirects
std::string fileUrl(std::string_view absolutePath);
std::optional<std::string> pathOfFileUrl(std::string_view s);
struct IpAddress { bool v6 = false; std::uint8_t bytes[16]{}; };
std::optional<IpAddress> parseIp(std::string_view s);               // what inet_pton accepts, embedded NUL refused
}
JL_END
```

**`common/Path.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
namespace path {
// Text only: never touches the disk. Style is an argument, so Windows rules are tested on the Mac.
enum class Style { Posix, Windows };
#if defined(_WIN32)
inline constexpr Style kNative = Style::Windows;
#else
inline constexpr Style kNative = Style::Posix;
#endif
std::string root(std::string_view p, Style s = kNative);            // "/", "C:\", "\\server\share\", or empty
bool isAbsolute(std::string_view p, Style s = kNative);
std::string normalize(std::string_view p, Style s = kNative);       // ".", "..", doubled separators
std::string join(std::string_view base, std::string_view child, Style s = kNative);
std::string_view fileName(std::string_view p, Style s = kNative);
std::string_view stem(std::string_view p, Style s = kNative);
std::string_view extension(std::string_view p, Style s = kNative);  // no dot
std::string parent(std::string_view p, Style s = kNative);
std::vector<std::string_view> components(std::string_view p, Style s = kNative);
bool isWithin(std::string_view p, std::string_view folder, Style s = kNative);   // whole components
struct NameRules { char replacement = '_'; std::size_t maxBytes = 255; bool windowsReserved = false; };   // CON, trailing dot
std::string safeFileName(std::string_view name, const NameRules& rules);
// foobar2000 locations: "file://" + a plain path, not a URL, no percent escapes
std::optional<std::string> fromFb2k(std::string_view location);
std::string toFb2k(std::string_view p);
}
JL_END
```

**`common/DateTime.h`**

```cpp
#pragma once
#include "common/Base.h"
#include <chrono>
JL_BEGIN
using WallTime = std::chrono::sys_time<std::chrono::microseconds>;
using MonoTime = std::chrono::duration<std::int64_t, std::nano>;   // since an arbitrary start; compare only within one clock
using Millis = std::chrono::milliseconds;
struct Date { int year = 0, month = 0, day = 0; auto operator<=>(const Date&) const = default; };
struct CivilTime { Date date; int hour = 0, minute = 0, second = 0; };
CivilTime utcCivil(WallTime t);                                    // replaces gmtime_r
WallTime fromUtc(const CivilTime& c);
std::int64_t dayNumber(Date d);
Date dateOfDayNumber(std::int64_t n);
std::optional<Date> parseDate(std::string_view s);                 // YYYY, YYYY-MM, YYYY-MM-DD; missing parts are 0
std::optional<WallTime> parseIso8601(std::string_view s);
std::string iso8601(WallTime t, int fractionDigits = 0);
double unixSeconds(WallTime t);
WallTime fromUnixSeconds(double s);                                // saturates
double cocoaSeconds(WallTime t);                                   // since 2001, for old files
std::string clockLength(double seconds);                           // "3:07", "1:02:03"

struct Clock {
    virtual ~Clock() = default;
    virtual WallTime wall() const = 0;
    virtual MonoTime awake() const = 0;                            // stops in sleep: CACurrentMediaTime, dispatch_time
    virtual MonoTime continuous() const = 0;                       // counts sleep
};
struct LocalCalendar {                                             // time zone rules come from the system
    virtual ~LocalCalendar() = default;
    virtual CivilTime local(WallTime t) const = 0;
    virtual WallTime startOfDay(Date d) const = 0;
    virtual std::string displayDate(WallTime t) const = 0;         // in the user's format
};
JL_END
```

### 3.2 Work and containers

**`common/Executor.h`**

```cpp
#pragma once
#include "common/DateTime.h"
#include <atomic>
JL_BEGIN
using Task = std::function<void()>;
enum class Priority { UserInitiated, Default, Utility, Background };
class TimerToken {                                                 // cancels when destroyed; move only
public:
    TimerToken() = default;
    explicit TimerToken(Task cancel) : cancel_(std::move(cancel)) {}
    TimerToken(TimerToken&& o) noexcept : cancel_(std::exchange(o.cancel_, nullptr)) {}
    TimerToken& operator=(TimerToken&& o) noexcept { if (this != &o) { reset(); cancel_ = std::exchange(o.cancel_, nullptr); } return *this; }
    ~TimerToken() { reset(); }
    void reset() { if (auto c = std::exchange(cancel_, nullptr)) c(); }
    explicit operator bool() const { return static_cast<bool>(cancel_); }
private:
    Task cancel_;
};
struct Lane {                                                      // starts tasks in order; serial unless made wider
    virtual ~Lane() = default;
    virtual void post(Task t) = 0;
    virtual void runAndWait(Task t) = 0;                           // serial lanes only
    [[nodiscard]] virtual TimerToken after(Millis delay, Task t) = 0;   // on this lane; does not advance in sleep
    virtual void dropPending() = 0;                                // tasks that haven't started; a running one looks at its CancelToken
    virtual void suspend() = 0; virtual void resume() = 0;         // holds tasks that haven't started
    virtual bool waitIdle(Millis limit) = 0;                       // false: time ran out
};
enum class WhileTracking { Fire, Wait };                           // Wait: not while a menu is open or the mouse drags a control, but right after
struct Executor {
    virtual ~Executor() = default;
    virtual bool onMain() const = 0;
    virtual void postMain(Task t) = 0;                             // in order, never inline, also while a menu or modal window is open
    virtual void post(Priority p, Task t) = 0;                     // any order
    virtual std::shared_ptr<Lane> makeLane(std::string name, Priority p, int width = 1) = 0;        // width: tasks at once
    [[nodiscard]] virtual TimerToken after(Millis delay, Task onMain, WhileTracking w = WhileTracking::Fire) = 0;                       // does not advance in sleep
    [[nodiscard]] virtual TimerToken every(Millis interval, Millis tolerance, Task onMain, WhileTracking w = WhileTracking::Fire) = 0;  // the same
    [[nodiscard]] virtual TimerToken atWall(WallTime when, Task onMain) = 0;                         // passed during sleep: fires on waking
    virtual void parallelFor(std::size_t n, const std::function<void(std::size_t)>& body) = 0;
};
class CancelToken {
public:
    CancelToken() : flag_(std::make_shared<std::atomic<bool>>(false)) {}
    void cancel() const { flag_->store(true); }
    bool cancelled() const { return flag_->load(); }
private:
    std::shared_ptr<std::atomic<bool>> flag_;
};
class LifeToken {                                                  // stands in for a weak self in a callback; main thread only
public:
    template <class F> auto guard(F f) const { return [w = std::weak_ptr<char>(alive_), f = std::move(f)](auto&&... a) mutable { if (w.lock()) f(std::forward<decltype(a)>(a)...); }; }
    void renew() { alive_ = std::make_shared<char>(); }            // drops every callback handed out so far
private:
    std::shared_ptr<char> alive_ = std::make_shared<char>();
};
JL_END
```

**`common/ShutdownGate.h`**

```cpp
#pragma once
#include "common/DateTime.h"
#include <condition_variable>
#include <mutex>
JL_BEGIN
struct PlainGateLock { using Mutex = std::mutex; using Lock = std::unique_lock<std::mutex>; };   // SimPlaylist's probe passes a timed one
template <class Traits = PlainGateLock> class BasicShutdownGate {
public:
    class Entry { public: Entry(Entry&&) noexcept; ~Entry(); explicit operator bool() const; private: friend class BasicShutdownGate; explicit Entry(BasicShutdownGate* g) : gate_(g) {} BasicShutdownGate* gate_ = nullptr; };
    [[nodiscard]] Entry enter();                                   // false once shutdown has begun
    bool isShuttingDown() const;
    void beginShutdown();
    bool pauseUnlessClosing(Millis time);
    std::size_t waitForDrain(Millis limit);                        // entries still inside
    bool hasTimedOut() const;
private:
    mutable typename Traits::Mutex mutex_; std::condition_variable_any changed_; std::size_t inside_ = 0; bool closing_ = false, timedOut_ = false;
};
using ShutdownGate = BasicShutdownGate<>;
template <class T> class GateHeld;                                 // leaks its value on purpose if the wait ran out
JL_END
```

**`common/Observers.h`**

```cpp
#pragma once
#include "common/Base.h"
#include <algorithm>
JL_BEGIN
// Main thread. A callback may add or remove observers, itself included.
template <class... Args> class ObserverList {
public:
    using Callback = std::function<void(Args...)>;
    class Token { public: Token() = default; Token(Token&& o) noexcept = default; Token& operator=(Token&& o) noexcept { if (this != &o) { reset(); life_ = std::move(o.life_); } return *this; } ~Token() { reset(); } void reset() { if (life_) { *life_ = false; life_.reset(); } }
    private: friend class ObserverList; explicit Token(std::shared_ptr<bool> l) : life_(std::move(l)) {} std::shared_ptr<bool> life_; };
    [[nodiscard]] Token add(Callback cb) { auto life = std::make_shared<bool>(true); items_.push_back({life, std::make_shared<Callback>(std::move(cb))}); return Token(life); }
    void notify(Args... args) {
        std::erase_if(items_, [](const Item& i) { return !*i.life; });
        auto now = items_;                                         // added during the call: told next time
        for (auto& i : now) if (*i.life) (*i.callback)(args...);
    }
private:
    struct Item { std::shared_ptr<bool> life; std::shared_ptr<Callback> callback; };
    std::vector<Item> items_;
};
JL_END
```

**`common/Collections.h`**

```cpp
#pragma once
#include "common/DateTime.h"
JL_BEGIN
class IndexSet {                                                   // sorted ranges, as NSIndexSet
public:
    struct Range { std::int64_t begin, end; bool operator==(const Range&) const = default; };
    void add(Range r); void remove(Range r); void clear();
    bool contains(std::int64_t i) const; bool contains(Range r) const; bool intersects(Range r) const;
    bool empty() const; std::int64_t count() const;
    std::optional<std::int64_t> first() const, last() const;
    std::optional<std::int64_t> after(std::int64_t i) const, before(std::int64_t i) const;
    void shift(std::int64_t from, std::int64_t by);                // shiftIndexesStartingAtIndex:by:
    std::span<const Range> ranges() const;
    bool operator==(const IndexSet&) const = default;
private:
    std::vector<Range> ranges_;
};
template <class Key, class Value, class Hash = std::hash<Key>> class BoundedCache {   // least recently used goes first; not thread-safe
public:
    BoundedCache(std::size_t maxCount, std::size_t maxCost);       // 0: no limit
    void put(const Key& k, Value v, std::size_t cost = 0);
    const Value* get(const Key& k);                                // counts as a use
    const Value* peek(const Key& k) const;
    void erase(const Key& k); void clear();
    std::size_t count() const, cost() const;
};
class TokenBucket {                                                // one implementation for the three RateLimiter copies
public:
    TokenBucket(double perSecond, double burst, WallTime now);     // wall time, as all copies use: set back, it refills nothing until the clock has caught up
    bool tryTake(WallTime now);
    Millis waitFor(WallTime now) const;
};
class ByteQueue {                                                  // bounded buffer between a download and a decoder
public:
    explicit ByteQueue(std::size_t capacity);
    bool push(ByteView data, const std::function<bool()>& aborted);
    std::size_t pop(std::span<std::uint8_t> out, const std::function<bool()>& aborted);
    void finish(Error error = {});
};
JL_END
```

### 3.3 Geometry, colour, drawing, input

**`common/Geometry.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
// Points. double, because CGFloat is. x to the right; y runs as in the component's view today (section 4, "Origin").
// right() and bottom() are the far edges: in a view with y up, bottom() is the upper one.
struct Point { double x = 0, y = 0; bool operator==(const Point&) const = default; };
struct Size { double w = 0, h = 0; bool operator==(const Size&) const = default; };
struct Rect {
    double x = 0, y = 0, w = 0, h = 0;
    double right() const { return x + w; }
    double bottom() const { return y + h; }
    bool empty() const { return !(w > 0 && h > 0); }                                  // NSIsEmptyRect
    bool contains(Point p) const { return p.x >= x && p.x < right() && p.y >= y && p.y < bottom(); }   // NSPointInRect, flipped
    Rect inset(double dx, double dy) const { return {x + dx, y + dy, w - 2 * dx, h - 2 * dy}; }
    bool operator==(const Rect&) const = default;
};
bool intersects(const Rect& a, const Rect& b);
Rect intersection(const Rect& a, const Rect& b);                                      // empty is {0,0,0,0}
Rect unite(const Rect& a, const Rect& b);
double hairline(double scale);                                                        // 1 / scale
double snap(double v, double scale); double snapDown(double v, double scale); double snapUp(double v, double scale);
Rect aspectFit(Size image, const Rect& box); Rect aspectFill(Size image, const Rect& box);

struct PathSegment { enum class Kind { Move, Line, Cubic, Close } kind; Point a, b, c; };   // Cubic: two control points, then the end
using Path = std::vector<PathSegment>;
struct Shape {                                                                        // rounded rectangles and ellipses stay what they are, so CoreGraphics builds the same curves as today
    enum class Kind { Rect, Rounded, Ellipse, Path } kind = Kind::Rect;
    Rect rect; double radius = 0; Path path;
    static Shape of(const Rect& r) { return {Kind::Rect, r, 0, {}}; }
    static Shape rounded(const Rect& r, double radius) { return {Kind::Rounded, r, radius, {}}; }
    static Shape ellipse(const Rect& r) { return {Kind::Ellipse, r, 0, {}}; }
    static Shape of(Path p) { return {Kind::Path, {}, 0, std::move(p)}; }
};
JL_END
```

**`common/Colour.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
struct Rgba { float r = 0, g = 0, b = 0, a = 1; bool operator==(const Rgba&) const = default; };   // not premultiplied
enum class ColourSpace { Srgb, DisplayP3 };
struct Colour { Rgba value; ColourSpace space = ColourSpace::Srgb; bool operator==(const Colour&) const = default; };
Rgba toSrgb(const Colour& c);                                      // unclamped
Rgba clamped(Rgba c);
struct Argb { std::uint32_t value = 0; Rgba rgba() const; static Argb from(Rgba c); };   // stored settings
struct Hsb { float h = 0, s = 0, b = 0; };
Hsb toHsb(Rgba c); Rgba fromHsb(Hsb c, float alpha = 1);
Rgba mix(Rgba a, Rgba b, float t);
double luminance(Rgba c); double contrast(Rgba a, Rgba b);
Rgba readableOn(Rgba background, Rgba wanted, double minContrast);

// What the system or the host theme decides. Core names a role, the platform gives the colour.
enum class Role { Background, AlternateBackground, Text, SecondaryText, TertiaryText, Highlight, HighlightText, InactiveHighlight, Separator, Accent, Glass, HeaderBackground };
struct Paint { std::variant<Role, Colour> source = Role::Text; double alpha = 1; };   // alpha multiplies the colour's own, unrounded
enum class FontRole { Body, BodyMedium, Small, Header, Title, Monospaced };
struct Font {
    FontRole role = FontRole::Body;
    double size = 0;                                               // 0: the role's own
    int weight = 0;                                                // 0: the role's own; else 400 regular, 500 medium, 600 semibold, 700 bold
    bool italic = false, fixedDigits = false;                      // fixedDigits: monospacedDigitSystemFontOfSize:weight:
    double shrunkFrom = 0;                                         // set if text was fitted: the face is made at this size, then resized, as today
    bool operator==(const Font&) const = default;
};
JL_END
```

**`common/Drawing.h`**

```cpp
#pragma once
#include "common/Colour.h"
#include "common/Geometry.h"
JL_BEGIN
struct TextMetrics { double width = 0, height = 0, ascent = 0, descent = 0, lineHeight = 0, capHeight = 0; };   // width and height: what sizeWithAttributes: gives
struct TextSpan { double x = 0, width = 0; };
struct TextMeasurer {
    virtual ~TextMeasurer() = default;
    virtual TextMetrics measure(std::string_view text, const Font& font) = 0;
    virtual TextSpan span(std::string_view text, const Font& font, std::size_t from, std::size_t to) = 0;   // byte offsets
    virtual std::string truncated(std::string_view text, const Font& font, double maxWidth) = 0;            // tail cut, ellipsis included
    virtual double wrappedHeight(std::string_view text, const Font& font, double width, int maxLines) = 0;  // 0 lines: no limit
};
enum class Align { Left, Centre, Right };
struct Stroke { enum class Cap { Butt, Round }; double width = 1; Cap cap = Cap::Butt; std::vector<double> dash = {}; };
struct Gradient {
    bool radial = false; Point from, to; double radius = 0;        // radial: from the centre `from` out to `radius`
    std::vector<std::pair<double, Colour>> stops;
    bool extendStart = false, extendEnd = false;                   // go on with the first or last colour
};
struct Shadow { double dx = 0, dy = 0, blur = 0; Colour colour; };  // the numbers CGContextSetShadowWithColor gets today: it ignores the transform, so they aren't points
// Only Level Meter and Vectorscope draw through this. Lists, grids and headers hand the platform a plan instead.
struct Canvas {
    virtual ~Canvas() = default;
    virtual void fill(const Shape& s, const Paint& p, const Shadow* shadow = nullptr) = 0;
    virtual void stroke(const Shape& s, const Paint& p, const Stroke& how, const Shadow* shadow = nullptr) = 0;   // a path with several parts is one stroke: crossings aren't blended twice
    virtual void gradient(const Gradient& g) = 0;                  // fills the current clip
    virtual void text(std::string_view s, Point corner, const Font& font, const Paint& p) = 0;   // the corner of the measured box with the smallest x and y, as drawAtPoint:
    virtual void pushClip(const Shape& s) = 0; virtual void pushOffset(Point by) = 0; virtual void pop() = 0;
};
struct Image { int width = 0, height = 0; bool premultiplied = true; SharedBytes rgba; };   // 8-bit sRGB, rows top down, no padding
struct ImageCodec {
    virtual ~ImageCodec() = default;
    virtual Result<Size> readSize(ByteView file) = 0;
    virtual Result<Image> decode(ByteView file, int maxSide) = 0;  // orientation applied, scaled while decoding
    virtual Result<Bytes> encodeJpeg(const Image& image, double quality) = 0;
    virtual Result<Bytes> encodePng(const Image& image) = 0;       // Biography's image cache, covers with transparency
};
struct ArtPalette { std::vector<Rgba> colours; Rgba average; };
ArtPalette paletteOf(const Image& image, int count);
JL_END
```

**`common/Input.h`**

```cpp
#pragma once
#include "common/Geometry.h"
JL_BEGIN
enum Modifier : unsigned { ModShift = 1, ModPrimary = 2, ModAlt = 4, ModMacControl = 8 };   // Primary: Cmd on Mac, Ctrl on Windows
enum class Key { None, Up, Down, Left, Right, PageUp, PageDown, Home, End, Return, Escape, Tab, Space, Delete, Backspace, F2, Character };
struct KeyInput { Key key = Key::None; std::string text; unsigned modifiers = 0; bool repeat = false; };
struct PointerInput { Point at; unsigned modifiers = 0; int clicks = 1; bool secondary = false; };
struct WheelInput { double dx = 0, dy = 0; bool precise = false, momentum = false; unsigned modifiers = 0; };
enum class Cursor { Arrow, ResizeColumn, Hand, Text, Grab, Grabbing, ResizeBottomLeft, ResizeBottomRight };

struct MenuItem { enum class Kind { Command, Separator, Submenu, Heading } kind = Kind::Command; int id = 0; std::string title; bool enabled = true, checked = false, mixed = false; std::vector<MenuItem> children; };
struct DropFormat { std::string name; Bytes data; };               // the entities in shared/jl_pasteboard.h, same keys on both platforms
struct Prompt { std::string title, message; std::vector<std::string> buttons; int cancel = -1; bool warning = false; };
struct Prompts { virtual ~Prompts() = default; virtual void ask(Prompt p, std::function<void(int button)> onMain) = 0; };
JL_END
```

**`common/RealFft.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
// The contract is vDSP_fft_zrip's: forward gives twice the DFT, bin 0 holds DC in real and Nyquist in imaginary, inverse is unscaled.
template <class T> class RealFft {                                 // float and double
public:
    explicit RealFft(int log2Size); ~RealFft();
    RealFft(const RealFft&) = delete; RealFft& operator=(const RealFft&) = delete;
    int size() const;
    void forward(const T* in, T* re, T* im);                       // size/2 bins
    void inverse(const T* re, const T* im, T* out);
private:
    struct Impl; std::unique_ptr<Impl> impl_;                      // vDSP on the Mac, our own radix-2 split transform elsewhere
};
JL_END
```

### 3.4 Smaller shared parts

These are moved, not designed, so they need no sketch. Each keeps its present function names in `jl`.

| Header | Comes from |
|---|---|
| `common/PlayRouterCore.h` | `shared/JLPlayRouterCore.h`; its hidden inline `v1` namespace stays |
| `common/LinkPaths.h` | pure parts of `shared/jl_link_paths_core.h`, `jl_link_paths.h` |
| `common/SourceTypes.h` | row, error and link types that `jl_source_api.h` and `jl_source_contract.h` share |
| `common/DragEntities.h` | the entity reader and writer in `shared/jl_pasteboard.h`, on `Json` |
| `common/UiMetrics.h` | numbers in `shared/UIStyles.h` |
| `common/VisualTheme.h` | the P3 table entry type of the five visualisers and `shared/ThemeColor.h` |
| `common/DependencyGate.h` | rules in `shared/jl_dependency` (the installer stays Mac) |
| `common/PlainText.h` | HTML entities and tag stripping, as Biography and Scrobble need them |

A title format script, an XML check and a QR code are each one function handed to the one class that needs it: `std::function<std::string(std::string_view script)>`, `std::function<Status(ByteView)>`, `std::function<Image(std::string_view)>`.

### 3.5 Text tables

Case folding, diacritics, width, normalization and composed characters need Unicode tables. They're generated by `core/common/tools/make_text_tables.mm`, which asks Foundation and CoreFoundation on this Mac for every code point, and are committed as `core/common/TextTables.cpp` with the macOS version in its first line. Result: Windows matches what the Mac gives now, and stored keys that were folded (Tidal, Scrobble, Intake) stay valid.

- A Mac-only test compares the functions with Foundation on every code point and on 100,000 random strings.
- Today the result follows the user's macOS. With a frozen table, characters added to Unicode later than that system may fold differently from before. Accepted; it affects only new characters.
- Sorting for display (`localizedStandardCompare:`) stays native through an injected comparison; core has only `compareNumeric`.

### 3.6 Third-party code

| Code | Version, licence | Where | Mac |
|---|---|---|---|
| SQLite amalgamation | 3.55.0, public domain | `core/third_party/sqlite`, Windows only | system `libsqlite3`, as now |
| zlib | 1.4, zlib licence | `core/third_party/zlib`, Windows only | system `libz`, as now |
| SoundTouch, Freeverb | the copies in Effects DSP, unedited (LGPL 2.1; public domain) | `core/effects_dsp/third_party` | the same files |
| QR-Code-generator (Nayuki) | 1.8.0, MIT | `windows/remote` | Core Image, as now |
| ONNX Runtime | 1.32.0, MIT | `windows/bpm`, only if the network is wanted there | Core ML, as now |

Our own instead of a library: JSON (no library gives Apple's number, order and duplicate-key behaviour, and unknown fields must survive a save), Unicode tables (same reason), SHA-256, MD5, Base64, FNV-1a, FFT for Windows. Each is small and tested against the system's on the Mac. Windows' own `winsqlite3` isn't used: its version depends on the system, and Wine here has none.

## 4. Choices behind the headers

- **`Json`**: two readers of one value. `asInt` is strict, `numberAsInt` accepts what `NSNumber` did. When porting, look at the old check: `isKindOfClass:NSNumber.class` alone means `numberAs…`.
- **`Rect` is `double`** because `CGFloat` is. Results are then identical on arm64.
- **`Executor` on the Mac stays on libdispatch.** Both it and `fb2k::inMainThread` keep order among their own calls, but nothing orders one against the other. So a call keeps the queue it uses today: `dispatch_async` becomes `postMain`, `fb2k::inMainThread` stays as it is in the SDK layer.
- **Timers don't advance in sleep** (`DISPATCH_TIME_NOW` doesn't). The few that use `dispatch_walltime` (Intake's activity hub and auto scan) use `atWall`: a deadline checked by an ordinary timer would be late after waking, which the hub's comment names as the fault it avoids.
- **Timers and tracking.** `dispatch_after` on the main queue and timers in the common modes become `Fire`. `scheduledTimer…` and `performSelector:afterDelay:` without modes run in the default mode only and become `Wait`: Shell saves widths and fold height this way, once the drag has ended. Look at each one; both kinds exist side by side in SimPlaylist.
- **Delays on a global queue** (Tidal's retries) are `after` on a lane.
- **Origin.** Core keeps the direction of y that a component's view has today, so its layout code and tests move unchanged. y up: the panels of Vectorscope, Spectrum, Spectrogram and Waveform Seekbar, Biography's views, and Playback Controls' classic view, stacked view and volume slider. y down: SimPlaylist's views, Album Art, Scrobble, Level Meter, Playback Controls' track text, and all preferences pages. A view not named here: look for `isFlipped`; without it, y is up. On the Mac nothing is flipped, as the view already runs that way. On Windows one place per component does it: the `Canvas` adapter, which is told the direction and height, or the function that turns a plan's numbers into pixels, with the same function reversed for the mouse.
- **`LifeToken`** replaces weak self on the main thread. For work on lanes use `std::enable_shared_from_this` and a `weak_ptr`.
- **Exceptions**: every callback foobar2000 calls into goes through `guarded`.

## 5. Platform services

**`common/Files.h`**

```cpp
#pragma once
#include "common/Codec.h"
#include "common/DateTime.h"
JL_BEGIN
// Paths are UTF-8. "Unreachable" is a share that has gone, and never means "the file is not there".
struct FileInfo { enum class Type { File, Folder, Link, Other } type = Type::File; std::uint64_t size = 0; WallTime modified{}; std::uint64_t volume = 0, id = 0; bool hidden = false, readOnly = false; };
struct FolderEntry { std::string name; FileInfo info; };
struct WriteOptions { bool atomic = true; bool privateToUser = false; bool createNew = false; bool flush = false; std::optional<WallTime> modified = {}; };   // modified: set before the rename
struct Files {
    virtual ~Files() = default;
    virtual Result<Bytes> read(const std::string& path, std::uint64_t maxBytes = UINT64_MAX) = 0;            // TooLarge above the cap
    virtual Result<Bytes> readRange(const std::string& path, std::uint64_t offset, std::size_t length) = 0;
    virtual Status write(const std::string& path, ByteView data, const WriteOptions& options = {}) = 0;
    virtual Status append(const std::string& path, ByteView data) = 0;
    virtual Status writeAt(const std::string& path, std::uint64_t offset, ByteView data) = 0;                  // in place, an existing file only (the art store's flag byte)
    virtual Result<FileInfo> stat(const std::string& path, bool followLink = true) = 0;
    virtual Result<std::string> linkTarget(const std::string& path) = 0;
    virtual Result<std::vector<FolderEntry>> list(const std::string& folder) = 0;                            // unsorted
    virtual Status makeFolder(const std::string& path, bool parents, bool privateToUser = false) = 0;
    virtual Status rename(const std::string& from, const std::string& to, bool replace) = 0;
    virtual Status copy(const std::string& from, const std::string& to) = 0;                                 // a clone where the disk has them
    virtual Status remove(const std::string& path) = 0;                                                      // a file or an empty folder
    virtual Status removeTree(const std::string& path) = 0;                                                  // never follows links
    virtual Status setModified(const std::string& path, WallTime t) = 0;
    virtual Result<std::uint64_t> freeSpace(const std::string& path) = 0;
    virtual Result<std::string> realPath(const std::string& path) = 0;
};
struct Folders { virtual ~Folders() = default; virtual std::string profile() const = 0, cache() const = 0, temporary() const = 0, home() const = 0, componentResources() const = 0; };
struct MountInfo { std::string root, name, source; std::optional<Uuid> id; bool network = false; };
struct Volumes { virtual ~Volumes() = default; virtual std::vector<MountInfo> mounts() = 0; };
struct FolderChange { std::uint64_t sequence = 0; std::string path; bool rescan = false; };                  // rescan: events were lost. sequence: FSEvents' id; on Windows a counter of this run, never stored
struct FolderWatcher { virtual ~FolderWatcher() = default; };                                                // stops when destroyed
struct FolderWatchers { virtual ~FolderWatchers() = default; virtual Result<std::unique_ptr<FolderWatcher>> watch(std::vector<std::string> folders, Millis latency, std::uint64_t since, std::function<void(std::vector<FolderChange>)> onMain) = 0; };   // since 0: from now. Otherwise what came after it is replayed; Windows can't and reports one rescan per folder
JL_END
```

**`common/Http.h`**

```cpp
#pragma once
#include "common/Executor.h"
JL_BEGIN
using Headers = std::vector<std::pair<std::string, std::string>>;  // names compare without ASCII case
struct Redirect { std::string url; Headers headers; bool follow = true; };
struct HttpRequest {
    std::string method = "GET", url; Headers headers; Bytes body;
    Millis idleTimeout{60000}, totalTimeout{0};                    // 0: none
    std::uint64_t maxBytes = UINT64_MAX;                           // beyond it: TooLarge
    std::function<void(Redirect& next)> onRedirect;                // may refuse or change headers; empty: follow. If the host differs from the first request's, Authorization and Cookie are gone before it is called
    std::function<void(std::uint64_t done, std::optional<std::uint64_t> total)> progress;   // any thread
    std::function<bool(ByteView)> sink;                            // if set, body arrives here; false stops
};
struct HttpResponse { int status = 0; Headers headers; std::string finalUrl; Bytes body; };   // any status is a response, not an error
using HttpDone = std::function<void(Result<HttpResponse>)>;        // exactly once, any thread, never inside send; Cancelled is its own kind
struct HttpClientOptions { std::string userAgent; int connectionsPerHost = 0; bool cookies = false, diskCache = false; };
struct HttpClient {
    virtual ~HttpClient() = default;
    virtual void send(HttpRequest request, CancelToken cancel, HttpDone done) = 0;
    virtual Result<HttpResponse> sendAndWait(HttpRequest request, const std::function<bool()>& aborted) = 0;   // decoder threads; aborted is polled
};
std::string_view header(const Headers& h, std::string_view name);
struct Reachability { virtual ~Reachability() = default; virtual bool online() const = 0; virtual TimerToken onChange(Task onMain) = 0; };
JL_END
```

**`common/Process.h`**

```cpp
#pragma once
#include "common/Executor.h"
JL_BEGIN
struct ProcessId { std::uint64_t pid = 0, startTime = 0; bool operator==(const ProcessId&) const = default; };   // a pid alone is reused
struct ProcessSpec {                                               // ends with foobar2000; not for commands that write the user's files
    std::string program; std::vector<std::string> arguments;       // the Windows adapter quotes them
    std::vector<std::pair<std::string, std::string>> environment;  // added to the inherited one
    std::string workingFolder;
    std::size_t maxOutput = SIZE_MAX; Millis timeLimit{0}, killAfter{0};   // killAfter: grace between asking and killing
    std::function<void(std::string_view line)> onLine;             // standard output, complete lines, on one lane
};
struct ProcessResult { int exitCode = 0; bool signalled = false, timedOut = false, cancelled = false, truncated = false; std::string output, errors; };
struct RunningProcess { virtual ~RunningProcess() = default; virtual ProcessId id() const = 0; virtual void terminateTree() = 0; };   // process group; job object
struct Processes {
    virtual ~Processes() = default;
    virtual Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) = 0;
    virtual bool isAlive(ProcessId id) = 0;
    virtual std::optional<std::string> findProgram(std::string_view name) = 0;
};
JL_END
```

**`common/Settings.h`**

```cpp
#pragma once
#include "common/Observers.h"
JL_BEGIN
// Keys are the full stored keys, prefix included, exactly as today.
struct SettingsStore {
    virtual ~SettingsStore() = default;
    virtual std::int64_t getInt(const std::string& key, std::int64_t fallback) = 0;
    virtual double getFloat(const std::string& key, double fallback) = 0;
    virtual bool getBool(const std::string& key, bool fallback) = 0;
    virtual std::string getString(const std::string& key, const std::string& fallback) = 0;
    virtual Bytes getBlob(const std::string& key) = 0;
    virtual void setInt(const std::string& key, std::int64_t v) = 0;
    virtual void setFloat(const std::string& key, double v) = 0;
    virtual void setBool(const std::string& key, bool v) = 0;
    virtual void setString(const std::string& key, const std::string& v) = 0;
    virtual void setBlob(const std::string& key, ByteView v) = 0;
    virtual void erase(const std::string& key) = 0;
    virtual std::vector<std::string> keys(const std::string& prefix) = 0;
    virtual void transaction(const std::function<void()>& body) = 0;
    virtual void flush() = 0;
    enum class Presence { Present, Absent, Unreadable };           // Unreadable: do not write a default over it
    virtual Presence presence(const std::string& key) = 0;
};
struct SecretStore { virtual ~SecretStore() = default; virtual Result<std::string> load(const std::string& name) = 0; virtual Status save(const std::string& name, const std::string& secret) = 0; virtual Status erase(const std::string& name) = 0; };
std::unique_ptr<SettingsStore> makeMemorySettings();               // tests

// One per component. Told at once, on the main thread, after the writes; a page ignores its own changes by the sender.
struct SettingsChange { const void* sender = nullptr; std::vector<std::string> keys; };   // no keys: anything
using SettingsChanged = ObserverList<const SettingsChange&>;

// A preferences page as data. Labels, ranges and rules are in core, controls are native.
struct SettingRow {
    enum class Kind { Heading, Note, Toggle, Choice, Slider, Integer, Text, Colour, Folder, Button } kind = Kind::Heading;
    std::string id, label, help, unit;
    std::string key; double fallback = 0; std::string textFallback;   // empty key: nothing stored
    double low = 0, high = 1, step = 0; int decimals = 0;
    bool wholeSteps = false;                                       // how a slider rounds: to the nearest step, or cut (Vectorscope)
    std::vector<std::pair<std::int64_t, std::string>> choices;     // the number is what is stored, a tag or an index as today
    // Asked again after every change. Empty: visible, enabled, no note, low <= v <= high, fixed(v, decimals) and the unit.
    std::function<bool(SettingsStore&)> visible, enabled;
    std::function<std::string(SettingsStore&)> note;               // shown in place of the value while disabled
    std::function<bool(SettingsStore&, double)> accepts;
    std::function<std::string(double)> format;
    std::function<void(SettingsStore&, double)> write;             // if one control writes more than its key (crossovers, theme)
};
JL_END
```

**`common/Log.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
struct Log { virtual ~Log() = default; virtual void line(std::string_view text) = 0; };   // any thread; the fb2k one adds the component's prefix
JL_END
```

**`common/Host.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
struct PlayingTrack { std::string path; std::uint32_t subsong = 0; double length = 0; bool operator==(const PlayingTrack&) const = default; };
// "key=value;..." parameters from JL Shell; five components have a copy of this parser today
std::vector<std::pair<std::string, std::string>> parseHostSlot(std::string_view parameters);
JL_END
```

**`common/Services.h`**

```cpp
#pragma once
#include "common/Drawing.h"
#include "common/Executor.h"
#include "common/Files.h"
#include "common/Http.h"
#include "common/Input.h"
#include "common/Log.h"
#include "common/Process.h"
#include "common/Settings.h"
JL_BEGIN
// Made once in the component's Main. Each class takes the few it needs in its constructor, not this struct.
struct Services {
    std::shared_ptr<Clock> clock; std::shared_ptr<LocalCalendar> calendar; std::shared_ptr<Executor> executor;
    std::shared_ptr<Files> files; std::shared_ptr<Folders> folders; std::shared_ptr<Volumes> volumes; std::shared_ptr<FolderWatchers> watchers;
    std::shared_ptr<HttpClient> http; std::shared_ptr<Reachability> reachability; std::shared_ptr<Processes> processes;
    std::shared_ptr<SettingsStore> settings; std::shared_ptr<SecretStore> secrets;
    std::shared_ptr<ImageCodec> images; std::shared_ptr<TextMeasurer> text; std::shared_ptr<Prompts> prompts; std::shared_ptr<Log> log;
};
JL_END
```

Three services have one user each and stay with it: the HTTP listener (Remote: `struct Listener`, `struct Connection` in `core/remote`), Intake's process runner (below), and the gapless PCM or file handles of the decoders (SDK `file` and `input_*`, in the SDK layer).

| Service | Mac, in `shared/mac` | Windows, in `windows/common` |
|---|---|---|
| Executor | libdispatch | `fb2k::inMainThread`, thread pool, `SetCoalescableTimer`-class timers |
| Clock, LocalCalendar | `mach_absolute_time`, `mach_continuous_time`, `NSCalendar` | `QueryUnbiasedInterruptTime`, `QueryInterruptTime`, `GetTimeZoneInformationForYear` |
| Files, Volumes, watchers | POSIX, `getmntinfo`, FSEvents | `CreateFileW` with `\\?\`, `MoveFileExW`, `ReadDirectoryChangesW` |
| HttpClient, Reachability | `NSURLSession`, `SCNetworkReachability` | WinHTTP, `INetworkListManager` |
| Processes | `posix_spawn` with a process group | `CreateProcessW` in a job object |
| SettingsStore, Log | `core/fb2k`, the same code on both | the same |
| SecretStore | Keychain | Credential Manager |
| ImageCodec | ImageIO | WIC |
| TextMeasurer, Canvas | AppKit, CoreGraphics | DirectWrite, Direct2D |
| Prompts | `NSAlert` sheet | `TaskDialogIndirect` |

**Redirects.** Dropping `Authorization` and `Cookie` for another host is what Album Art's Tidal provider does with `Authorization` today. For every other client it's new, and the one deliberate change in this layer: `NSURLSession` hands manually set headers on. Of our clients, only the Tidal API also sends that header. A test on the local server covers a redirect to the same host and to another one.

**Processes.** `Processes` is for programs whose end does no harm: yt-dlp, `ffmpeg`. On Windows they run in a job that ends with foobar2000. Intake is different: its commands change the user's files, some must never be signalled, and must outlive foobar2000. Its runner (`IntakeProcess.h`: output to named files, four budget policies, spawn report, closing the read lane, "abandoned", a full environment) therefore stays a service of its own in `core/intake`: the types and the interface move as they are, `dispatch_queue_t` becomes a `Lane` or the main thread, and today's `IntakeProcess.mm` stays the Mac implementation. On Windows only `KillAtBudget` runs go into a job that ends with foobar2000; the others get none, and write to files, never to pipes.

An adapter is added when the first component needs it. The POSIX parts of `shared/mac` are plain `.cpp` files, so the native CMake build uses them to test stores on a real disk.

A key that another component writes (router mode, playlist kinds) is watched with `configStore::addNotify` directly, in the SDK layer; the three places that do so are there or in `shared/` already.

Components take values from `NSUserDefaults` or keyed archives in a few places (Biography, Scrobble). Those readers stay Mac adapters behind the store's interface; Windows starts with JSON.

SQLite and zlib are targets of their own (`jl_sqlite`, `jl_gzip`), so that core tests need no library:

**`common/sqlite/Database.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
class Database {                                                   // one connection, one thread at a time
public:
    enum class Mode { ReadWriteCreate, ReadWrite, ReadOnly };
    static Result<std::unique_ptr<Database>> open(const std::string& path, Mode mode);
    virtual ~Database() = default;
    class Statement { public: virtual ~Statement() = default;
        virtual void bind(int index, std::int64_t v) = 0; virtual void bind(int index, double v) = 0; virtual void bind(int index, std::string_view v) = 0; virtual void bind(int index, ByteView v) = 0; virtual void bindNull(int index) = 0;
        virtual Result<bool> step() = 0;                           // true: a row
        virtual void reset() = 0;
        virtual bool isNull(int column) = 0; virtual std::int64_t integer(int column) = 0; virtual double real(int column) = 0; virtual std::string text(int column) = 0; virtual Bytes blob(int column) = 0; };
    virtual Status execute(std::string_view sql) = 0;
    virtual Result<std::unique_ptr<Statement>> prepare(std::string_view sql) = 0;
    virtual std::int64_t changes() = 0;
};
JL_END
```

**`common/gzip/Gzip.h`**

```cpp
#pragma once
#include "common/Base.h"
JL_BEGIN
Result<Bytes> deflateZlib(ByteView data, int level);
Result<Bytes> inflateZlib(ByteView data, std::size_t maxBytes);    // the limit guards against a damaged or hostile file
JL_END
```

## 6. Bridges

### Mac: `shared/mac`

`Bridge.h`, header only, for `.mm` files:

```objc
JL_BEGIN
NSString* _Nonnull ns(std::string_view s);              // invalid UTF-8 gives @"", never nil
NSString* _Nullable nsOrNil(std::string_view s);        // invalid UTF-8 gives nil: use it where the old code relied on nil
std::string str(NSString* _Nullable s);                 // nil gives ""; a lone surrogate becomes U+FFFD
std::optional<std::string> optStr(NSString* _Nullable s);
NSData* _Nonnull data(SharedBytes b);                   // no copy, keeps b alive
Bytes bytes(NSData* _Nullable d);
NSArray<NSString*>* _Nonnull ns(std::span<const std::string> v);
std::vector<std::string> strs(NSArray<NSString*>* _Nullable a);
CGRect cg(const Rect& r); Rect rect(CGRect r); CGPoint cg(Point p); Point point(CGPoint p);
NSIndexSet* _Nonnull ns(const IndexSet& s); IndexSet indexSet(NSIndexSet* _Nullable s);
NSRange utf16Range(std::string_view s, text::Match m);  // UTF-8 offsets to NSString ones
NSError* _Nonnull ns(const Error& e, NSString* _Nonnull domain);
NSColor* _Nonnull colour(const Paint& p, NSAppearance* _Nullable a); NSFont* _Nonnull font(const Font& f);
unsigned modifiers(NSEventModifierFlags f); PointerInput pointer(NSEvent* _Nonnull e, NSView* _Nonnull v); std::optional<KeyInput> key(NSEvent* _Nonnull e);
CGPathRef _Nonnull newPath(const Path& p) CF_RETURNS_RETAINED;
NSMenu* _Nonnull menu(std::span<const MenuItem> items, std::function<void(int id)> chosen);
JL_END
```

`Services.h` has one factory per adapter (`std::shared_ptr<Files> makeFiles();` and so on) and `std::shared_ptr<Services> makeServices(const char* logPrefix)`.

Every component compiles its own copy of these files, and Objective-C class names are global in the process. So `shared/mac` has **no Objective-C classes**, except where a delegate can't be avoided; such a class is named with `JL_OBJC_NAME(HttpDelegate)`, which puts the component's prefix in front (the generator sets `JL_OBJC_PREFIX`).

### Facades

When a class moves, its Objective-C name may stay as a thin facade in the old header: it holds a `std::shared_ptr` to the core object and converts at the edge. Callers and their tests then don't change in the same commit. A facade contains no logic, and is deleted when its last caller has moved. Where code compares objects by identity (columns, tree nodes), there is exactly one facade per core object, kept by that object's owner.

During the move, a component's old C++ namespace gets one line in a Mac header: `namespace simplaylist { using namespace jl::simplaylist; }`.

### SDK layer: `core/fb2k`

**`fb2k/SdkServices.h`**

```cpp
#pragma once
#include "common/Codec.h"
#include "common/Settings.h"
#include "common/Log.h"
#include <SDK/foobar2000.h>
JL_BEGIN
namespace fb2kx {
std::shared_ptr<SettingsStore> makeSettingsStore();                // fb2k::configStore
std::shared_ptr<Log> makeConsoleLog(const char* prefix);
// Runs f and stops everything at the SDK boundary: pfc and std exceptions here, Objective-C ones through the hook.
using ForeignCatch = bool (*)(void (*body)(void*), void* context, std::string& what);
void setForeignCatch(ForeignCatch hook);                           // the Mac bridge installs an @try block; Windows none
bool guarded(const char* where, const std::function<void()>& f) noexcept;
std::string evaluate(const titleformat_object::ptr& script, const metadb_handle_ptr& track);
std::string_view view(const pfc::string_base& s);
Uuid fromGuid(const GUID& g); GUID toGuid(const Uuid& u);
class VisStreamPull;                                               // one visualisation_stream_v3 per panel, with release on hide as an option
}
JL_END
```

`view` and the returned strings are UTF-8, as the SDK's are. `long`, `HWND` and AppKit objects don't appear in this layer; a service that has a window (preferences page, UI element) is registered in the platform layer.

## 7. Views: logic apart from drawing

A view is split into three parts:

| Part | Where | Does |
|---|---|---|
| Model | core | Holds state. Takes neutral input (`press`, `drag`, `key`), answers geometry questions, tells a listener what happened |
| Plan | core | A plain value: what to draw where, in order, in points. Built from the model, the size, the scale and a `TextMeasurer` |
| View | native | Turns events into input, asks for a plan, paints it, sets the cursor, tooltips, accessibility and animation |

A native view makes no decision that a test could check. Colours in a plan are roles or values already worked out. Lists build a plan for the dirty rectangle only.

**Direct calls to an interface instead of a plan** (`Canvas`) are used only in Level Meter and Vectorscope: their pictures are a few hundred shapes. The text they fit (shrunk to its box, not below 6 points) and centre is arithmetic on `TextMeasurer`, in core. The caption in two colours is two measured runs. Bitmaps computed in core (spectrogram, phosphor) are handed over as pixels.

### Worked example: SimPlaylist's column header

Today: `src/UI/SimPlaylistHeaderBar.{h,mm}`, one `NSView` with geometry, gestures and drawing together. Tests: `Tests/SimPlaylistHeaderBarTests.mm`.

**`simplaylist/HeaderBarModel.h`**

```cpp
#pragma once
#include "common/Drawing.h"
#include "common/Input.h"
JL_COMPONENT_BEGIN(simplaylist)
struct HeaderColumn { std::string id, name, shortHeading; double width = 0; Align align = Align::Left; };
struct HeaderState {                                               // everything the host sets
    std::vector<HeaderColumn> columns;
    double groupWidth = 80, gutter = 0, scroll = 0; int locked = -1;
    std::string sortId; bool sortDescending = false;
};
struct HeaderMetrics { double height = 0, handle = 6, textInset = 4, chevronInset = 4, chevronTitleCut = 12; Size chevron{}; Font font{FontRole::Header}; };   // chevron: the symbol's own size, empty if there is none
struct HeaderCell {
    int column; Rect box, highlight; bool highlighted = false;
    std::string title; Rect titleBox;
    std::optional<Rect> chevron; bool chevronDown = false;
};
struct HeaderPlan {                                                // painted top to bottom in this order
    Rect background; std::optional<Rect> groupDivider;
    std::vector<HeaderCell> cells; std::vector<Rect> dividers;
    std::optional<Rect> dropMark; Rect bottomLine;
    std::optional<HeaderCell> dragged; double draggedAlpha = 0.9; Rect draggedBorder;   // alpha: of its background only
};
struct HeaderEvents {
    virtual ~HeaderEvents() = default;
    virtual void groupResized(double width) = 0; virtual void groupResizeEnded(double width) = 0;
    virtual void columnResized(int column, double width) = 0; virtual void columnResizeEnded(int column) = 0;
    virtual void columnMoved(int from, int before) = 0;
    virtual void clicked(int column) = 0; virtual void menuWanted(int column, Point at) = 0;
    virtual void redraw() = 0; virtual void cursor(Cursor c) = 0; virtual void toolTip(std::string text) = 0;
};
class HeaderBarModel {
public:
    static constexpr int kNoColumn = -1, kGroupColumn = -2;
    static constexpr double kClickSlop = 4, kMinColumn = 40, kMinGroup = 40, kMaxGroup = 300;
    HeaderBarModel(HeaderMetrics metrics, HeaderEvents& events);
    void setState(HeaderState state);                              // new columns end a column resize and a drag, not a group resize
    void setMetrics(HeaderMetrics metrics);
    int columnAt(double x) const;                                  // half-open
    int handleAt(double x) const;                                  // closed interval; kGroupColumn first
    Rect rectOf(int column) const;
    void press(const PointerInput& p); void drag(const PointerInput& p); void release(const PointerInput& p);
    void hover(std::optional<Point> at);
    HeaderPlan plan(Size bounds, double scale, const Rect& dirty, TextMeasurer& text) const;
private:
    HeaderState state_; HeaderMetrics metrics_; HeaderEvents& events_;
};
JL_COMPONENT_END
```

Rules that must survive, all from today's file:

- x of a column starts at `groupWidth + gutter - scroll`. The group column's own edge, for its divider and its handle, is `groupWidth - scroll`, without the gutter. `columnAt` is half-open. `handleAt` is a closed interval of half the handle width on each side of an edge; the group's handle comes first if its width is above 0. The locked column's handle moves the next column's left edge, and there is none if it's last.
- Group width is held in 40 to 300, a column at 40 or more.
- A drag past the last column's left edge and outside every column targets the end, one outside on the left targets 0. A drop counts if the target isn't the column itself or the place right after it. A click needs the same column, one click, and less than 4 points of travel. A control-click asks for the menu.
- `setState` with new columns ends a column resize and a drag, and leaves a group resize running. The listener must not replace the columns inside `columnResizeEnded`.
- The short heading is used only if the full one doesn't fit and the short one is narrower. Spare width is `max(0, width - ceil(textWidth))`; right adds all of it, centre `floor(spare / 2)`.
- The chevron sits `chevronInset` from the cell's right edge, at `floor((height - chevron.h) / 2)`, in the symbol's own size.
- Order: background, group divider, cells with their dividers, drop mark 3 wide at x - 1, dragged cell, bottom line. Of the dragged column the cell is left out, its divider is still drawn. Only columns that touch the view's width are drawn. Dividers are a hairline wide, from 5 below the top to 5 above the bottom; a hairline is `1 / scale`.
- The dragged cell: background at 0.9 alpha, then its contents opaque and highlighted, then a 1-point border in the focus colour along the cell inset by 0.5.

The Mac view after the move:

```objc
- (void)mouseDown:(NSEvent *)e { _model->press(jl::pointer(e, self)); }

- (void)drawRect:(NSRect)dirty {
    auto plan = _model->plan({self.bounds.size.width, self.bounds.size.height}, self.window.backingScaleFactor, jl::rect(dirty), *_measurer);
    [self paintBackground:plan.background];              // glass and highlight: Mac only
    if (plan.groupDivider) [self fill:*plan.groupDivider role:jl::Role::Separator];
    for (const auto& cell : plan.cells) [self paintCell:cell];
    for (const auto& d : plan.dividers) [self fill:d role:jl::Role::Separator];
    if (plan.dropMark) [self fill:*plan.dropMark role:jl::Role::Accent];
    if (plan.dragged) [self paintDragged:*plan.dragged alpha:plan.draggedAlpha border:plan.draggedBorder];
    [self fill:plan.bottomLine role:jl::Role::Separator];
}
```

The Windows view:

```cpp
void OnLButtonDown(UINT keys, CPoint at) { SetCapture(); model_.press({toPoints(at), modifiers(keys), 1, false}); }
void OnPaint(CDCHandle) {
    CPaintDC dc(m_hWnd);
    const auto plan = model_.plan(sizeInPoints(), scale_, toPoints(dc.m_ps.rcPaint), measurer_);
    target_->BeginDraw();
    for (const auto& cell : plan.cells) paintCell(cell);  // and the rest in the same order
    if (target_->EndDraw() == D2DERR_RECREATE_TARGET) dropTarget();
}
```

A core test:

```cpp
TEST(shortHeadingOnlyWhenNarrower) {
    Recorder events; FixedTextMeasurer text(10);          // 10 points a character
    HeaderBarModel m({.height = 22}, events);
    m.setState({.columns = {{"a", "Duration", "Time", 60}}, .groupWidth = 0});
    CHECK_EQ(m.plan({200, 22}, 2, {0, 0, 200, 22}, text).cells.at(0).title, "Time");
}
```

Commits: (1) tests for any rule above that has none, on today's code; (2) model, plan and their core tests; (3) the Mac view on the model, old tests unchanged and green; (4) header tests that no longer need AppKit move to core.

On Windows the list header could be the system's header control. It isn't, since the group column, locked column and drag rules differ from it.

## 8. How to convert

| Today | Core |
|---|---|
| `NSString *` | `std::string`, UTF-8; parameters `std::string_view` |
| `nil` that means something | `std::optional`. Check each caller: `[nil length]` is 0, `[nil isEqual:nil]` is NO |
| `NSArray`, `NSDictionary` | `std::vector`, `std::map`; `unordered_map` only where order can't be seen |
| array shared or compared by pointer | `std::shared_ptr<const std::vector<T>>` |
| `NSNumber`, `NSData`, `NSDate` | the value, `Bytes` or `SharedBytes`, `WallTime` |
| `NSInteger`, `NSUInteger`, `long` | `std::int64_t`, `std::size_t`; `NSNotFound` becomes `optional` |
| `CGFloat`, `NSRect` | `double`, `Rect` |
| `-length`, `NSRange`, limits in characters | UTF-16 units: `text::utf16Length`. Byte counts only where the old code had bytes |
| `-isEqualToString:` | `==` |
| `-caseInsensitiveCompare:`, folding options | `text::fold`, `text::find`, `text::equalFolded` with the same options. `strcasecmp` becomes `equalsAsciiCase` |
| `-integerValue`, `-doubleValue` | `num::leadingInt`, `num::leadingDouble` |
| `stringWithFormat:@"%.2f"` | `num::fixed` |
| `NSJSONSerialization` | `parseJson`, `writeJson` with the options that the old call had |
| `NSURL`, `NSURLComponents` | `url::splitLikeNSURL` where the old code accepted untidy links, else `url::split` |
| `NSError **` | `Result<T>` |
| delegate, notification | an interface with virtual functions, `ObserverList` |
| block with weak self | `LifeToken::guard` on the main thread, `weak_ptr` elsewhere |
| `dispatch_async(main)`, serial queue, `dispatch_after` | `postMain`, `Lane`, `after` |
| `@synchronized`, `dispatch_once` | `std::mutex`, function-local `static` in a `.cpp` |
| `CACurrentMediaTime()`, `NSDate.date` | the injected `Clock` |
| `NSCache` | `BoundedCache` with limits stated |
| cast of `double` to integer | `num::toInt64` unless the range is proven |

Also:

- **Names:** types `PascalCase`, functions and variables `camelCase`, private members end in `_`, constants `kName`. File name is the class name. Existing C++ files keep their names and style.
- **A moved file** goes with `git mv` in a commit of its own, with only the includes and namespace changed, so that git follows it. Conversions come in the next commit.
- **Comments** move with the code. Comments explain why, not that something was ported.
- **`Impl` only** where a platform type would otherwise show in a header.
- **Old and new together:** for a parser, codec or formatter, one commit has both and a test that feeds both the same inputs. The next commit deletes the old one.
- **Tests:** a test moves in the same commit as the code under it. The number of checks may not fall; a dropped check is named in the commit message with its reason. Tests of a facade or a real view stay in the component's `Tests/`.
- **Commit message:** `refactor(<component>): <what> to core`. Fixes are `fix(<component>):` and never in the same commit.
- **Something is unclear:** keep today's behaviour, write the test for it, and name it in the report.

## 9. Gates

**Every step** ("standard" in the tables):

1. `core` configured, built and tested on the Mac; `core` built for Windows.
2. `./Scripts/build.sh --regenerate` in the component prints `BUILD SUCCEEDED`, all tests in it green. Without the flag an existing Xcode project doesn't know new files; the build stops if one of core's is missing.
3. No exported `jl::` name in the linked component, and `check_services.sh` finds the services it had before.
4. The diff has no change in a stored key, GUID, file format or visible text.

**Every component, before it counts as done:** the behaviour list in its map gone through line by line; opened in foobar2000 after the orchestrator has installed it, with a screenshot where it draws; quit while it works; settings of the released version read, and the released version reads what the new one wrote.

"app:" in a table is a check in the running application. It's the orchestrator's, since only the orchestrator installs, and foobar2000 is restarted only with the user's permission.

Performance: SimPlaylist's scroll benchmark and the meters' frame statistics must not be slower beyond the spread of three runs before the change.

## 10. Steps per component

"Lines today" counts the named files, `.h`, `.cpp` and `.mm`, with comments and blank lines. It's what a worker has to read and split, not what ends up in core. "(again)" is a file that an earlier step has already counted. Classes named in a step that don't exist yet come from the map. Where a step names `ShutdownGate`, `ArtPalette`, `ShellHostParams`, `MD5` or a token-bucket `RateLimiter`, the component switches to the version in `core/common` and deletes its own; `RateLimiter` in Tidal is a different thing and stays Tidal's. Effects DSP's total leaves out its third-party code.

### 10.0 Wave 0: common ground (one worker, in sequence)

| Step | What | Gate |
|---:|---|---|
| 1 | Three commits. (a) Effects DSP gets `run_tests.sh` and a `build.sh` with the usual flags and banner. (b) All test, preview and benchmark scripts to C++20. (c) `core/CMakeLists.txt`, `Base.h`, `Check.h`, layer check, services check, both helpers hooked into the 19 generators and `run_tests.sh` | all 19 components build with `--regenerate`, the same number of checks as before; project files differ only in search paths and Playback Controls' definition. Trial, undone before the commit: `PhosphorBuffer` and its test moved to core, then all three Vectorscope tests; both times the build is green and the core tests ran. A test file that is broken on purpose turns it red |
| 2 | Try Wine for one test program; script for the shared SDK libraries for Windows | result written into this plan |
| 3 | Numbers, Codec, Path, DateTime | compared with Foundation on random input |
| 4 | Text and its tables | section 3.5 |
| 5 | Json | table in `simplaylist-core-1.md` as fixtures; random documents compared with `NSJSONSerialization` |
| 6 | Url | compared with `NSURL` and `NSURLComponents` on recorded lists |
| 7 | Executor, ShutdownGate, Observers, Collections, Fakes; Mac Executor and Clock | IndexSet compared with `NSIndexSet` on random operations; thread sanitizer; lane tests for delay, drop, suspend and a wait that runs out |
| 8 | Geometry, Colour, Drawing, Input; ArtPalette from the two copies, with the differences as parameters | both components' palette tests give the same numbers. Before the headers are closed, all drawing of `MeterRenderer.mm` and the grid, labels and bars of `VectorscopeView.mm` are written out against `Canvas` as a trial that has to compile; what it lacks is added now |
| 9 | RealFft: vDSP and our own | the two agree within 1e-5 relative (float), 1e-12 (double); sizes 2^4 to 2^16 |
| 10 | Files, Settings, Http, Process, Log; Mac adapters; `core/fb2k` | adapter tests on a temporary folder and a local server, a redirect to another host among them. The Level Meter and Vectorscope pages written as `SettingRow`s, as a trial that has to compile |
| 11 | sqlite, gzip | the same tests on the Mac's libraries and, if Wine works, on the vendored ones |
| 12 | Section 3.4: pure parts of `shared/` (3,571 lines by the map) | every user in the table in `shared.md`, "Dependencies on other components", builds |

After step 12 `core/common`, `core/fb2k` and `shared/` are **closed**: only their owner changes them. The trials in steps 8 and 10 are kept in the worker's scratch folder for the steps that need them. Mac adapters not needed by the first components can follow later, by the owner.

### 10.1 Wave 1: proof (one after another)

Vectorscope, then Remote, then Effects DSP. They're small, and between them they exercise drawing, text with network, and pure signal code. After each, this plan's API and conventions are corrected. Their Windows versions can start at once (section 13).

### 10.2 Tables

#### `vectorscope` (foo_jl_vectorscope_mac, 3,455 lines; map: meters.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | References: stored-setting table, trace pixels, bar readings and an image of grid, labels and bars at fixed input and times (needs a small driver like Level Meter's preview tool) | none | - | reference files committed |
| 2 | Move the plain files with all three tests; `Tests/` keeps only what step 1 added | PhosphorBuffer, ScopeLayout, StereoAnalysis | 1026 | the three suites run from core, with as many checks as before |
| 3 | Settings: struct, schema, theme match over twelve colours; store access to fb2k | VectorscopeConfig, VectorscopeThemes | 322 | new clamp and theme tests |
| 4 | SDK layer: visualisation pull, ids, panel registry, quit | ScopeSource, ComponentInfo, Main | 270 | app: quit while playing, quit while hidden |
| 5 | `ScopeEngine` and `ScopePicture` (grid, bars, labels on `Canvas`) | VectorscopeView, VectorscopeController | 1149 | trace pixels, grid and bar images identical to step 1 |
| 6 | Preferences from descriptors | VectorscopePreferences | 688 | page looked at against today's |

Stays Mac, not in a step: nothing.

#### `remote` (foo_jl_remote_mac, 1,966 lines; map: queue-controls-remote.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Core gaps: address parser in place of `inet_pton`, random bytes injected, locale-free numbers | HttpRequest, NetworkPolicy, RemoteApi, RemoteConfig | 955 | generated address set gives the same answers as `inet_pton`, except an embedded NUL, which is refused; nothing else in that commit |
| 2 | Player state and playlists as structs plus JSON writer | PlayerBridge | 302 | parsed replies equal the recorded ones |
| 3 | `ConnectionSession`, `ServerStatus`, `RemoteLinks`; listener and interface list stay native | RemoteServer, Main | 464 | app: pair a phone, play, quit during a request |
| 4 | Preferences model | RemotePreferences | 245 | standard |

Stays Mac, not in a step: nothing.

#### `effects_dsp` (foo_jl_effects_dsp_mac, 2,855 lines; map: effects-dsp.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Record reference output of all 11 effects | none | - | reference output committed |
| 2 | `Params` and preset codecs; the plain files; SoundTouch and Freeverb move to `core/effects_dsp/third_party` unedited, asserts on in both builds | BiquadFilter, LFO | 333 | preset bytes equal the map's table, short and long presets too |
| 3 | Echo as the pattern, with the DSP class template | Echo | 132 | output identical on arm64 |
| 4 | The simple effects, one commit each | Tremolo, IIRFilter, WahWah, Phaser, Chorus, Vibrato, Reverb | 951 | output identical on arm64 |
| 5 | One `StretchProcessor` for three effects | PitchShift, TempoShift, RateShift | 444 | question 4 answered first: stereo in 1-frame chunks (arm64) and 16 channels reach asserts that stop the host. Then chunk sizes from 1 frame, 15 to 17 channels, above 192 kHz |
| 6 | Schema of 33 sliders, one generic settings view | ParameterSlider, EffectConfigBase, EchoConfigView, TremoloConfigView, IIRFilterConfigView, PhaserConfigView, WahWahConfigView, ReverbConfigView, ChorusConfigView, VibratoConfigView, PitchShiftConfigView, TempoShiftConfigView, RateShiftConfigView | 903 | each popup looked at against today's |
| 7 | `Main.cpp`, tag reader | MetadataReader, Main | 92 | standard |

Stays Mac, not in a step: nothing.

#### `levelmeter` (foo_jl_levelmeter_mac, 4,544 lines; map: meters.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | References: preview tool images, stored-setting table | none | - | images committed |
| 2 | Move the plain files | Detectors, DisplaySettings, Loudness, MeterEngine, MeterLayout, MeterScale, StereoStats, TruePeak | 1765 | `preview.sh` changed in the same commit, since it compiles `src/Core/*.cpp`; its images identical |
| 3 | Settings and themes | LevelMeterConfig, LevelMeterThemes | 355 | clamp and legacy `show_stereo` tests; preview images identical |
| 4 | SDK layer on the shared visualisation pull | MeterSource, ComponentInfo, Main | 206 | this component still releases its stream when hidden; preview images identical |
| 5 | `MeterSession` (tick, settle, new track) | LevelMeterController, LevelMeterView | 556 | new tests; preview images identical |
| 6 | `MeterPicture` on `Canvas`: bars and strips, scales and figures, analog face | MeterRenderer | 879 | `preview.sh --stack` and images identical |
| 7 | Preferences from descriptors | LevelMeterPreferences | 783 | standard |

Stays Mac, not in a step: nothing.

#### `spectrum` (foo_jl_spectrum_mac, 4,903 lines; map: spectra.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | References: smallest reader callback in front of the stream, then record levels, shadow, peaks | SpectrumAnalyzer | 1013 | recorded output identical |
| 2 | Move the plain files; slot parser on `common/Host.h` | FilterBank, ShellHostParams | 507 | standard |
| 3 | `RealFft` in place of direct vDSP (vDSP stays behind it on the Mac) | SpectrumAnalyzer (again) | - | recorded output identical |
| 4 | Settings, themes, two old migrations that are read and never written back | SpectrumConfig, SpectrumThemes | 485 | memory-store tests |
| 5 | `SpectrumEngine` in core, `SpectrumSource` in fb2k | SpectrumAnalyzer (again) | - | fake stream with seek, pause, gaps, rate change |
| 6 | `SpectrumLayout`, `CurvePath`, session rules | SpectrumView, SpectrumController, ComponentInfo, Main | 2053 | screenshots at fixed size and scale |
| 7 | Preferences from descriptors | SpectrumPreferences | 845 | standard |

Stays Mac, not in a step: nothing.

#### `spectrogram` (foo_jl_spectrogram_mac, 3,602 lines; map: spectra.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | References: columns in all three modes, layout numbers, seeded custom colours | none | - | committed |
| 2 | Move the plain files | SpectrogramClock, SpectrogramColormaps, ShellHostParams | 446 | standard |
| 3 | `RealFft` | SpectrogramEngine | 466 | columns identical |
| 4 | Settings and themes | SpectrogramConfig, SpectrogramThemes | 216 | same 8-bit P3 values for nine maps at four stops |
| 5 | Window reader and `SpectrogramSession` | SpectrogramSource, SpectrogramController, ComponentInfo, Main | 801 | fake source tests |
| 6 | `SpectrogramLayout`, `ColumnStrip` | SpectrogramView | 983 | screenshots, both orientations |
| 7 | Preferences from descriptors | SpectrogramPreferences | 690 | standard |

Stays Mac, not in a step: nothing.

#### `queue_manager` (foo_jl_queue_manager_mac, 2,879 lines; map: queue-controls-remote.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Move the plain files | QueueConfig, QueueFormatting, QueuePersistence, QueueReorderPlanner, StopAfterQueuePolicy | 622 | standard |
| 2 | SDK layer, no logic change | ConfigHelper, QueueOperations, StopAfterQueue, QueueCallback, ComponentInfo, Main | 812 | app: restore, Stop After Queue |
| 3 | Observer list and reload coalescer | QueueCallbackManager | 143 | burst, change during rebuild, removal while waiting |
| 4 | Drops, rows, menus, column styles | QueueDropParser, QueueItemWrapper, QueueManagerController, QueueRowView | 1085 | app: reorder, drop from SimPlaylist |
| 5 | Preferences model | QueueManagerPreferences | 217 | standard |

Stays Mac, not in a step: nothing.

#### `playback_controls` (foo_jl_playback_controls_ext, 2,927 lines; map: queue-controls-remote.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Settings schema, step volume, slot parser | PlaybackControlsConfig, StepVolume, ShellHostParams | 379 | standard |
| 2 | `VolumeModel`, `ButtonOrder`, `ControlsState`, menu | VolumeSliderView, PlaybackControlsView, PlaybackPlayButton | 1084 | tests that name defects 1, 2 and 5 as they are now |
| 3 | Commands and callbacks to fb2k | PlaybackControlsController, PlaybackCallbacks, ComponentInfo, Main | 882 | standard |
| 4 | `StackedLayout` frames | PlaybackControlsStackedView, TrackInfoView, PlaybackControlsDisplay | 582 | same frames at widths 238 to 1000 |

Stays Mac, not in a step: nothing.

#### `shell` (foo_jl_shell_mac, 11,249 lines; map: shell.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Move the plain files | ChromeLedger, FrameStats, ShellGeometry, ShellLayoutParams, ShellLook, ShellPages, ShellPlan, ShellSettings | 2520 | standard |
| 2 | SDK layer: settings, GUIDs, quit flag, log line | ShellConfig, ShellGuids, ComponentInfo, Main, JLShellWindowChrome | 844 | standard |
| 3 | Tables, texts, palette numbers | JLShellTheme, JLShellHost | 472 | standard |
| 4 | Pane reconcile, `PageSwitcher` | JLShellPane, JLShellPages, JLShellColumn | 1407 | sequence tests |
| 5 | Preferences model | JLShellPreferences | 819 | every "writes nothing" case |
| 6 | Menus, output and DSP lists | JLShellOutputButton, JLShellMenu | 394 | standard |
| 7 | `FoldState` | JLShellFold | 745 | app: the window never grows |
| 8 | `SideWidths`, `ControlsColumn`, `applySteps`, one commit each | JLShellController, JLShellSide | 2320 | app: all four control places |
| 9 | Active playlist watch, top row, band model | ActivePlaylistWatch, JLShellTransport, JLShellFrameMeter | 938 | standard |
| 10 | Outline path as segments | JLShellPanel | 493 | segments equal to today's numbers |

Stays Mac, not in a step: JLShellGapSplitView, JLShellSlot (297 lines).

#### `scrobble` (foo_jl_scrobble_mac, 10,393 lines; map: scrobble.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Move the plain files, credentials taken out of the constants | PlaybackTracker, ScrobbleRules, StreakWalker, LastFmConstants | 364 | core builds without `SecretConfig.h` |
| 2 | Geometry and small rules | WidgetLayoutMath, WidgetSlideshow, RateLimiter, ScrobblePolicy, LastFmErrors, StreakValidity | 733 | standard |
| 3 | Protocol | MD5, LastFmRequestBuilder, LastFmResponseParser, TopAlbum, RecentTrack, LastFmSession | 880 | old and new side by side on saved replies |
| 4 | Track and queue | ScrobbleTrack, ScrobbleQueueModel, ScrobbleStreakCache | 545 | reads an archive written by the released version |
| 5 | Service on injected transport, timers, clock | ScrobbleCache, ScrobbleService, ScrobbleNotifications | 806 | tests first; oddity 1 (lost offline scrobbles) decided first |
| 6 | `LastFmApi`, `StreakDiscovery`, artist page scanner, `AuthFlow` | LastFmClient, LastFmClient+Private, LastFmAuth, KeychainHelper | 1798 | saved pages |
| 7 | SDK layer | ScrobbleConfig, PlaybackCallbacks, ScrobbleStatusController, ComponentInfo, Main | 928 | app: one scrobble reaches the account |
| 8 | Hit tests, menus, row geometry, view state | ScrobbleWidgetView, ScrobbleColorUtils | 2084 | standard |
| 9 | `WidgetModel` | ScrobbleWidgetController | 1462 | late replies, errors with and without data |
| 10 | Preferences model | ScrobblePreferencesController | 793 | standard |

Stays Mac, not in a step: nothing.

#### `album_art` (foo_jl_album_art_mac, 11,741 lines; map: album-art.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Move the plain headers | HeroArtSet, HeroLayout, HeroSettings, SlideshowGate, ShutdownGate | 934 | standard |
| 2 | Headers with a Mac half; palette and gate from `core/common` | ArtPalette, HeroBackdrop, ShellHostParams, HeroImage | 848 | palette drift table exact |
| 3 | Types | RemoteArtworkTypes, ArtworkResult, TrackMetadata, ArtworkEmbedController | 719 | standard |
| 4 | SDK layer | AlbumArtConfig, AlbumArtFetcher, TrackMetadata+FB2K, TrackMetadataFB2K, ComponentInfo, Main | 1146 | app: quick track changes, quit during a fetch |
| 5 | Providers, one commit each | ArtworkSourceProvider, CoverArtArchiveProvider, DeezerProvider, MusicBrainzProvider, iTunesProvider, TidalProvider | 1972 | recorded JSON and URL fixtures |
| 6 | Search state machine | RemoteArtworkSearchController | 413 | manual clock |
| 7 | `HeroImageSet`, `PanelFetchPolicy`, menu | AlbumArtController | 1919 | tests first; riskiest step |
| 8 | Hero gestures, colours, transitions | AlbumArtHeroView | 1271 | render images looked at |
| 9 | Classic layout and footer | AlbumArtView | 1080 | defects 3, 5, 6, 12 decided first |
| 10 | Lightbox and save plan | ArtworkLightboxController, ArtworkSaveController | 1416 | defects 1, 2, 7 to 11 decided first |

Stays Mac, not in a step: cfg_var_legacy_stubs, pfc_debug (23 lines).

#### `biography` (foo_jl_biography_mac, 8,129 lines; map: biography.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Fixtures: URLs of six sources, names, JSON, cleaning, a database of today's version | none | - | committed |
| 2 | Enums, texts, constants, limiter | BiographySource, BiographyEmptyMessage, BiographyAPIConstants, RateLimiter | 260 | standard |
| 3 | Layouts | BiographyEmptyView, BiographyErrorView, BiographyLoadingView, BiographyContentView, ArtistGalleryView, LightboxWindowController | 1737 | standard |
| 4 | Models | ArtistImage, ArtistGalleryData, GalleryFetchState, BiographyData, BiographyRequest | 1058 | standard |
| 5 | Keys, matcher, parsers | GalleryCacheKeys, ArtistNameMatcher, GalleryImageParsing, LastFmParsing, MusicBrainzParsing, WikipediaParsing | 850 | old and new side by side |
| 6 | One request routine for six clients | AudioDbClient, DeezerClient, FanartTvClient, LastFmBioClient, MusicBrainzClient, WikipediaBioClient | 1652 | URL fixtures |
| 7 | Stores | BiographyCache, ArtistImageCache | 1025 | the recorded database opens and reads |
| 8 | Fetch flow, gallery coordinator | BiographyFetcher, ArtistGalleryCoordinator | 660 | tests first |
| 9 | Panel model | BiographyController | 441 | tests first |
| 10 | SDK layer | BiographyCallbackManager, ComponentInfo, Main | 446 | standard |

Stays Mac, not in a step: nothing.

#### `cloud_streamer` (foo_jl_cloud_streamer_mac, 9,086 lines; map: cloud-streamer.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Pin down behaviour; default the two uninitialised numbers; drop the unused functions | none | - | new tests on today's code |
| 2 | Move the plain files; policy on `core/common/SourceTypes.h` | CloudErrors, SearchJobCore, TrackInfo, TrackTagMapper, YouTubeLink, CloudSourcePolicy | 773 | standard |
| 3 | URLs | URLUtils | 529 | old and new side by side over an address list |
| 4 | Parsers | YtDlpParser, MixcloudParser | 693 | standard |
| 5 | Range reader | RangeReader, RangedStreamFile | 380 | 43 checks unchanged |
| 6 | Track struct, dispatcher, engine | CloudTrack, CloudRowMapper, CloudTrackSeeder, CloudSearchDispatcher, CloudSearchService, CloudSourceEngine | 1106 | 188 checks |
| 7 | Caches | StreamCache, MetadataCache, ThumbnailCache | 1284 | a real old metadata file reads and rewrites |
| 8 | Process, HTTP calls, resolver, decoder | YtDlpProcess, YtDlpWrapper, MixcloudAPI, RangeFetch, StreamResolver, CloudInputDecoder, CloudLinkResolver, CloudAlbumArt, CloudSourceProvider, CloudConfig, ComponentInfo, Main | 3116 | fake process and HTTP; app: play one link per service |
| 9 | Browser and preferences models | CloudBrowserController, CloudPreferencesController | 1205 | standard |

Stays Mac, not in a step: nothing.

#### `bpm` (foo_jl_bpm_mac, 4,646 lines; map: bpm.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | References: grids, tempo, sort order with accents | none | - | committed |
| 2 | Move the plain files | BeatGridAnalyzer, BeatGridStore, BpmValue, NetworkBeats | 1951 | standard |
| 3 | `RealFft` and plain vector loops | TempoEstimator, LogMelSpectrogram, ResampleLowpass | 796 | results identical with vDSP; portable FFT within tolerance |
| 4 | Network feed, resampler path | TrackDecode, MonoResampler, BeatThisModel | 544 | fake network |
| 5 | Review model | BpmJob, BpmResultsWindowController | 512 | recorded sort order |
| 6 | Analysis run, grid queue, SDK layer | BpmAnalysis, BeatGridService, BpmMenu, BpmTagWriter, Main | 843 | app: analyse one album, a stored grid still reads |

Stays Mac, not in a step: nothing.

#### `wave_seekbar` (foo_jl_wave_seekbar_mac, 14,577 lines; map: wave-seekbar.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | References: an existing cache file, settings, images of every style | none | - | committed |
| 2 | Move the plain files | BeatJump, CachePolicy, ColumnAggregator, CursorFx, GradientBandTable, LayeredShape, LoopEngine, OverlayText, PhraseMarkers, SimpleShape, ThemeTokens, TrackAnalyzer, WaveformColorMap, WaveformData, WaveformGeometry, ZoomRange, ShellHostParams, MaskPaths | 5046 | standard |
| 3 | Settings | WaveformConfig, ConfigHelper, WaveformThemes | 431 | standard |
| 4 | SDK layer without blocks | WaveformScanner, WaveformService, BeatLoop, PlaybackCallback, ComponentInfo, DebugFakeBeatgrid, Main | 1781 | app: loop, quit while looping |
| 5 | Cache store on `common/sqlite` | WaveformCache | 756 | the recorded cache still hits |
| 6 | `MixerController` | WaveformSeekbarView | 3857 | against the real `LoopEngine` |
| 7 | `ViewFollow`, `SeekbarLayout` | WaveformSeekbarView (again) | - | images identical |
| 8 | `OverlayModel`, `RenderPlan` | WaveformSeekbarView (again), CursorEffectPainter | 624 | images identical |
| 9 | `SeekbarSession`, `SeekbarHost` | WaveformSeekbarController | 827 | standard |
| 10 | Preferences from the schema | WaveformPreferences | 1059 | standard |

Stays Mac, not in a step: BpmDependency, JLComponentInstallerUnit, JLDependencyGateUnit, JLDependencyPrefix, cfg_var_legacy_stubs, pfc_debug (196 lines).

#### `tidal` (foo_jl_tidal_mac, 24,883 lines; map: tidal-core.md, tidal-host.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Fixtures: URLs, folding, dates, names, compare order | none | - | committed; findings decided |
| 2 | Plain files, constants, errors, Mac bridge | FlacFromFmp4, TidalLog, SaveCancelState, TidalQuit, TidalConstants, BrowserState, TidalErrors, TidalConfig, TidalSourceGuid | 1149 | standard |
| 3 | Small policies | PaginationPolicy, HTTPResponsePolicy, StreamResolutionPolicy, DashCachePolicy, RateLimiter, TidalRequestHandle | 976 | standard |
| 4 | Text and URLs | URLUtils, DownloadLink, BrowserLogic, PKCEAuth, LibraryLayout, TrackMatcher | 1850 | genre map and lookup keys unchanged |
| 5 | JSON and models | ManifestParser, TidalSession, TidalModels, ResponseParser, TidalSearchResults, MetadataSeed, StreamCache, TidalSourceMapping | 2685 | old and new parsers on recorded answers |
| 6 | Planner, walker, near-clean SDK files | SyncPlanner, FolderTreeWalker, TidalPlaylistLock, TidalPrefsGuid, TidalMemoryFile, TidalShareMenu, TidalMainMenu, ComponentInfo | 1486 | standard |
| 7 | API client: builders, pipeline on fake transport, OAuth | TidalAPI, TidalAPIPrivate, TidalAPITesting | 2316 | cancel tests ported |
| 8 | DASH cache | TidalDashCache, TidalDashFlacFile | 782 | coalescing, retry, abandoned download |
| 9 | Search, resolve, source engine, stream resolver | TidalSearchService, TidalResolveService, TidalSourceEngine, TidalStreamResolver, TidalAlbumTrackStore, TidalSharedServices | 1647 | contract checks identical |
| 10 | Auth flow, alone | TidalAuthService, KeychainHelper | 1372 | tests first; losing a session costs a new sign-in |
| 11 | Decoder and playback | TidalInputDecoder, TidalAlbumArtExtractor, TidalPrefetch, TidalSourceProvider, Main | 2218 | app: gapless, early seek, expired link |
| 12 | Playlist sync, alone | TidalPlaylistSync, TidalSyncRunner | 1587 | tests first with a fake host; this code can delete playlists |
| 13 | Lookup, saver, preferences | TidalLookupService, TidalLibrarySaver, TidalSaveMenu, TidalDownloadPanel, TidalPreferencesController | 3457 | fixture from a real cache file |
| 14 | Browser model; bridge removed | TidalBrowserController, TidalAlbumArtCache | 3358 | standard |

Stays Mac, not in a step: nothing.

#### `plorg` (foo_jl_plorg_mac, 25,809 lines; map: plorg-core.md, plorg-host.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Planner and policy | LinkPlanner, LinkPolicy | 952 | standard |
| 2 | Track index, path map, mirror index | LocalTrackIndex, TraktorPathMap, MirrorIndex | 1328 | stored link ids unchanged |
| 3 | Traktor collection text | TraktorNml | 1600 | output bytes identical on the random-edit tests |
| 4 | Sync rules and link store | TraktorSync, LinkStore | 1314 | an existing `plorg_links.json` loads with nothing pending |
| 5 | Collection file, settings | TraktorCollectionFile, ConfigHelper | 516 | a failure at any point leaves the old collection |
| 6 | Tree: codec, nodes, operations, YAML in one step | PlorgPathCodec, TreeNode, PlorgTreeOps, PlorgTreeYamlCodec | 1046 | random trees, same YAML bytes; one ObjC object per node |
| 7 | Tree model and mirror | TreeModel, MirrorStatusService | 1610 | tests first |
| 8 | Import parsers, small rules, tree commands, menus | PlaylistOrganizerController, PlorgOutlineView, PlorgNameCellView | 4513 | tests first; app: drag, rename, sort |
| 9 | SDK layer | PlaylistCallbacks, PlorgPlaylistRoles, PlorgLinkPaths, MirrorStatusField, ComponentInfo, Main | 959 | standard |
| 10 | Link models and dialogs | LinkTypes, LinkReviewController, LinkPickerController, LinkFoldersController, PathMappingWindowController, OrganizerPreferencesController | 3970 | standard |
| 11 | Link engine and Traktor reader | LinkService, TraktorRemote, TraktorWatcher | 2992 | fake host and clock; app check on a copied collection |
| 12 | SQLite importers | StrawberryImportPreviewController | 668 | standard |

Stays Mac, not in a step: MirrorSelfTest, PlorgVolumeSyncLogic, TraktorSelfTest, UUIDRemappingWindowController, VolumeSyncService, VolumeSyncStartup (4,341 lines).

#### `intake` (foo_jl_intake_mac, 46,943 lines; map: intake-core-1.md, intake-core-2.md, intake-host.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Plain files | IntakeLog, IntakeDebounce, IntakeDecorStats, IntakeMutationLane, IntakeSemver, IntakeRejectReason, IntakePrefsLayout, IntakePathMap, IntakeWatchFilter, IntakeCallbackList | 1309 | standard |
| 2 | Missing suites and JSON fixtures | none | - | committed |
| 3 | Paths and plain process types | IntakePath, IntakeTargetPath, IntakeSlowVolumeGuard, IntakeVolumeTable, IntakeSettingsParse, IntakeMountAliases, IntakeWatchSet, IntakeLibraryIndex, IntakeProcess (types and interface; `IntakeProcess.mm` stays the Mac runner) | 3910 | standard |
| 4 | Envelope and status model with its include cycle | IntakeEnvelope, IntakeStatusModel, IntakeDecorationMap, IntakeFields, IntakeGroupBadge, IntakeReviewRule, IntakeTint, IntakeVersionGate, IntakeCapabilities | 2284 | old and new parsers side by side |
| 5 | Readers of the envelope, one commit each | IntakeIncome, IntakeCollections, IntakeCollectionSearch, IntakeDoctor, IntakeExecutePlan, IntakeGcPlan, IntakeErrorMap, IntakeMutationResult, IntakeActivity, IntakeActivityStatus, IntakeActionTable, IntakeAssignPropose, IntakeFieldState, IntakeLoadPolicy, IntakeProposeChain, IntakeRootErrors, IntakeRunProgress, IntakeSnapshot, IntakeView, IntakeTagReread, IntakeSidecarMembers, IntakeSwapPlanner, IntakeAutoScan | 9497 | standard |
| 6 | Tag review and setup models | IntakeTagReview, IntakeTagFlowRules, IntakeTagAddress, IntakeCommandArgs, IntakeSetupSpec, IntakeSetupModel, IntakeSetupState | 5947 | golden choices files identical |
| 7 | Process runner, command choice, setup and tag run | IntakeCliRunner, IntakeCliChoice, IntakeAutoScanResult, IntakeSetupController, IntakeTagWriteRun | 2238 | mock CLI tests |
| 8 | Run tracker | IntakeExecuteTracker, IntakeExecuteFollowUp | 1434 | run files of the current release read |
| 9 | Loader, watcher rules | IntakeLoader, IntakeWatcher | 1929 | loader and live-update suites |
| 10 | SDK files that are nearly clean | IntakeConfig, IntakeStatusProvider, IntakeNativePath, IntakeMounts, ComponentInfo, Main | 808 | standard |
| 11 | Activity hub, auto scan, decorations, fields | IntakeActivityHub, IntakeAutoScanDriver, IntakeDecoratorProvider, IntakeFieldProvider | 1782 | new tests |
| 12 | Tag session, tag flow, swap | IntakeTagSession, IntakeTagFlow, IntakeSwap | 2744 | real-window test kept, fake-view test added |
| 13 | Service | IntakeService | 921 | standard |
| 14 | Actions in four commits: lane and propose; collections and reject; execute and resume; delete | IntakeActions | 4122 | tests first for each part; it has none today |
| 15 | Presenters | IntakeTagReviewWindow, IntakeSetupFlow, IntakeSetupSheet, IntakePreferencesController, IntakePrefsCards, IntakePrefsPage, IntakePrefsSetup | 7819 | offscreen AppKit tests |

Stays Mac, not in a step: IntakeRootIndex (199 lines).

#### `simplaylist` (foo_jl_simplaylist_mac, 109,285 lines; map: simplaylist-core-1.md, -core-2.md, -integration.md, -ui-1.md, -ui-2.md)

| Step | What | Files (name without extension) | Lines today | Extra gate |
|---:|---|---|---:|---|
| 1 | Fixtures: folding, NFC, anchor and column JSON, invalid UTF-8, call order of the search controller, a `search_flow` probe run | none | - | committed |
| 2 | Plain files, after `long`, `near`, `gmtime_r`, `strings.h` are fixed | ArtBudget, ArtColumnMarks, ArtNegatives, ArtPathPolicy, ArtRequestQueue, ArtSize, BrowserLinks, BrowsingOffered, BrowsingPrefs, ColumnSort, ConfigDefaults, ConfigRead, DisplayStyle, DisplayStyleOptions, DragSourceCheck, FileInfoModel, FinderOpenDetector, FocusEcho, GridLayout, GroupColumnShown, GroupPadding, HelpMarkup, ImportSorter, KindStyle, LocalGroups, LocalQuery, LocalScope, PatternWarnings, PlayingGuardDecision, PlaylistActionPlan, PlaylistRef, PlaylistTarget, PlaylistHost, PlaylistEditHost, PrefsControls, PrefsRules, PrefsText, ReorderPlanner, RoleBandText, RoleListMemo, RolePanelPlan, RoleReads, RowsBand, SearchElementPolicy, SearchRowVerbs, SearchSession, SelectionHolderPolicy, ShellPreviewLayout, ShowHold, SourceWalk, StatusLineModel, StylePreview, TagEditRules, TagValues, TextIndex, TrackFacets, WelcomeSheetPolicy, WheelRoute, ArtPalette, ShutdownGate | 12310 | probe build compiles |
| 3 | Users of the text and JSON facilities | SearchFold, TrackPathKey, SearchNavigation, PlaylistFind, PanelHostParams, SearchHostParams, ScrollAnchorCodec, SchemaRunner, CorpusDedup, DecorationStore | 1528 | standard |
| 4 | Layout model and groups, facades kept | PlaylistLayoutModel, GroupLayout, SubgroupDetector, GroupBuilder, DetectionCore, BackgroundBuildPolicy, PlaylistDelta, PlaylistChangeFlush, SimPlaylistSettings | 3403 | scroll benchmark and an edit on a large list, before and after |
| 5 | Viewport session | PlaylistViewportSession | 1839 | its 7,241 test lines |
| 6 | Group cache and presets | GroupCacheCodec, GroupCacheStore, GroupPreset, GroupPresetStore, ConfigHelper | 2176 | old cache files read, rewritten byte for byte the same |
| 7 | Columns | ColumnDefinition, ColumnFitter, ColumnMigration, ColumnDefinitionStore | 2439 | store tests first; unknown fields survive |
| 8 | Selection on `IndexSet`, then commands | PlaylistSelectionModel, PlaylistCommands | 1487 | view and controller writes go through the model first |
| 9 | Header, drop plan, small panel models | SimPlaylistHeaderBar, SimPlaylistDropPayload, SimPlaylistDragItem, SimPlaylistTagEdit, SimPlaylistTrackMenu, SimPlaylistStyleMenu, SimPlaylistStatusPill, SimPlaylistStatusPopover, SimPlaylistMenuSearch, SimPlaylistWelcomeSheet, SimPlaylistRoleBand, IconGlyphs | 4574 | existing view tests unchanged |
| 10 | `HeadingText`, `ListPaintRules`, `ListGeometry` | SimPlaylistView, SimPlaylistViewDrawing, SimPlaylistView+ListParts, SimPlaylistView+Styles | 4314 | List golden, draw and colour tests |
| 11 | `RowsViewModel`, `GridViewModel` | SimPlaylistView+Rows, SimPlaylistView+Grid | 1908 | one style per commit |
| 12 | `ListInput`; then `LinkSession` and `TagEditSession` together | SimPlaylistView+Links, SimPlaylistView+Edit | 1213 | app: selection order, link wait, edit wait |
| 13 | `RowPaintPlan` for List, Rows, Grid | SimPlaylistView (again), SimPlaylistView+Rows (again), SimPlaylistView+Grid (again) | - | scroll benchmark not slower |
| 14 | File Info and search views | JLFileInfoView, JLFileInfoController, JLSearchResultsView, JLSearchStripView, JLSearchBar | 2743 | standard |
| 15 | Small SDK files and services | VolumeLocality, TitleFormatHelper, SDKGuard, DragNativePath, FileInfoReader, TagRead, TagWriter, DebugDummyDecorator, LibrarySelectionSort, PlayingPlaylistGuard, FinderOpenPolicy, PlaylistKindsService, PlayRouterService, PlaylistFindIndex, SimPlaylistSettingsLoader, ComponentInfo, Main | 3196 | standard |
| 16 | Detection, layout cache, host, import, decorations | ConfigAnchorStore, GroupDetectionService, LayoutCache, SdkPlaylistHost, BackgroundLayoutBuilder, PlaylistImport, ImportURLString, DragSourceBuilder, DecorationCoordinator | 3575 | quit-order tests first |
| 17 | Art files, then the art engine | ArtStore, ArtWash, ArtImage, AtomicFile, AlbumArtCache | 2653 | tests first; old art store reads |
| 18 | Panels behind interfaces, search host, Local source | PanelTargets, PlaylistCallbacks, StatusHost, SourceHost, SearchPageShortcut, LocalSearch, LocalSourceProvider, WelcomeCoordinator | 6049 | probe `search_host` and `search_flow` before and after |
| 19 | Search element model in four commits, then its host | JLSearchController, SearchElement, FileInfoElement | 1956 | `search_flow` after each |
| 20 | Panel models, preferences, shared panel controller | SimPlaylistController, SimPlaylistController+Binding, SimPlaylistController+Find, SimPlaylistController+HeaderSort, SimPlaylistController+Links, SimPlaylistController+Private, SimPlaylistController+Status, SimPlaylistController+Styles, SimPlaylistController+TagEdit, SimPlaylistColumnsController, SimPlaylistColumnsPage, SimPlaylistPreferences, SimPlaylistPrefsCards, SimPlaylistPrefsPage, SimPlaylistContextMenu, SimPlaylistPanelSide, SimPlaylistRowProvider, SimPlaylistNotifications, SimPlaylistFindBar, SimPlaylistHeaderSortMenu, SimPlaylistBehaviorPreferences, SimPlaylistCustomColumnsPreferences | 12987 | tests of present behaviour first |

Stays Mac, not in a step: AlbumArtPlaceholder, DebugSupport, JLComponentInstallerUnit, JLDependencyGateUnit, JLDependencyPrefix, OpenPathProbe, OpenPathProbeCore, OpenPathTimers, PreferencesMenu, ProbeMainTime, SearchProbeFake, ShellDependency, ShellDependencyRules, ShellTrial, ShellTrialCard, ShellTrialFiles, ShellTrialService, SimPlaylistController+Probe, SimPlaylistShellPreview, SimPlaylistShellSetConfirmView (38,935 lines).

SimPlaylist's scripts name files by path: `check_sdk_free.sh`, `run_benchmark.sh`, and `check_list_paths.sh`, which also holds the hash of each. A step that moves a file changes them in the same commit.

What stays out of these tables, by component: SimPlaylist's probe (31,000 lines) must compile and pass after every step, and is adapted, not ported. Intake's TypeScript command line tool on Windows is a separate piece of work.

## 11. What runs in parallel

A worker for component X writes only in `core/X` and `extensions/foo_jl_X_mac`, later `windows/X`. These sets don't overlap, so results can be cherry-picked in any order.

Not theirs to change: `core/common`, `core/fb2k`, `shared/`, `cmake/`, the changelogs, `docs/`. They report the need, or the changelog line.

| Wave | At the same time | Depends on |
|---|---|---|
| 0 | nothing else; read-only work such as recording references and writing the missing tests in a component's `Tests/` can run beside it | |
| 1 | Vectorscope, Remote, Effects DSP in sequence | 0 |
| 2a | Level Meter, Spectrum, Spectrogram, Queue Manager, Playback Controls, Shell, BPM Analyzer; SimPlaylist steps 1 to 8 | 1 |
| 2b | Scrobble, Album Art, Biography, Cloud Streamer, Waveform Seekbar, Plorg, Tidal, Intake; SimPlaylist 9 to 20, after its 8 | 1; a place freed by 2a |
| 3 | leftovers in `shared/`: delete copies nobody uses, link paths, installers; one worker | 2 |

Inside one component the steps are sequential, with one exception: Intake 5, in two worktrees. First, by one worker, the readers that others include: ErrorMap, MutationResult, ActionTable, Income, SidecarMembers. Then beside each other:

- Collections, CollectionSearch, Doctor, Activity, ActivityStatus, AssignPropose, ProposeChain, RootErrors, RunProgress
- ExecutePlan, GcPlan, SwapPlanner, TagReread, Snapshot, View, FieldState, AutoScan, LoadPolicy

Neither group includes a file of the other. SimPlaylist 9 and 14 don't run beside 4 to 8, nor Biography 3 beside 4: their views include headers that those steps convert (`SimPlaylistSettings.h`, `ColumnDefinition.h`, `PlaylistCommands.h`, `ConfigHelper.h`; `ArtistImage.h`, `BiographyData.h`).

Contracts between components (play router, playlist kinds, source, decorator, status, beat grid) keep their binary form, so their users needn't move together.

### Worktrees, disk and builds

20 GB is free. Keep 8 GB of that for the system and for the user's other work, which leaves 12.

| One worktree with | Size |
|---|---:|
| checkout | 0.1 GB (measured) |
| Mac component build | 0.25 GB; SimPlaylist 1 GB |
| `build/core-mac` and `build/core-win` | 1.3 MB and 0.9 MB (measured in wave 0 with the 26 headers and one test program; every Windows test adds under 1 MB of program). They grow with the code, but stay small beside a component build |

- **At most 9 build trees at once: 8 components and SimPlaylist**, about 6.6 GB. The remainder is for the shared SDK libraries, fixtures and builds with sanitizers. If less than 8 GB is free, no new tree is started.
- **At most 4 builds at once** on the whole machine, each through `core/tools/build_slot.sh` (section 18). Nothing in `build.sh` forces that, so every brief has to say it. SimPlaylist is built without others beside it: some of its suites hold time bounds. After `kill -9` on `build_slot.sh` its command goes on without a slot; end it with a plain `kill`.
- The user allowed up to 32 agents. More than 9 writers gain nothing: files, disk and the 4 builds at once are the limits. The rest can be used for reading, comparing against the maps, reviewing diffs and writing fixtures.
- After a component passes its gates, its `build/` folders are deleted; after its commits are picked, its worktree goes.
- The orchestrator creates worktrees from the tip of `dev/cpp-core`, as `CLAUDE.md` describes, with the SDK link and, for Scrobble and Biography, the `SecretConfig.h` link. `SecretConfig.h` is never copied or committed.

### Work going on elsewhere

Moving a file makes every other branch that edits it conflict. In this repository some branches have commits this base lacks: `dev/plorg` (4), the `dev/intake-uat*` series (up to 21), `dev/queue-manager` (1), `dev/biography` (1). Before a component starts, its open branches are merged into the base or declared finished, and nobody works on that component's Mac code outside the extraction until it's done. SimPlaylist is the hard case: see question 1.

## 12. What stays native, and why

| What | Why |
|---|---|
| Windows, panels, controls, menus, tooltips, accessibility, animation | The platform's look is the point of a native version |
| Fonts, text layout, colours of the system | Measured and drawn by the platform; core gets numbers |
| Glass and Compact mode, title bar work | Mac features |
| Keychain, `NSUserDefaults`, keyed archives, FSEvents, `NSURLSession` | Behind interfaces; replaced by the Windows equivalent |
| Core ML network of BPM Analyzer | Apple only; Windows needs another runtime and a converted model |
| Volume repair and UUID remapping in Plorg, link paths on `/Volumes` | They solve how the Mac mounts disks |
| Shell trial, dependency installer | Install Mac components from a Mac session |
| The probe and self-tests, legacy `cfg_var` stubs, prefix headers | Tools and leftovers of the Mac build |
| Shell's split views | Windows arranges its frames differently: Default UI owns the layout |

## 13. Windows, in short

Not part of the extraction, but it decides the order. Each component is a DLL from `windows/<component>/CMakeLists.txt`. The first one's services are compared with the list in `services.txt` in the running host, to see that the linker kept them. Order: Effects DSP (no panel, no network), Remote, Vectorscope, Spectrum, Level Meter, Spectrogram, Waveform Seekbar, Queue Manager, then the ones with network and lists, SimPlaylist, Shell last. Waveform Seekbar can start after its step 5, Spectrum after 5, Spectrogram after 5.

- Settings keys are the same text as on the Mac, `foo_simplaylist_mac.` included. They aren't shown anywhere, and one table of keys is simpler than two.
- Drags between our components carry the same JSON entities under a registered clipboard format, next to the host's own track format.
- `windows/common` holds the adapters of section 5, a Direct2D window base, dark mode and scaling, and the settings page that draws `SettingRow`s.
- The build is compiled here and started under Wine. That proves loading, not looks or audio: a component isn't called working until someone has used it on Windows.

## 14. Traps

**Between libc++ and the Microsoft library**
- Order in `unordered_map`, results of `std::hash`, of `std::shuffle` and of the distributions differ. Never store or show them; use `Fnv1a64` and `RandomSource`.
- `std::sort` with an inconsistent comparison crashes in one and passes in the other; NaN is enough. Use `stable_sort` where the old one was `sortedArrayUsing…` with ties that show.
- Missing includes: libc++ brings in more. The Windows build finds them.
- macOS 12 is the oldest system. In our toolchains, floating `to_chars` (and with it `std::format`), `pmr` and floating `from_chars` are marked as needing a newer one; `std::atomic<std::shared_ptr>` is missing altogether.
- `std::function` needs a copyable target. A `TimerToken` can't be captured in one.
- Microsoft's mutex must not be destroyed locked, and its debug checks abort on an iterator out of range that libc++ lets pass.

**Types and compiler**
- `long` is 32 bits on Windows. This matters where durations, sizes or hashes are stored.
- `wchar_t` is 16 bits. It appears only in `windows/`, at the call to the system.
- `char` is signed on both here; still cast to `unsigned char` before a comparison or table lookup.
- x64 has no fused multiply-add by default, arm64 does. The last bits of DSP results differ between platforms: compare with a tolerance there, exactly only on arm64 against arm64. An out-of-range double cast to an integer also gives different values.
- `near`, `far`, `small`, `interface`, `min`, `max`, `ERROR`, `DELETE` are Windows macros. Our sources use `near` as a name in several files.
- GUID bytes: the Windows struct keeps its first three fields little-endian. Convert only with `fromGuid` and `toGuid`.
- Thread-local and static objects are destroyed under the loader lock when a DLL goes. Stop everything in `on_quit`, not in a destructor.

**Files**
- Separators: `path::` functions take the style. Stored playlists and Traktor files have paths of the *other* system in them; those use the style of their source.
- Case: the usual Mac and Windows disks ignore case but keep it; a share may not. Compare paths as the old code did and don't add folding.
- Normalization: APFS keeps the form it's given and finds either; SMB shares return decomposed names; NTFS treats the two as different files. Compare with `Form::Composed`, but open with the bytes that the system gave.
- A path that isn't valid UTF-8 can exist on the Mac. Keep its bytes; don't clean them.
- Windows refuses `CON`, a trailing dot or space, `:` and paths above 260 characters without `\\?\`. It also refuses to replace or delete an open file: close readers before a rename. The caches rely on this in several places.
- Line ends: open everything in binary mode; Windows would otherwise change stored bytes.
- `ReplaceFileW` keeps the old file's creation time. Use `MoveFileExW` with replace and write-through; NTFS can still carry a creation time over to a new file of the same name, so no stamp may contain it (Plorg's collection stamp).
- `ReadDirectoryChangesW` replays nothing from before the watch began. Every start begins with a rescan, and stored FSEvents ids mean nothing there.

**System**
- The Credential Manager takes at most 2,560 bytes an entry. Tidal's tokens may be longer (their size wasn't checked): the adapter splits a secret over numbered entries, and reads a set only if it's complete.
- There's no SIGTERM. "Asking" a process to stop is a Ctrl+Break to its own console group, for programs that react to it, and nothing otherwise; after `killAfter` the job is ended. Untested, and to be tried with yt-dlp.
- A timer that must wait for a menu or a drag (`WhileTracking::Wait`) has no system counterpart: the adapter asks `GetGUIThreadInfo` when it fires and tries again shortly after.
- Services registered in a static library vanish without a message: `OBJECT` libraries only (section 2).

**Behaviour that's easy to lose**
- A message to `nil` does nothing. A null `shared_ptr` crashes.
- Notifications arrive at once, blocks on the main queue later. Swapping them reorders events; SimPlaylist's search and Tidal's sign-in depend on the order.
- An `NSRange` counts UTF-16 units. An emoji is 2, four bytes in UTF-8.
- `-[NSURL URLWithString:]` has cleaned up bad links since macOS 14 and returned `nil` before.
- An Objective-C exception isn't a `std::exception`; `guarded` catches it only through the hook.
- Memory limits written for `NSString` count two bytes a character. Keep the formula, or caches evict differently.

## 15. Risks

| Risk | Answer |
|---|---|
| SimPlaylist is a third of the code and still being developed | Its steps leave a working component each time; the split of the view (10 to 13) comes late |
| Code with few or no tests: Intake actions (3,653 lines), Tidal playlist sync (can delete playlists), Album Art's controllers, Scrobble's service | Tests on today's code come first, in a commit of their own; each is done alone |
| Bundled `core/common` differs between installed components | Nothing exported; contracts between components have versions |
| Appearance can't be proven by tests | Images before and after; a look in the app per component |
| Wine or this toolchain hides a Windows-only fault | A real Windows machine before any Windows release |
| Rounding changes in DSP on the Mac | References recorded in step 1 of each audio component |

## 16. Questions for the user

1. **SimPlaylist:** extraction and new features on it can't run at the same time without conflicts. Recommended: finish and merge 2.1 and the Browser first, and start with the other components; SimPlaylist steps 1 to 3 change little and can go ahead.
2. **Getting this to main:** `dev/cpp-core` was made by merging ten branches that aren't on main, but main takes only fast-forwards without merge commits. Recommended: those branches go to main one by one by their own rules, then this branch is rebased onto the result before wave 1.
3. **Builds with many agents:** may several agents build in turn under a lock (one build at any moment), or does only the orchestrator build? Recommended: the lock. Until answered, the present rule holds.
4. **Defects listed in the maps:** they're moved as they are. Some should be decided before their step, not after: lost offline scrobbles (Scrobble, before step 5), Album Art 1, 8, 9 and 10 (wrong image saved, or saving blocked; before step 10) and 3, 5, 6, 12 (footer; before step 9), the shared fetcher in Biography, the cache lock-up in Waveform Seekbar, and in Effects DSP the echo after a seek, the errors above 192 kHz and SoundTouch's asserts. The asserts can stop foobar2000 today: with exactly 16 channels, and in Tempo Shift on arm64 when the filter holds exactly 64 frames. Turned off, the same input runs on past a failed check. Recommended: fix those in the Mac code first; for the asserts, turn them off for SoundTouch in both builds and pass more than 15 channels through unprocessed, before Effects DSP step 5. Until then they stay on in both.
5. **Shell on Windows:** its frame solver would be new code for Windows only, an exception to one implementation. Recommended: decide after the other components, or leave Shell on the Mac.
6. **Queue Manager and Playback Controls** use placeholder GUIDs. They stay on the Mac. Recommended: proper new ones on Windows, where nothing is stored yet.
7. **Unused code:** `SearchableBrowserController`, `JLConstraintDebugger`, `IntakeRootIndex`, and the self-tests in Plorg. Recommended: delete in separate commits.
8. **BPM Analyzer on Windows:** without the neural network at first? Recommended: yes; the network needs a converted model, which is untested.
9. **Requests between components on Windows:** SimPlaylist asks for the search page, and Shell opens it, through a notification name that works across components only on the Mac; `ObserverList` stays inside one component. Recommended: leave it Mac only until question 5 is decided, and make it an SDK service if Shell comes to Windows. The other way is an SDK service in wave 0 step 12, for both platforms.

## 17. Review of 24 December: what wasn't taken over

All findings were checked against the code. C1 to C5, I1 to I5 and I7 to I12 hold, and so do M1, M2 and Q1 (now question 9). I9 is now part of question 4. These parts were not taken:

| Finding | Part | Reason |
|---|---|---|
| I6 | a lock file in `Files` | Only the dependency installer and Plorg's volume sync use one, and both stay on the Mac. The rest of I6 is in |
| I5 | `configStore::addNotify` behind `SettingsStore` | Its users (playlist kinds, play router, Plorg's playlist roles) are SDK-layer code or in `shared/` and call the SDK themselves |
| I2 | `M_PI`, `__restrict__` and `__builtin_*` as hits in SoundTouch and Freeverb | Neither has any; `long` alone makes the exemption necessary |
| I7 | facades to keep the tracks parallel | Running the steps in sequence is simpler, and disk and the single build are the limits anyway |
| C5 | a larger `ProcessSpec` | The finding's other way was taken: Intake keeps its runner. One user doesn't justify the options in the common interface |
| I1 | a static library without the prefix header | The simpler way was taken: the requirement is dropped |

## 18. Decisions (orchestrator, 24 December, from the user's answers)

Where this section differs from an earlier one, this section holds.

1. **SimPlaylist** starts with the others. The user chose main plus the latest branches as the base; commits from other sessions are merged in at the end of each wave.
2. **Main:** nothing goes there now. How the merged branches land is settled with the user at the end.
3. **Builds** may run in parallel, through `core/tools/build_slot.sh` (at most 4 at a time, 8 GB of disk kept free). The user allowed parallel builds and up to 32 agents for this project.
4. **Defects** move unchanged with a test that records them, and go on one list, `docs/cpp-core/DEFECTS.md`, for the user. SoundTouch's asserts stay as they are on the Mac. The Windows versions may leave out a listed defect where it would crash.
5. **Shell** gets a Windows version; the user asked for it. It's the last one.
6. **GUIDs:** new ones on Windows for Queue Manager and Playback Controls. The Mac's stay, except the element's of Playback Controls: since 0.3.0 it is `BBCB8D76-D963-40A7-9976-FD9043AEFFFF`. The old one was Playlist Organizer's too, so JL Shell could take the two for one element.
7. **Unused code** is left alone and not converted. Deleting it is the user's choice.
8. **BPM Analyzer on Windows** starts without the neural network.
9. **Requests between components** become an SDK service when Shell's Windows version is written.
10. **Order on Windows:** SimPlaylist first, as the user asked, then the order in section 13. Windows work starts in its own worktree (`dev/windows`) once the Mac components pass on the core.
11. **App checks** run in the probe sandbox, not in the user's profile. Steps marked "app:" that need the daily profile are listed as open.
12. **Wave 0** runs steps 3 to 9 and 11 in parallel worktrees after step 1, since the headers in section 3 are fixed. Steps 10 and 12 follow in sequence.

## 19. Results of wave 0, steps 1 and 2

**Wine runs our tests.** `ctest` starts each Windows program through Wine by itself: the toolchain file sets the emulator and the prefix in the toolchain folder. A scratch program with threads, condition variables, atomic waits, exceptions, `strtod`, `printf`, `random_device` and a fixture file passed 13 of 13 checks on Wine's own C runtime and 12 of 13 on Microsoft's static one. The first program after a pause takes about 5 seconds, while Wine's server starts.

**The one difference is real:** `printf("%.0f", 0.5)` gives `0` on the Mac and `1` with Microsoft's static runtime. `num::fixed` must therefore round ties itself, not through the C runtime.

**Core tests link the static runtime** (`/MT`), so that they run Microsoft's code and not Wine's copy of it.

**SDK libraries for Windows:** `cmake/build_sdk_libs.sh` builds them once into `fb2k-sdk-libs/<name of the SDK's folder>` in the toolchain folder (13 MB, about 10 seconds). `cmake/fb2k_sdk.cmake` uses them from there without a setting, and builds them from source if they are missing, so another SDK never gets the old libraries. Several runs of the script at once don't disturb each other.

### Commands, from the worktree's root

```bash
# Core on the Mac
cmake -S core -B build/core-mac -G Ninja && cmake --build build/core-mac && ctest --test-dir build/core-mac --output-on-failure
# Core for Windows, tests under Wine
cmake -S core -B build/core-win -G Ninja --toolchain "$PWD/cmake/win-x64-clang-cl.cmake" && cmake --build build/core-win && ctest --test-dir build/core-win --output-on-failure
# A component, from its folder; then its services and exported names, before build/ is deleted
../../core/tools/build_slot.sh ./Scripts/build.sh --clean --regenerate && ../../shared/scripts/check_services.sh <component>
```

### Conventions

- A component is on the core once `core/<component>/CMakeLists.txt` exists. It holds one line, `jl_component(<component>)`, with `LIBS jl_sqlite jl_gzip` if needed. Until then the helpers only add search paths, so `services.txt` can lie in the folder beforehand; any other file there stops the builds.
- Sources lie flat in `core/<component>`; the only subfolders are `fb2k`, `third_party`, `tests` and `tools`. Tests are `tests/*Tests.cpp`, and on the Mac also `*Tests.mm`; helpers beside them are headers. The layer check refuses any other folder, name or kind of file.
- Two source files of one component, `core/common` and `shared/mac` included, can't share a name: the generator stops.
- `core/check_layers.sh` also refuses `from_chars` and `to_chars` outside `common/Numbers.cpp`. Section 2 lists the rest.
- `core/<component>/services.txt` was recorded in wave 0 from every component as it was, and lists only what the component registers. A step that adds or removes a service on purpose changes it by hand.
- Build components as Release. `build.sh --debug` didn't link Vectorscope before wave 0 either (`pfc::myassert` undefined); the others weren't tried.
- Album Art's `ShutdownGateTests` has time limits. It failed at a load average of about 80, with other sessions building, and passed on the same code at about 40. Run it again under less load before looking for a cause in the code.
