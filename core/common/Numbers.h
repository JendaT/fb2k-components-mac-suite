#pragma once
#include "common/Base.h"
JL_BEGIN
namespace num {
// Whole input or nothing. No locale, no leading space, no plus sign.
std::optional<std::int64_t> parseInt(std::string_view s, int base = 10);
std::optional<std::uint64_t> parseUInt(std::string_view s, int base = 10);
std::optional<double> parseDouble(std::string_view s);   // decimal, no "inf" or "nan"; too large is nothing, too close to 0 is 0
// What -integerValue and -doubleValue do: leading space skipped, longest prefix, 0 if none, saturating (to infinity).
// Digits of other scripts count, line breaks aren't space.
std::int64_t leadingInt(std::string_view s);
double leadingDouble(std::string_view s);
// Of any script, as NSCharacterSet.decimalDigitCharacterSet has them. leadingInt reads only those up to U+FFFF.
bool isDecimalDigit(char32_t c);
bool areDecimalDigits(std::string_view s);            // false for an empty text and for what is no UTF-8
// As on the Mac: rounded from the exact value, ties to even; "nan", "inf", "-inf"; a negative count means 6.
std::string fixed(double v, int decimals);            // "%.*f"
std::string significant(double v, int digits);        // "%.*g"
// Fewest digits that read back the same, laid out like "%.16g". Not Foundation's text: significant(v, 16) is
// -[NSNumber stringValue], significant(v, 17) is what NSJSONSerialization writes.
std::string shortest(double v);
std::string hex(std::uint64_t v, int minDigits = 0);  // lower case
// Casting NaN or an out-of-range double to an integer is undefined; these are not.
std::int64_t toInt64(double v);                       // truncates, saturates, NaN is 0
std::int32_t clampToInt32(std::int64_t v);
}
JL_END
