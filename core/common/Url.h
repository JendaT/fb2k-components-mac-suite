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
