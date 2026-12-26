// Links, sign-in, names, dates and matching against the results recorded from the component's Objective-C code.
#include "tidal/BrowserLogic.h"
#include "tidal/DownloadLink.h"
#include "tidal/LibraryLayout.h"
#include "tidal/PKCEAuth.h"
#include "tidal/ReleaseDate.h"
#include "tidal/TrackMatcher.h"
#include "tidal/URLUtils.h"
#include "tidal/tests/Recorded.h"
#include "common/Codec.h"
#include "common/Numbers.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <map>

using namespace jl;
using namespace jl::tidal;
using recorded::Value;
using Args = std::vector<Value>;

namespace {

std::int64_t integer(const Value& v) { return v ? std::stoll(*v) : 0; }
std::string_view view(const Value& v) { return v ? std::string_view(*v) : std::string_view(); }
Value orNone(const std::string& s) { return s.empty() ? Value() : Value(s); }
std::string yesNo(bool v) { return v ? "yes" : "no"; }
std::string orDash(const std::string& s) { return s.empty() ? "-" : s; }

Value seconds(std::optional<WallTime> date) {
    return date ? Value(num::significant(unixSeconds(*date), 17)) : std::nullopt;
}

Value parsed(const std::optional<TidalUrl>& url) {
    if (!url) return std::nullopt;
    static const char* const types[] = {"unknown", "track", "album", "playlist", "artist"};
    return recorded::listed({types[static_cast<int>(url->type)], url->id,
                             url->quality ? std::string(qualityName(*url->quality)) : std::string()});
}

std::string form(const FormFields& fields, ClientKind kind) {
    std::vector<std::string> out;
    for (const auto& [name, value] : fields) {
        out.push_back(name);
        out.push_back(value == clientId(kind) ? "(id)" : value == clientSecret(kind) && name == "client_secret" ? "(secret)" : value);
    }
    return recorded::listed(out);
}

Track track(const Value& title, const Value& version) {
    Track t;
    t.title = view(title);
    t.version = version;
    t.artist = "Example";
    t.duration = 200;
    return t;
}

const WallTime now = fromUnixSeconds(1778307200);

const std::map<std::string, Value (*)(const Args&)> functions = {
    // Links
    {"parseUrl", [](const Args& a) { return parsed(parseUrl(view(a[0]))); }},
    {"isTidalUrl", [](const Args& a) -> Value { return yesNo(isTidalUrl(view(a[0]))); }},
    {"isPlayable", [](const Args& a) -> Value { return yesNo(isPlayableTrackUrl(view(a[0]))); }},
    {"pastedLink", [](const Args& a) -> Value {
         const auto link = pastedLink(view(a[0]));
         if (!link) return std::nullopt;
         return std::to_string(static_cast<int>(link->kind)) + " " + orDash(link->trackId) + " " + orDash(link->albumId);
     }},
    {"saveKey", [](const Args& a) { return saveKey(view(a[0])); }},
    {"trackIdFor", [](const Args& a) { return trackIdFor(view(a[0]), view(a[1])); }},
    {"shareUrls", [](const Args& a) -> Value { return recorded::listed(trackShareUrls(recorded::items(a[0]))); }},
    {"trackUrl", [](const Args& a) -> Value {
         return trackUrl(view(a[0]), a[1] ? std::optional(Quality(integer(a[1]))) : std::nullopt);
     }},
    // Browser sign-in
    {"pastedCode", [](const Args& a) -> Value {
         std::optional<PkceState> state;
         if (a[1]) state.emplace("v", "k", now - std::chrono::microseconds(std::llround(std::stod(*a[1]) * 1e6)));
         const PastedCode result = parsePastedCode(view(a[0]), state ? &*state : nullptr, now);
         return std::to_string(static_cast<int>(result.status)) + " " + orDash(result.code);
     }},
    {"authorizeUrl", [](const Args& a) -> Value { return authorizeUrl({*a[0], *a[1], now}); }},
    {"challenge", [](const Args& a) -> Value { return codeChallenge(view(a[0])); }},
    {"base64Url", [](const Args& a) -> Value { return base64Url(Bytes(view(a[0]).begin(), view(a[0]).end())); }},
    {"refreshFields", [](const Args& a) -> Value {
         const ClientKind kind = ClientKind(integer(a[1]));
         return form(refreshFields(view(a[0]), kind), kind);
     }},
    {"exchangeFields", [](const Args& a) -> Value {
         return form(exchangeFields(view(a[0]), {*a[1], *a[2], now}), ClientKind::Pkce);
     }},
    // Folding and matching
    {"artistNames", [](const Args& a) -> Value { return recorded::listed(artistNames(recorded::items(a[0]))); }},
    {"searchQuery", [](const Args& a) -> Value { return searchQuery(view(a[0]), view(a[1])); }},
    {"isrc", [](const Args& a) { return normalizedIsrc(view(a[0])); }},
    {"cacheKey", [](const Args& a) {
         return cacheKey(view(a[0]), view(a[1]), recorded::items(a[2]), view(a[3]), std::stod(*a[4]));
     }},
    {"sameTitle", [](const Args& a) -> Value {
         const Track candidate = track(a[1], a[2]);
         const Track* const candidates[] = {&candidate};
         return yesNo(bestMatch(candidates, std::vector<std::string>{"example"}, view(a[0]), 200).has_value());
     }},
    {"keyName", [](const Args& a) -> Value { return keyName(view(a[0]), view(a[1])); }},
    {"displayTitle", [](const Args& a) -> Value { return track(a[0], a[1]).displayTitle(); }},
    {"genreKey", [](const Args& a) {
         const auto album = saveAlbum({"1", {}, {}, view(a[0]), view(a[1]), {}});
         return album ? Value(genreKey(*album)) : std::nullopt;
     }},
    // Names
    {"sanitize", [](const Args& a) -> Value {
         const std::string name = sanitizeName(view(a[0]));
         // The recorded name ended in half a surrogate pair, which UTF-8 doesn't have.
         return name.ends_with("\xEF\xBF\xBD") && view(a[0]).ends_with("\xF0\x9F\x8E\xB5") ? "(not UTF-8)" : name;
     }},
    {"trackFile", [](const Args& a) -> Value { return trackFileName(integer(a[0]), integer(a[1]), view(a[2]), view(a[3])); }},
    {"flatFile", [](const Args& a) -> Value {
         return flatFileName(view(a[0]), view(a[1]), static_cast<std::size_t>(integer(a[2])),
                             static_cast<std::size_t>(integer(a[3])), view(a[4]));
     }},
    {"flatWidth", [](const Args& a) -> Value { return std::to_string(flatPositionWidth(static_cast<std::size_t>(integer(a[0])))); }},
    {"partFile", [](const Args& a) -> Value { return partFileName(view(a[0])); }},
    {"albumFolder", [](const Args& a) -> Value { return albumFolderName(view(a[0]), view(a[1]), view(a[2]), integer(a[3]) != 0); }},
    {"albumPath", [](const Args& a) -> Value {
         return albumPath(view(a[0]), view(a[1]), view(a[2]), integer(a[3]) != 0, view(a[4]), path::Style::Posix);
     }},
    {"artistFolder", [](const Args& a) { return artistFolder(recorded::items(a[1]), view(a[0])); }},
    // Dates
    {"albumDate", [](const Args& a) { return seconds(albumReleaseDate(view(a[0]))); }},
    {"trackDate", [](const Args& a) { return seconds(trackReleaseDate(view(a[0]))); }},
    {"albumYear", [](const Args& a) { return orNone(yearText(albumReleaseDate(view(a[0])))); }},
    // Order
    {"metadataOrder", [](const Args& a) -> Value {
         Metadata metadata;
         for (const std::string& key : recorded::items(a[0])) metadata.emplace_back(key, "v");
         std::vector<std::string> keys;
         for (const std::string& argument : ffmpegArguments("i", "o", metadata)) {
             if (argument.ends_with("=v")) keys.push_back(argument.substr(0, argument.size() - 2));
         }
         return recorded::listed(keys);
     }},
    {"ffmpegArguments", [](const Args& a) -> Value {
         return recorded::listed(ffmpegArguments(view(a[0]), view(a[1]), {{"key", std::string(view(a[2]))}}));
     }},
};

void compare(const std::string& file, std::size_t count, const std::vector<std::string>& elsewhere = {}) {
    const auto calls = recorded::read(JL_FIXTURES "/" + file);
    CHECK_EQ(calls.size(), count);
    for (const recorded::Call& call : calls) {
        if (std::ranges::find(elsewhere, call.function) != elsewhere.end()) continue;
        const auto f = functions.find(call.function);
        const std::string where = file + ":" + std::to_string(call.line) + " ";
        CHECK_EQ(where + (f == functions.end() ? "(no such function)" : recorded::escaped(f->second(call.args))), where + call.result);
    }
}

}

TEST(links) { compare("urls.tsv", 666); }
TEST(signIn) { compare("signin.tsv", 92); }
TEST(matching) { compare("text.tsv", 347); }
TEST(names) { compare("names.tsv", 141); }
TEST(dates) { compare("dates.tsv", 203, {"updatedDate", "trackDateFrom"}); }
TEST(order) { compare("order.tsv", 13, {"collections"}); }

// Their order is the language's, which the system knows.
TEST(collections) {
    for (const recorded::Call& call : recorded::read(JL_FIXTURES "/order.tsv")) {
        if (call.function != "collections") continue;
        std::vector<std::string> names = recorded::items(recorded::unescaped(call.result));
        std::ranges::sort(names);
        CHECK_EQ(recorded::listed(collectionNames(recorded::items(call.args[0]), std::less<>())), recorded::listed(names));
    }
}
