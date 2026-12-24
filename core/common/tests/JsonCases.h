#pragma once
#include <string_view>
#include "common/Base.h"

// What NSJSONSerialization of macOS 27.3 does. JsonTests checks our reader and writer against it on every platform,
// JsonFoundationTests checks that it still holds.

JL_BEGIN
namespace test {
using namespace std::string_view_literals;

// <written> is Foundation's text after a read and a compact write; empty if it refuses to read.
struct JsonCase { std::string_view text, written; };
inline constexpr JsonCase kJsonTexts[] = {
    // Structure
    {"[]"sv, "[]"sv}, {"{}"sv, "{}"sv}, {" [ 1 , 2 ]\r\n\t"sv, "[1,2]"sv}, {"[true,false,null]"sv, "[true,false,null]"sv},
    {"[1,]"sv, "[1]"sv}, {"[1 , ]"sv, "[1]"sv}, {"{\"a\":1,}"sv, "{\"a\":1}"sv}, {"\xEF\xBB\xBF[1]"sv, "[1]"sv}, {"{\"\":1}"sv, "{\"\":1}"sv},
    {"{\"a\":1,\"a\":2}"sv, "{\"a\":1}"sv}, {"{\"a\":{\"b\":[{}]}}"sv, "{\"a\":{\"b\":[{}]}}"sv},
    {""sv, ""sv}, {"  "sv, ""sv}, {"\xEF\xBB\xBF"sv, ""sv}, {"\xEF\xBB\xBF\xEF\xBB\xBF[1]"sv, ""sv}, {" \xEF\xBB\xBF[1]"sv, ""sv},
    {"[,]"sv, ""sv}, {"[,1]"sv, ""sv}, {"[1,,2]"sv, ""sv}, {"[1,,]"sv, ""sv}, {"{,}"sv, ""sv}, {"{\"a\":1,,}"sv, ""sv}, {"[1 2]"sv, ""sv},
    {"[1] x"sv, ""sv}, {"[1],"sv, ""sv}, {"[1]]"sv, ""sv}, {"[1"sv, ""sv}, {"[1,"sv, ""sv}, {"["sv, ""sv}, {"{"sv, ""sv}, {"]"sv, ""sv}, {"[1}"sv, ""sv},
    {"{\"a\":1]"sv, ""sv}, {"{\"a\""sv, ""sv}, {"{\"a\":"sv, ""sv}, {"{\"a\":}"sv, ""sv}, {"{\"a\" 1}"sv, ""sv}, {"{\"a\":1"sv, ""sv}, {"{\"a\":1,"sv, ""sv},
    {"{a:1}"sv, ""sv}, {"{'a':1}"sv, ""sv}, {"{1:1}"sv, ""sv}, {"['a']"sv, ""sv}, {"[TRUE]"sv, ""sv}, {"[tru]"sv, ""sv}, {"[truex]"sv, ""sv}, {"[nul"sv, ""sv},
    {"[1/**/]"sv, ""sv}, {"[1]//"sv, ""sv}, {"[1]\f"sv, ""sv}, {"[\v1]"sv, ""sv}, {"[\xC2\xA0 1]"sv, ""sv}, {"[1]\0"sv, ""sv}, {"[1\0]"sv, ""sv},
    {"1"sv, ""sv}, {"\"a\""sv, ""sv}, {"null"sv, ""sv},
    // Strings
    {"[\"\\u0000\"]"sv, "[\"\\u0000\"]"sv}, {"[\"a\\/b/c\"]"sv, "[\"a\\/b\\/c\"]"sv},
    {"[\"\\b\\f\\n\\r\\t\\\"\\\\\"]"sv, "[\"\\b\\f\\n\\r\\t\\\"\\\\\"]"sv},
    {"[\"\\u0001\\u000B\\u001f\\u007f\\u0085\\u2028\\u2029\"]"sv, "[\"\\u0001\\u000b\\u001f\x7F\xC2\x85\xE2\x80\xA8\xE2\x80\xA9\"]"sv},
    {"[\"\\u0041\\u00e9\\u20AC\"]"sv, "[\"A\xC3\xA9\xE2\x82\xAC\"]"sv}, {"[\"\\ud83d\\uDE00\"]"sv, "[\"\xF0\x9F\x98\x80\"]"sv},
    {"[\"\xF0\x9F\x98\x80\x7F\"]"sv, "[\"\xF0\x9F\x98\x80\x7F\"]"sv}, {"[\"\\uffff\\ufffe\"]"sv, "[\"\xEF\xBF\xBF\xEF\xBF\xBE\"]"sv},
    {"[\"\\ud800\"]"sv, ""sv}, {"[\"\\udc00\"]"sv, ""sv}, {"[\"\\ud83dx\"]"sv, ""sv}, {"[\"\\ud83d\\n\"]"sv, ""sv}, {"[\"\\ud83d\\u0041\"]"sv, ""sv},
    {"[\"\\ud800\\ud800\"]"sv, ""sv}, {"{\"\\ud800\":1}"sv, ""sv}, {"[\"\\x\"]"sv, ""sv}, {"[\"\\a\"]"sv, ""sv}, {"[\"\\'\"]"sv, ""sv}, {"[\"\\U0041\"]"sv, ""sv},
    {"[\"\\u12\"]"sv, ""sv}, {"[\"\\u12g4\"]"sv, ""sv}, {"[\"\\u"sv, ""sv}, {"[\"\\"sv, ""sv}, {"[\"a"sv, ""sv}, {"[\"a\tb\"]"sv, ""sv}, {"[\"a\nb\"]"sv, ""sv}, {"[\"a\0b\"]"sv, ""sv},
    {"[\"\xFF\"]"sv, ""sv}, {"[\"\xC0\x80\"]"sv, ""sv}, {"[\"\xED\xA0\x80\"]"sv, ""sv}, {"[\"\xF4\x90\x80\x80\"]"sv, ""sv}, {"[\"\xE2\x82\"]"sv, ""sv},
    {"[\"\xE2\\n\x82\xAC\"]"sv, ""sv}, {"{\"\xFF\":1}"sv, ""sv},
    // Numbers that are refused
    {"[01]"sv, ""sv}, {"[-01]"sv, ""sv}, {"[00]"sv, ""sv}, {"[-]"sv, ""sv}, {"[+1]"sv, ""sv}, {"[.5]"sv, ""sv}, {"[1.]"sv, ""sv}, {"[1.e3]"sv, ""sv}, {"[1e]"sv, ""sv}, {"[1e+]"sv, ""sv},
    {"[0x10]"sv, ""sv}, {"[NaN]"sv, ""sv}, {"[Infinity]"sv, ""sv}, {"[1e400]"sv, ""sv}, {"[1.8e308]"sv, ""sv},
};

// <string> is -stringValue, <integer> -longLongValue. We write <text>, Foundation <written>.
struct JsonNumber { std::string_view text; char kind; std::string_view written, string; std::int64_t integer; };   // i Int, u UInt, d Double
inline constexpr JsonNumber kJsonNumbers[] = {
    {"0"sv, 'i', "0"sv, "0"sv, 0}, {"-0"sv, 'i', "0"sv, "0"sv, 0}, {"-17"sv, 'i', "-17"sv, "-17"sv, -17},
    {"9223372036854775807"sv, 'i', "9223372036854775807"sv, "9223372036854775807"sv, INT64_MAX},
    {"-9223372036854775808"sv, 'i', "-9223372036854775808"sv, "-9223372036854775808"sv, INT64_MIN},
    {"9223372036854775808"sv, 'u', "9223372036854775808"sv, "9223372036854775808"sv, INT64_MIN},
    {"18446744073709551615"sv, 'u', "18446744073709551615"sv, "18446744073709551615"sv, -1},
    {"-0.0"sv, 'd', "-0"sv, "-0"sv, 0}, {"1.0"sv, 'd', "1"sv, "1"sv, 1}, {"32.50"sv, 'd', "32.5"sv, "32.5"sv, 32},
    {"1e3"sv, 'd', "1000"sv, "1000"sv, 1000}, {"1E+3"sv, 'd', "1000"sv, "1000"sv, 1000}, {"1e-3"sv, 'd', "0.001"sv, "0.001"sv, 0},
    {"1.9"sv, 'd', "1.8999999999999999"sv, "1.9"sv, 1}, {"-1.9"sv, 'd', "-1.8999999999999999"sv, "-1.9"sv, -1},
    {"0.1"sv, 'd', "0.10000000000000001"sv, "0.1"sv, 0}, {"0.10000000000000001"sv, 'd', "0.10000000000000001"sv, "0.1"sv, 0},
    {"2412.3"sv, 'd', "2412.3000000000002"sv, "2412.3"sv, 2412}, {"1e300"sv, 'd', "1.0000000000000001e+300"sv, "1e+300"sv, INT64_MAX},
    {"-1e30"sv, 'd', "-1e+30"sv, "-1e+30"sv, INT64_MIN}, {"1e-400"sv, 'd', "0"sv, "0"sv, 0},
    {"5e-324"sv, 'd', "4.9406564584124654e-324"sv, "4.940656458412465e-324"sv, 0},
};
// Decimals in Foundation. Their -longLongValue is of no use (0 for 3.14159..., 0 for 2^64) and isn't copied.
inline constexpr JsonNumber kJsonDecimals[] = {
    {"18446744073709551616"sv, 'd', "18446744073709551616"sv, "18446744073709551616"sv, INT64_MAX},
    {"-9223372036854775809"sv, 'd', "-9223372036854775809"sv, "-9223372036854775809"sv, INT64_MIN},
    {"3.141592653589793238462643"sv, 'd', "3.141592653589793238462643"sv, "3.141592653589793238462643"sv, 3},
    {"12345678901234567890.0"sv, 'd', "12345678901234567890"sv, "12345678901234567890"sv, INT64_MAX},
    {"12345678901234567890e10"sv, 'd', "123456789012345678900000000000"sv, "123456789012345678900000000000"sv, INT64_MAX},
    {"1.00000000000000000000000000000"sv, 'd', "1"sv, "1"sv, 1},
    {"-1234567890123456789012345678901234567.8"sv, 'd', "-1234567890123456789012345678901234567.8"sv, "-1234567890123456789012345678901234567.8"sv, INT64_MIN},
    {"0.000000000000000000000000000001234"sv, 'd', "0.000000000000000000000000000001234"sv, "0.000000000000000000000000000001234"sv, 0},
};

// In the order of NSJSONWritingSortedKeys.
inline constexpr std::string_view kJsonSortedKeys[] = {
    ""sv, "\t"sv, " "sv, "_"sv, "_BB"sv, "_x"sv, "-"sv, ","sv, ";"sv, ":"sv, "!"sv, "?"sv, "."sv, "'"sv, "\""sv, "("sv, ")"sv, "["sv, "]"sv, "{"sv, "}"sv, "@"sv,
    "*"sv, "/"sv, "\\"sv, "&"sv, "#"sv, "%"sv, "`"sv, "^"sv, "+"sv, "<"sv, "="sv, ">"sv, "|"sv, "~"sv, "$"sv, "0"sv, "00"sv, "0a"sv, "1_"sv, "1a"sv, "2a"sv, "02A"sv, "10"sv,
    "99999999999999999999999"sv, "100000000000000000000000"sv, "a"sv, "A"sv, "\u00E1"sv, "a b"sv, "a_b"sv, "a-b"sv, "a2"sv, "a02"sv, "a002"sv, "A2"sv, "a2x003"sv, "a02x03"sv, "a2y"sv,
    "a10"sv, "ab"sv, "aB"sv, "Ab"sv, "\u00E1b"sv, "aC"sv, "b"sv, "C"sv, "\u010D"sv, "ch"sv, "d"sv, "Z"sv, "\u03B1"sv, "\u0391"sv, "\u0431"sv, "\u05D0"sv, "\uAC00"sv, "\u3042"sv, "\u4E00"sv,
};
}
JL_END
