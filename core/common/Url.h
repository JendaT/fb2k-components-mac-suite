#pragma once
#include "common/Base.h"
#include "common/Path.h"
JL_BEGIN
namespace url {
// The NSCharacterSet URL sets as stringByAddingPercentEncoding applies them, plus RFC 3986 unreserved. Path
// encodes a ":" before the first "/"; Host keeps the brackets of an address. QueryValue is what NSURLQueryItem uses and
// keeps "+"; FormValue encodes it too.
enum class Allowed { Unreserved, Query, QueryValue, Path, PathSegment, Host, User, Fragment, FormValue };
std::string encode(std::string_view s, Allowed allowed, std::string_view alsoEncode = {});   // alsoEncode: ASCII taken out of the set
std::optional<std::string> decode(std::string_view s);              // nullopt: bad escape or not UTF-8 (stringByRemovingPercentEncoding)
// Still encoded. user is all before the "@", a password included; host keeps the brackets of an IPv6 address. The flags
// tell an empty part from none ("file:///a" has an empty host); compose also writes a part that isn't empty without its flag.
struct Parts {
    std::string scheme, user, host, path, query, fragment;
    std::optional<int> port;
    bool hasQuery = false, hasHost = false, hasFragment = false;
};
std::optional<Parts> split(std::string_view s);                     // RFC 3986
std::optional<Parts> splitLikeNSURL(std::string_view s);            // also encodes what NSURL has encoded since macOS 14
std::optional<std::string> cleanLikeNSURL(std::string_view s);      // the absoluteString of that NSURL, byte for byte: for stored keys
std::string compose(const Parts& p);
using Query = std::vector<std::pair<std::string, std::optional<std::string>>>;
Query parseQuery(std::string_view query);                           // decoded, order and repeats kept; not decoded if a character is invalid
std::string composeQuery(const Query& q, Allowed valueSet = Allowed::QueryValue);
std::optional<std::string> resolve(std::string_view base, std::string_view reference);   // redirects; bytes of the reference that aren't UTF-8 are escaped
std::string withoutQuery(std::string_view address);                  // nor the fragment
// A message without the queries of the addresses in it, for the log and for the user: decoders word their errors as they like,
// and whoever has the query of a signed address has the file.
std::string withoutSignatures(std::string_view message);
std::string fileUrl(std::string_view absolutePath, path::Style style = path::kNative);
// Without a trailing slash; %2F, %00 and, with Style::Windows, %5C stay escaped. That style refuses a user, a port and
// device names, and reads "file://C:/a" as a drive.
std::optional<std::string> pathOfFileUrl(std::string_view s, path::Style style = path::kNative);
struct IpAddress { bool v6 = false; std::uint8_t bytes[16]{}; };
std::optional<IpAddress> parseIp(std::string_view s);               // what inet_pton accepts, but no embedded NUL and no "%zone"
}
JL_END
